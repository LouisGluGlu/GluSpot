// GluSpot's sandbox around QuickJS-ng for 自定义音源 (Provider) scripts. Shared by the Apple, Android
// and Windows builds; each platform supplies the host calls (network, storage, crypto, log) itself.
//
// One engine runs one provider script. It is not thread-safe: use it from one thread (or one serial
// queue) at a time. Every string crossing this boundary is UTF-8; every string the engine returns is
// malloc'd and must be released with gs_free().
#ifndef GS_ENGINE_H
#define GS_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GsEngine GsEngine;

/// The script asks the host for something. `kind` is "log", "storage.get", "storage.set", "crypto",
/// "cancelled" (answered at once: return a malloc'd JSON text, or NULL for null) or "fetch" (answered
/// later: `request` > 0, return NULL now and call gs_engine_settle() with that number). `json` is the
/// argument as JSON text. An answer of the form {"__gs_error": "message"} throws that message in the script.
typedef char *(*GsHostCall)(void *host, const char *kind, const char *json, int64_t request);

/// A new sandbox: no eval, no Function constructor, no modules to import, no timers, no files.
/// `memory_limit` is in bytes (0: none).
GsEngine *gs_engine_new(size_t memory_limit, GsHostCall call, void *host);
void gs_engine_free(GsEngine *e);
void gs_free(void *p);

/// Compiles the script as an ES module and runs its top level. NULL when it worked, else the error.
char *gs_engine_load(GsEngine *e, const char *source, size_t length, const char *name);

/// Whether the loaded script exports a function of this name.
int gs_engine_has(GsEngine *e, const char *name);

/// Starts `name(argument, ctx)`, `argument` given as JSON text. Returns a call number (> 0), or 0 with
/// `*error` set.
int64_t gs_engine_call(GsEngine *e, const char *name, const char *argument, char **error);

/// Runs what the script can do now, then reports the call: 0 still waiting (on the host), 1 done
/// (`*out` is the result as JSON text), 2 failed (`*out` is the message). A finished call is forgotten.
int gs_engine_poll(GsEngine *e, int64_t call, char **out);

/// Answers a "fetch": `ok` 1 resolves with the value in `json`, 0 rejects with the message in `json`.
void gs_engine_settle(GsEngine *e, int64_t request, int ok, const char *json);

/// Script code running past this moment (milliseconds since 1970; 0: never) is interrupted.
void gs_engine_set_deadline(GsEngine *e, int64_t deadline_ms);

/// Drops a call the host no longer waits for.
void gs_engine_forget(GsEngine *e, int64_t call);

#ifdef __cplusplus
}
#endif

#endif
