# gluspot-engine

GluSpot's sandbox around QuickJS-ng (`../quickjs-ng`) for 自定义音源 Provider scripts. The same two
files build into every app: the Apple apps through `../Package.swift`, Android through its NDK build,
Windows as a DLL. Each platform answers the host calls (`fetch`, `storage`, `crypto`, `log`,
`cancelled`) with its own network, keychain and crypto libraries.

What a script cannot do: `eval`, `new Function`, `import`, timers, files, processes. The engine
compiles the script in a separate context and runs only its bytecode in the sandbox context, which
is created without `JS_AddIntrinsicEval`.
