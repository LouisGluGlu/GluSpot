import Foundation
import GsEngine

/// One 自定义音源 script in its own QuickJS-ng sandbox (third_party/gluspot-engine). Calls run one at a
/// time; each has a time limit, past which the script is interrupted and the call fails.
actor ProviderEngine {
    struct Failure: LocalizedError { var errorDescription: String? }

    nonisolated let manifest: ProviderManifest
    nonisolated let host: ProviderHost
    private let engine: OpaquePointer
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var busy = false
    /// A fetch came back since the last poll.
    private var news = false
    private var turns: [CheckedContinuation<Void, Never>] = []

    static let memoryLimit = 32 << 20

    init(source: String, manifest: ProviderManifest, host: ProviderHost) throws {
        self.manifest = manifest
        self.host = host
        let answer: GsHostCall = { opaque, kind, json, request in
            guard let opaque, let kind, let json else { return nil }
            let host = Unmanaged<ProviderHost>.fromOpaque(opaque).takeUnretainedValue()
            guard let reply = host.answer(String(cString: kind), String(cString: json), request) else { return nil }
            return strdup(reply)
        }
        guard let e = gs_engine_new(Self.memoryLimit, answer, Unmanaged.passUnretained(host).toOpaque()) else {
            throw Failure(errorDescription: "脚本引擎无法启动")
        }
        let bytes = Array(source.utf8)
        if let why = gs_engine_load(e, bytes.map { CChar(bitPattern: $0) } + [0], bytes.count, "\(manifest.id).js") {
            let text = String(cString: why)
            gs_free(why)
            gs_engine_free(e)
            throw Failure(errorDescription: "脚本无法运行：\(text)")
        }
        engine = e
        host.engine = self
    }

    deinit { gs_engine_free(engine) }

    func has(_ name: String) -> Bool { gs_engine_has(engine, name) != 0 }

    /// What a script answered: plain JSON values, read once and never changed.
    struct Answer: @unchecked Sendable { let value: Any }

    /// `name(argument, ctx)`, its answer decoded.
    func call(_ name: String, _ argument: Answer, seconds: Double) async throws -> Answer {
        await take()
        defer { give() }
        guard gs_engine_has(engine, name) != 0 else { throw Failure(errorDescription: "脚本没有 \(name)()") }
        let json = (try? JSONSerialization.data(withJSONObject: argument.value, options: [.fragmentsAllowed])).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
        let end = Date().addingTimeInterval(seconds)
        gs_engine_set_deadline(engine, Int64(end.timeIntervalSince1970 * 1000))
        defer { gs_engine_set_deadline(engine, 0) }
        host.cancelled = false
        var error: UnsafeMutablePointer<CChar>?
        let id = gs_engine_call(engine, name, json, &error)
        if id == 0 { throw Failure(errorDescription: Self.take(error)) }
        while true {
            var out: UnsafeMutablePointer<CChar>?
            news = false
            let state = gs_engine_poll(engine, id, &out)
            let text = Self.take(out)
            if state == 1 { return Answer(value: (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) ?? NSNull()) }
            if state == 2 { throw Failure(errorDescription: text.contains("interrupted") ? "超时（\(Int(seconds)) 秒）" : text) }
            if Task.isCancelled { host.cancelled = true; gs_engine_forget(engine, id); throw CancellationError() }
            if Date() >= end { gs_engine_forget(engine, id); throw Failure(errorDescription: "超时（\(Int(seconds)) 秒）") }
            await settled(before: end)
        }
    }

    /// The host's answer to a fetch.
    func settle(_ request: Int64, ok: Bool, _ json: String) {
        gs_engine_settle(engine, request, ok ? 1 : 0, json)
        news = true
        wake()
    }

    private func settled(before end: Date) async {
        if news { return }
        let alarm = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            await self?.wake()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiters.append($0) }
        } onCancel: {
            Task { [weak self] in await self?.wake() }
        }
        alarm.cancel()
    }

    private func wake() {
        let w = waiters
        waiters = []
        for c in w { c.resume() }
    }

    private func take() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { turns.append($0) }
    }

    private func give() {
        if turns.isEmpty { busy = false } else { turns.removeFirst().resume() }
    }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String {
        guard let p else { return "" }
        defer { gs_free(p) }
        return String(cString: p)
    }
}
