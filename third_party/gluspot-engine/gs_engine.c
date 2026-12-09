// See include/gs_engine.h.
#include "gs_engine.h"

#include <stdlib.h>
#include <string.h>
#include <sys/time.h>

#include "quickjs.h"

typedef struct Pending {
    int64_t id;
    JSValue a;  // a call: its promise; a request: its resolve function
    JSValue b;  // a request: its reject function
    struct Pending *next;
} Pending;

struct GsEngine {
    JSRuntime *rt;
    JSContext *ctx;
    JSValue exports;
    JSValue api;  // the `ctx` object handed to every call
    int loaded;
    GsHostCall call;
    void *host;
    int64_t deadline;
    int64_t next;
    Pending *calls;
    Pending *requests;
};

// Script code is held to this, whatever thread it runs on (secondary threads can have 512 KB).
static const size_t stack_limit = 256 * 1024;

static int64_t now_ms(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

static int interrupted(JSContext *ctx, void *opaque) {
    (void)ctx;
    GsEngine *e = opaque;
    return e->deadline > 0 && now_ms() > e->deadline;
}

void gs_free(void *p) { free(p); }

static char *copy(const char *s, size_t n) {
    char *out = malloc(n + 1);
    if (!out) return NULL;
    memcpy(out, s, n);
    out[n] = 0;
    return out;
}

static char *text(const char *s) { return copy(s, strlen(s)); }

/// The pending exception as "Name: message", taking it.
static char *exception(JSContext *ctx) {
    JSValue x = JS_GetException(ctx);
    const char *s = JS_ToCString(ctx, x);
    char *out = text(s ? s : "unknown error");
    if (s) JS_FreeCString(ctx, s);
    JS_FreeValue(ctx, x);
    return out;
}

static char *describe(JSContext *ctx, JSValueConst v) {
    const char *s = JS_ToCString(ctx, v);
    char *out = text(s ? s : "unknown error");
    if (s) JS_FreeCString(ctx, s);
    else JS_FreeValue(ctx, JS_GetException(ctx));
    return out;
}

static GsEngine *owner(JSContext *ctx) { return JS_GetContextOpaque(ctx); }

// __gs_host(kind, json): answered at once.
static JSValue host_now(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    GsEngine *e = owner(ctx);
    if (argc < 2) return JS_ThrowTypeError(ctx, "host call needs a kind and a value");
    const char *kind = JS_ToCString(ctx, argv[0]);
    const char *json = JS_ToCString(ctx, argv[1]);
    char *answer = (kind && json) ? e->call(e->host, kind, json, 0) : NULL;
    if (kind) JS_FreeCString(ctx, kind);
    if (json) JS_FreeCString(ctx, json);
    if (!answer) return JS_NULL;
    JSValue v = JS_NewString(ctx, answer);
    free(answer);
    return v;
}

// __gs_later(kind, json): a promise the host settles with gs_engine_settle().
static JSValue host_later(JSContext *ctx, JSValueConst this_val, int argc, JSValueConst *argv) {
    (void)this_val;
    GsEngine *e = owner(ctx);
    if (argc < 2) return JS_ThrowTypeError(ctx, "host call needs a kind and a value");
    JSValue funcs[2];
    JSValue promise = JS_NewPromiseCapability(ctx, funcs);
    if (JS_IsException(promise)) return promise;
    Pending *p = malloc(sizeof *p);
    if (!p) {
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        JS_FreeValue(ctx, promise);
        return JS_ThrowOutOfMemory(ctx);
    }
    p->id = ++e->next;
    p->a = funcs[0];
    p->b = funcs[1];
    p->next = e->requests;
    e->requests = p;
    const char *kind = JS_ToCString(ctx, argv[0]);
    const char *json = JS_ToCString(ctx, argv[1]);
    if (kind && json) {
        char *ignored = e->call(e->host, kind, json, p->id);
        free(ignored);
    }
    if (kind) JS_FreeCString(ctx, kind);
    if (json) JS_FreeCString(ctx, json);
    return promise;
}

// Builds `ctx` for the scripts out of the two host calls, then hides them.
static const char *prelude =
    "(() => {\n"
    "  const now = globalThis.__gs_host, later = globalThis.__gs_later;\n"
    "  delete globalThis.__gs_host; delete globalThis.__gs_later;\n"
    "  const ask = (kind, value) => {\n"
    "    const r = now(kind, JSON.stringify(value === undefined ? null : value));\n"
    "    const v = r == null ? null : JSON.parse(r);\n"
    "    if (v && typeof v === 'object' && typeof v.__gs_error === 'string') throw new Error(v.__gs_error);\n"
    "    return v;\n"
    "  };\n"
    "  const text = (v) => typeof v === 'string' ? v : JSON.stringify(v);\n"
    "  const crypto = (op) => (o) => ask('crypto', Object.assign({}, o, { op }));\n"
    "  const hash = (alg) => (data, encoding) => ask('crypto', { op: 'digest', alg, data: String(data), encoding });\n"
    "  globalThis.__gs_api = Object.freeze({\n"
    "    http: Object.freeze({ fetch: (request) => later('fetch', JSON.stringify(request === undefined ? null : request)) }),\n"
    "    storage: Object.freeze({\n"
    "      get: (key) => ask('storage.get', String(key)),\n"
    "      set: (key, value) => { ask('storage.set', { key: String(key), value: value === undefined ? null : value }); },\n"
    "      remove: (key) => { ask('storage.set', { key: String(key), value: null }); },\n"
    "    }),\n"
    "    crypto: Object.freeze({\n"
    "      md5: hash('md5'), sha1: hash('sha1'), sha256: hash('sha256'),\n"
    "      hmac: (alg, key, data, encoding) => ask('crypto', { op: 'hmac', alg, key: String(key), data: String(data), encoding }),\n"
    "      aes: crypto('aes'), rsa: crypto('rsa'),\n"
    "      base64Encode: (data) => ask('crypto', { op: 'base64Encode', data: String(data) }),\n"
    "      base64Decode: (data) => ask('crypto', { op: 'base64Decode', data: String(data) }),\n"
    "      randomHex: (bytes) => ask('crypto', { op: 'randomHex', bytes: Number(bytes) }),\n"
    "    }),\n"
    "    log: (...parts) => { ask('log', parts.map(text).join(' ')); },\n"
    "    get cancelled() { return ask('cancelled') === true; },\n"
    "  });\n"
    "})();\n";

/// Compiles in a throwaway context that has eval, and runs the bytecode in the sandbox, which has none.
static JSValue run_compiled(GsEngine *e, const char *source, size_t length, const char *name, int flags) {
    JSContext *compiler = JS_NewContext(e->rt);
    if (!compiler) return JS_ThrowOutOfMemory(e->ctx);
    JSValue code = JS_Eval(compiler, source, length, name, flags | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(code)) {
        char *why = exception(compiler);
        JS_FreeContext(compiler);
        JSValue err = JS_ThrowSyntaxError(e->ctx, "%s", why);
        free(why);
        return err;
    }
    size_t size = 0;
    uint8_t *bytes = JS_WriteObject(compiler, &size, code, JS_WRITE_OBJ_BYTECODE);
    JS_FreeValue(compiler, code);
    JS_FreeContext(compiler);
    if (!bytes) return JS_ThrowOutOfMemory(e->ctx);
    JSValue fn = JS_ReadObject(e->ctx, bytes, size, JS_READ_OBJ_BYTECODE);
    js_free_rt(e->rt, bytes);
    return fn;
}

static void drain(GsEngine *e) {
    JSContext *c;
    for (;;) {
        int r = JS_ExecutePendingJob(e->rt, &c);
        if (r == 0) break;
        if (r < 0) JS_FreeValue(c, JS_GetException(c));
    }
}

GsEngine *gs_engine_new(size_t memory_limit, GsHostCall call, void *host) {
    GsEngine *e = calloc(1, sizeof *e);
    if (!e) return NULL;
    e->call = call;
    e->host = host;
    e->exports = JS_UNDEFINED;
    e->api = JS_UNDEFINED;
    e->rt = JS_NewRuntime();
    if (!e->rt) { free(e); return NULL; }
    if (memory_limit) JS_SetMemoryLimit(e->rt, memory_limit);
    JS_SetMaxStackSize(e->rt, stack_limit);
    JS_SetInterruptHandler(e->rt, interrupted, e);
    JSContext *ctx = JS_NewContextRaw(e->rt);
    if (!ctx) { JS_FreeRuntime(e->rt); free(e); return NULL; }
    // Everything a plain script needs, and deliberately not JS_AddIntrinsicEval.
    JS_AddIntrinsicBaseObjects(ctx);
    JS_AddIntrinsicDate(ctx);
    JS_AddIntrinsicRegExpCompiler(ctx);
    JS_AddIntrinsicRegExp(ctx);
    JS_AddIntrinsicJSON(ctx);
    JS_AddIntrinsicProxy(ctx);
    JS_AddIntrinsicMapSet(ctx);
    JS_AddIntrinsicTypedArrays(ctx);
    JS_AddIntrinsicPromise(ctx);
    JS_AddIntrinsicBigInt(ctx);
    JS_AddIntrinsicWeakRef(ctx);
    JS_SetContextOpaque(ctx, e);
    e->ctx = ctx;
    return e;
}

void gs_engine_free(GsEngine *e) {
    if (!e) return;
    JS_UpdateStackTop(e->rt);
    for (Pending *p = e->calls, *n; p; p = n) { n = p->next; JS_FreeValue(e->ctx, p->a); free(p); }
    for (Pending *p = e->requests, *n; p; p = n) {
        n = p->next;
        JS_FreeValue(e->ctx, p->a);
        JS_FreeValue(e->ctx, p->b);
        free(p);
    }
    JS_FreeValue(e->ctx, e->exports);
    JS_FreeValue(e->ctx, e->api);
    JS_FreeContext(e->ctx);
    JS_FreeRuntime(e->rt);
    free(e);
}

char *gs_engine_load(GsEngine *e, const char *source, size_t length, const char *name) {
    if (e->loaded) return text("already loaded");
    JS_UpdateStackTop(e->rt);
    JSContext *ctx = e->ctx;
    JSValue global = JS_GetGlobalObject(ctx);
    JS_SetPropertyStr(ctx, global, "__gs_host", JS_NewCFunction(ctx, host_now, "__gs_host", 2));
    JS_SetPropertyStr(ctx, global, "__gs_later", JS_NewCFunction(ctx, host_later, "__gs_later", 2));
    JSValue setup = run_compiled(e, prelude, strlen(prelude), "<gluspot>", JS_EVAL_TYPE_GLOBAL);
    if (!JS_IsException(setup)) setup = JS_EvalFunction(ctx, setup);
    if (JS_IsException(setup)) { JS_FreeValue(ctx, global); return exception(ctx); }
    JS_FreeValue(ctx, setup);
    e->api = JS_GetPropertyStr(ctx, global, "__gs_api");
    JS_FreeValue(ctx, global);

    JSValue module = run_compiled(e, source, length, name, JS_EVAL_TYPE_MODULE);
    if (JS_IsException(module)) return exception(ctx);
    // A provider is one file: any import fails here, as no module loader is set.
    if (JS_ResolveModule(ctx, module) < 0) { JS_FreeValue(ctx, module); return exception(ctx); }
    JSModuleDef *def = JS_VALUE_GET_PTR(module);
    e->deadline = e->deadline ? e->deadline : now_ms() + 5000;
    JSValue done = JS_EvalFunction(ctx, module);
    if (JS_IsException(done)) { e->deadline = 0; return exception(ctx); }
    drain(e);
    e->deadline = 0;
    if (JS_IsPromise(done) && JS_PromiseState(ctx, done) == JS_PROMISE_REJECTED) {
        JSValue why = JS_PromiseResult(ctx, done);
        char *out = describe(ctx, why);
        JS_FreeValue(ctx, why);
        JS_FreeValue(ctx, done);
        return out;
    }
    JS_FreeValue(ctx, done);
    e->exports = JS_GetModuleNamespace(ctx, def);
    if (JS_IsException(e->exports)) { e->exports = JS_UNDEFINED; return exception(ctx); }
    e->loaded = 1;
    return NULL;
}

int gs_engine_has(GsEngine *e, const char *name) {
    if (!e->loaded) return 0;
    JS_UpdateStackTop(e->rt);
    JSValue f = JS_GetPropertyStr(e->ctx, e->exports, name);
    int yes = JS_IsFunction(e->ctx, f);
    JS_FreeValue(e->ctx, f);
    return yes;
}

int64_t gs_engine_call(GsEngine *e, const char *name, const char *argument, char **error) {
    *error = NULL;
    if (!e->loaded) { *error = text("script not loaded"); return 0; }
    JS_UpdateStackTop(e->rt);
    JSContext *ctx = e->ctx;
    JSValue f = JS_GetPropertyStr(ctx, e->exports, name);
    if (!JS_IsFunction(ctx, f)) {
        JS_FreeValue(ctx, f);
        *error = text("the script does not export this function");
        return 0;
    }
    JSValue args[2];
    args[0] = JS_ParseJSON(ctx, argument, strlen(argument), "<argument>");
    if (JS_IsException(args[0])) { JS_FreeValue(ctx, f); *error = exception(ctx); return 0; }
    args[1] = JS_DupValue(ctx, e->api);
    JSValue r = JS_Call(ctx, f, JS_UNDEFINED, 2, args);
    JS_FreeValue(ctx, f);
    JS_FreeValue(ctx, args[0]);
    JS_FreeValue(ctx, args[1]);
    if (JS_IsException(r)) { *error = exception(ctx); return 0; }
    if (!JS_IsPromise(r)) {
        // A plain value: wrap it, so every call is answered the same way.
        JSValue funcs[2];
        JSValue p = JS_NewPromiseCapability(ctx, funcs);
        if (JS_IsException(p)) { JS_FreeValue(ctx, r); *error = exception(ctx); return 0; }
        JSValue called = JS_Call(ctx, funcs[0], JS_UNDEFINED, 1, &r);
        JS_FreeValue(ctx, called);
        JS_FreeValue(ctx, funcs[0]);
        JS_FreeValue(ctx, funcs[1]);
        JS_FreeValue(ctx, r);
        r = p;
    }
    Pending *c = malloc(sizeof *c);
    if (!c) { JS_FreeValue(ctx, r); *error = text("out of memory"); return 0; }
    c->id = ++e->next;
    c->a = r;
    c->b = JS_UNDEFINED;
    c->next = e->calls;
    e->calls = c;
    return c->id;
}

static Pending *take(Pending **list, int64_t id) {
    for (Pending **p = list; *p; p = &(*p)->next) {
        if ((*p)->id == id) { Pending *found = *p; *p = found->next; return found; }
    }
    return NULL;
}

int gs_engine_poll(GsEngine *e, int64_t call, char **out) {
    *out = NULL;
    JS_UpdateStackTop(e->rt);
    drain(e);
    Pending *c = NULL;
    for (Pending *p = e->calls; p; p = p->next) if (p->id == call) c = p;
    if (!c) { *out = text("no such call"); return 2; }
    JSContext *ctx = e->ctx;
    JSPromiseStateEnum state = JS_PromiseState(ctx, c->a);
    if (state == JS_PROMISE_PENDING) return 0;
    JSValue v = JS_PromiseResult(ctx, c->a);
    int result;
    if (state == JS_PROMISE_FULFILLED) {
        JSValue json = JS_JSONStringify(ctx, v, JS_UNDEFINED, JS_UNDEFINED);
        if (JS_IsException(json)) { *out = exception(ctx); result = 2; }
        else if (JS_IsUndefined(json)) { *out = text("null"); result = 1; }
        else { *out = describe(ctx, json); result = 1; }
        JS_FreeValue(ctx, json);
    } else {
        *out = describe(ctx, v);
        result = 2;
    }
    JS_FreeValue(ctx, v);
    gs_engine_forget(e, call);
    return result;
}

void gs_engine_settle(GsEngine *e, int64_t request, int ok, const char *json) {
    Pending *p = take(&e->requests, request);
    if (!p) return;
    JS_UpdateStackTop(e->rt);
    JSContext *ctx = e->ctx;
    JSValue value;
    if (ok) {
        value = JS_ParseJSON(ctx, json, strlen(json), "<host>");
        if (JS_IsException(value)) { value = JS_GetException(ctx); ok = 0; }
    } else {
        value = JS_NewError(ctx);
        JS_SetPropertyStr(ctx, value, "message", JS_NewString(ctx, json));
    }
    JSValue r = JS_Call(ctx, ok ? p->a : p->b, JS_UNDEFINED, 1, &value);
    JS_FreeValue(ctx, r);
    JS_FreeValue(ctx, value);
    JS_FreeValue(ctx, p->a);
    JS_FreeValue(ctx, p->b);
    free(p);
}

void gs_engine_set_deadline(GsEngine *e, int64_t deadline_ms) { e->deadline = deadline_ms; }

void gs_engine_forget(GsEngine *e, int64_t call) {
    Pending *c = take(&e->calls, call);
    if (!c) return;
    JS_FreeValue(e->ctx, c->a);
    free(c);
}
