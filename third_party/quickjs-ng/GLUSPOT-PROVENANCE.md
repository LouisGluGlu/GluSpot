# Vendored QuickJS-ng (the 自定义音源 script engine)

Upstream: <https://github.com/quickjs-ng/quickjs>

Pinned release: `v0.18.0` (2026-11-01). Imported on 2026-12-09 from
`https://github.com/quickjs-ng/quickjs/archive/refs/tags/v0.18.0.tar.gz`
(SHA-256 `28bcd89aa3683fd2a946537e5ce3f11cc46b5cbf3383c7561aaef3df5ff9f1dd`).

Scope: the library only (`quickjs.c`, `dtoa.c`, `libregexp.c`, `libunicode.c` and the headers they
include), with `LICENSE` and `README.md`. The `qjs` and `qjsc` programs, `quickjs-libc` (files,
processes, timers: deliberately absent from the sandbox), tests, docs and build files are omitted.
`GLUSPOT-UPSTREAM-SHA256.json` records the imported files' SHA-256 hashes. No local modifications.

GluSpot's own glue (the sandbox, the host calls and the provider API) is in
`third_party/gluspot-engine/` and is shared by the Apple, Android and Windows builds.

License: MIT (see `LICENSE`).
