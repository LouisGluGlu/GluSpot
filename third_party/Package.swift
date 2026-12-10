// swift-tools-version: 6.0
// The 自定义音源 script engine for the Apple apps: QuickJS-ng (vendored, unmodified) and GluSpot's
// sandbox glue, which Android and Windows build from the same C files. One target, so only
// gs_engine.h is public: QuickJS's own headers define data and must stay inside it.
import PackageDescription

let package = Package(
    name: "GluSpotEngine",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "GsEngine", targets: ["GsEngine"])],
    targets: [
        .target(
            name: "GsEngine",
            path: ".",
            sources: ["quickjs-ng/quickjs.c", "quickjs-ng/dtoa.c", "quickjs-ng/libregexp.c", "quickjs-ng/libunicode.c", "gluspot-engine/gs_engine.c"],
            publicHeadersPath: "gluspot-engine/include",
            cSettings: [
                .headerSearchPath("quickjs-ng"),
                .define("_GNU_SOURCE"),
                .define("NDEBUG"),
                .unsafeFlags(["-funsigned-char", "-Wno-everything"]),
            ]
        ),
    ]
)
