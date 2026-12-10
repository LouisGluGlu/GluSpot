import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

/// 自定义音源 (docs/custom-source-provider-6.54.md §7): 音源智能匹配, the scripts in the user's order, adding
/// one (pasted, from a file or downloaded once from an address), and the log. The same page on iOS and Mac.
struct ProvidersPage: View {
    @Environment(AppModel.self) private var model
    @State private var consent = false
    @State private var pasting = false
    @State private var importing = false
    @State private var asking = false
    @State private var address = ""
    @State private var review: Review?
    @State private var detail: String?
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        let store = model.providers
        Form {
            Section {
                Toggle("音源智能匹配", isOn: Binding(get: { store.smartMatch }, set: { on in
                    if on, !store.consented { consent = true } else { store.smartMatch = on; Haptics.toggle() }
                }))
            } footer: {
                Text("网易云和 QQ 音乐都放不了、或只有试听片段时，由下面启用的音源搜索同一首。歌名、歌手和时长要对得上才会播放；先满足你选的音质，再比匹配分，最后按这里的顺序。")
            }
            Section {
                if store.entries.isEmpty {
                    Text("还没有音源。GluSpot 不提供、也不推荐任何音源脚本；可以参考文档里连接自己 Subsonic / Navidrome 服务器的示例。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(store.entries) { e in
                    ProviderRow(entry: e, status: store.status[e.id]) { detail = e.id }
                }
                .onMove { store.move(from: $0, to: $1) }
            } header: { Text("音源") } footer: {
                if store.entries.count > 1 { Text(Self.dragHint) }
            }
            Section("添加") {
                Button("粘贴脚本", systemImage: "doc.on.clipboard") { pasting = true }
                Button("从文件导入", systemImage: "folder") { importing = true }
                Button("从网址导入（只下载一次）", systemImage: "link") { address = ""; asking = true }
            }
            .disabled(busy)
            Section {
                if store.log.isEmpty { Text("暂无日志").foregroundStyle(.secondary) }
                ForEach(Array(store.log.suffix(60).reversed().enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if !store.log.isEmpty { Button("清空日志", role: .destructive) { store.clearLog() } }
            } header: { Text("调试日志") } footer: { Text("网址里的查询参数不会记录；最多保留 200 行。") }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .alert("打开音源智能匹配", isPresented: $consent) {
            Button("我已了解") { store.consented = true; store.smartMatch = true; Haptics.confirm() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("GluSpot 不提供任何音源。请只添加你有权使用的音源，例如自己的 NAS、自己购买或订阅的服务。由添加的音源产生的责任由添加者承担。")
        }
        .alert("从网址导入", isPresented: $asking) {
            TextField("https://…", text: $address)
            Button("下载") { fetch(address) }
            Button("取消", role: .cancel) {}
        } message: { Text("脚本只下载这一次，以后不会自动更新。") }
        .alert("没有保存", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好") {}
        } message: { Text(problem ?? "") }
        .sheet(isPresented: $pasting) { PasteSheet { text in pasting = false; inspect(text, origin: "粘贴") } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.javaScript, .plainText, .text]) { result in
            guard case .success(let url) = result else { return }
            let open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= ProviderStore.sourceLimit else { problem = "读不了这个文件，或文件超过 1MB"; return }
            inspect(String(decoding: data, as: UTF8.self), origin: url.lastPathComponent)
        }
        .sheet(item: $review) { r in ReviewSheet(review: r) { review = nil } }
        .sheet(item: Binding(get: { detail.map(Detail.init) }, set: { detail = $0?.id })) { d in
            ProviderDetail(id: d.id) { text in detail = nil; inspect(text, origin: "编辑") }
        }
    }

    private static var dragHint: String {
        #if os(iOS)
        "长按后拖动可调整顺序。"
        #else
        "拖动可调整顺序。"
        #endif
    }

    private struct Detail: Identifiable { var id: String }

    private func fetch(_ text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { problem = "不是有效的网址"; return }
        busy = true
        Task {
            defer { busy = false }
            do { inspect(try await ProviderStore.download(url), origin: url.absoluteString) } catch { problem = error.localizedDescription }
        }
    }

    /// Reads the manifest and loads the script once in the sandbox, then asks before keeping it.
    private func inspect(_ source: String, origin: String) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let m = try await model.providers.inspect(source)
                review = Review(source: source, origin: origin, manifest: m, before: model.providers.entry(m.id)?.manifest)
            } catch { problem = error.localizedDescription }
        }
    }
}

/// A script about to be kept: what it says it is, where it may connect, and its fingerprint.
struct Review: Identifiable {
    var source: String, origin: String, manifest: ProviderManifest, before: ProviderManifest?
    var id: String { ProviderManifest.sha256(source) }
}

private struct ProviderRow: View {
    @Environment(AppModel.self) private var model
    let entry: ProviderStore.Entry
    let status: ProviderStore.Status?
    let open: () -> Void

    var body: some View {
        let m = entry.manifest
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                    Text([m.version.isEmpty ? nil : "v" + m.version, m.author.isEmpty ? nil : m.author, status?.account.map { "已登录 " + $0 }].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(m.hosts.joined(separator: "、")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    if let s = status, s.paused { Text("连续失败，本次运行期间已暂停").font(.system(size: 11)).foregroundStyle(.red) }
                    else if let e = status?.lastError, !e.isEmpty { Text(e).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("启用", isOn: Binding(get: { entry.enabled }, set: { model.providers.setEnabled(entry.id, $0); Haptics.toggle() })).labelsHidden()
        }
    }
}

private struct PasteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let done: (String) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    PasteButton(payloadType: String.self) { got in if let t = got.first { Task { @MainActor in text = t } } }
                        .labelStyle(.titleAndIcon)
                    Spacer()
                    if !text.isEmpty { Text("\(text.utf8.count / 1024) KB").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                CodeEditor(text: $text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("把以 /* @gluspot-provider 开头的脚本粘贴到这里").font(.system(size: 13)).foregroundStyle(.tertiary)
                                .padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 12)
            }
                .navigationTitle("粘贴脚本")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("检查") { done(text) }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 480)
        #endif
    }
}

private struct ReviewSheet: View {
    @Environment(AppModel.self) private var model
    let review: Review
    let close: () -> Void
    @State private var failure: String?

    var body: some View {
        let m = review.manifest
        let added = Set(m.hosts).subtracting(review.before?.hosts ?? [])
        NavigationStack {
            Form {
                Section {
                    LabeledContent("名称", value: m.name)
                    LabeledContent("ID", value: m.id)
                    if !m.version.isEmpty { LabeledContent("版本", value: m.version) }
                    if !m.author.isEmpty { LabeledContent("作者", value: m.author) }
                    if !m.description.isEmpty { Text(m.description).font(.footnote).foregroundStyle(.secondary) }
                    LabeledContent("来源", value: review.origin)
                } footer: { if review.before != nil { Text("会替换已有的同 ID 音源，它的登录和存储保留。") } }
                Section {
                    ForEach(m.hosts, id: \.self) { h in
                        HStack {
                            Text(h).font(.system(size: 14, design: .monospaced))
                            Spacer()
                            if review.before != nil, added.contains(h) { Text("新增").font(.caption.bold()).foregroundStyle(.orange) }
                            if ProviderManifest.isLocal(ProviderManifest.Host(h)?.name ?? "") { Text("局域网，可用 http").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                } header: { Text("只能访问这些主机") } footer: {
                    if review.before != nil, !added.isEmpty { Text("主机列表有变化，请确认后再保存。").foregroundStyle(.orange) }
                }
                Section("能力") {
                    LabeledContent("函数", value: m.capabilities.isEmpty ? "search、resolve" : m.capabilities.joined(separator: "、"))
                    LabeledContent("登录", value: ["none": "无", "form": "表单", "qr": "扫码"][m.login] ?? m.login)
                    if !m.qualities.isEmpty { LabeledContent("音质", value: m.qualities.map(Quality.label).joined(separator: "、")) }
                    if !m.claims.isEmpty { LabeledContent("接管已导入曲目", value: m.claims.joined(separator: "、")) }
                }
                Section("SHA-256") {
                    Text(review.id).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("确认添加")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            do { _ = try await model.providers.save(review.source, origin: review.origin); Haptics.confirm(); close() }
                            catch { failure = error.localizedDescription }
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }
}

/// One script: test it, sign in, edit, export, delete.
private struct ProviderDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    let edited: (String) -> Void
    @State private var title = ""
    @State private var artist = ""
    @State private var results: [(candidate: SourceMatch.Candidate, score: Double)] = []
    @State private var testing = false
    @State private var testError = ""
    @State private var editing = false
    @State private var exporting = false
    @State private var deleting = false

    var body: some View {
        NavigationStack {
            if let e = model.providers.entry(id) {
                Form {
                    Section {
                        LabeledContent("版本", value: e.manifest.version.isEmpty ? "—" : e.manifest.version)
                        LabeledContent("来源", value: e.origin)
                        LabeledContent("主机", value: e.manifest.hosts.joined(separator: "、"))
                        Text("SHA-256 " + e.sha256).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if e.manifest.login != "none" { ProviderLogin(entry: e) }
                    Section {
                        TextField("歌名", text: $title)
                        TextField("歌手（可不填）", text: $artist)
                        Button(testing ? "正在搜索…" : "测试搜索") { test() }.disabled(testing || title.trimmingCharacters(in: .whitespaces).isEmpty)
                        if !testError.isEmpty { Text(testError).font(.footnote).foregroundStyle(.red) }
                        ForEach(Array(results.enumerated()), id: \.offset) { _, r in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.candidate.title).lineLimit(1)
                                    Text([r.candidate.artist, r.candidate.album, r.candidate.durationMs > 0 ? String(format: "%d:%02d", r.candidate.durationMs / 60000, r.candidate.durationMs / 1000 % 60) : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(r.score.isFinite ? "\(Int(r.score)) 分" : "不符").font(.caption.monospacedDigit())
                                    .foregroundStyle(r.score >= SourceMatch.accept ? .green : .secondary)
                            }
                        }
                    } header: { Text("测试") } footer: { Text("显示这个音源返回的候选和匹配分，70 分以上才会被自动选用。") }
                    Section {
                        Button("编辑脚本", systemImage: "pencil") { editing = true }
                        Button("导出脚本", systemImage: "square.and.arrow.up") { exporting = true }
                        Button("删除音源", systemImage: "trash", role: .destructive) { deleting = true }
                    }
                }
                #if os(macOS)
                .formStyle(.grouped)
                #endif
                .navigationTitle(e.manifest.name)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .sheet(isPresented: $editing) { EditSheet(source: model.providers.source(id) ?? "") { text in editing = false; edited(text) } }
                .fileExporter(isPresented: $exporting, document: ScriptFile(text: model.providers.source(id) ?? ""), contentType: .javaScript, defaultFilename: "\(id).js") { _ in }
                .confirmationDialog("删除「\(e.manifest.name)」？", isPresented: $deleting, titleVisibility: .visible) {
                    Button("删除", role: .destructive) { model.providers.remove(id); dismiss() }
                } message: { Text("它的登录和存储会一起删除；从它导入的歌会显示「音源已移除」。") }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 620)
        #endif
    }

    private func test() {
        testing = true
        testError = ""
        Task {
            defer { testing = false }
            do { results = try await model.providers.test(id, title: title.trimmingCharacters(in: .whitespaces), artist: artist.trimmingCharacters(in: .whitespaces)) }
            catch { results = []; testError = error.localizedDescription }
        }
    }
}

/// 登录: the fields the manifest names, or a code to scan that the provider's answer carries.
private struct ProviderLogin: View {
    @Environment(AppModel.self) private var model
    let entry: ProviderStore.Entry
    @State private var values: [String: String] = [:]
    @State private var message = ""
    @State private var code: String?
    @State private var working = false

    var body: some View {
        let store = model.providers
        Section {
            if let name = store.status[entry.id]?.account { LabeledContent("已登录", value: name) }
            if entry.manifest.login == "form" {
                ForEach(entry.manifest.loginFields, id: \.key) { f in
                    let b = Binding(get: { values[f.key] ?? "" }, set: { values[f.key] = $0 })
                    if f.secret { SecureField(f.label, text: b) } else { TextField(f.label, text: b).autocorrectionDisabled() }
                }
                Button(working ? "正在登录…" : "登录") { form() }.disabled(working)
            } else {
                if let code, let image = Self.qr(code) { Image(decorative: image, scale: 2).interpolation(.none).frame(maxWidth: .infinity) }
                Button(working ? "等待扫码…" : "扫码登录") { qr() }.disabled(working)
            }
            if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("登录") }
        .task { await store.refreshAccount(entry.id) }
    }

    private func form() {
        working = true
        Task {
            defer { working = false }
            do {
                let r = try await model.providers.login(entry.id, ["fields": values])
                message = r["message"] as? String ?? ((r["state"] as? String) == "done" ? "登录成功" : "")
                await model.providers.refreshAccount(entry.id)
            } catch { message = error.localizedDescription }
        }
    }

    private func qr() {
        working = true
        Task {
            defer { working = false; code = nil }
            do {
                let first = try await model.providers.login(entry.id, ["step": "start"])
                guard let text = first["qrText"] as? String else { message = first["message"] as? String ?? "音源没有给出二维码"; return }
                code = text
                message = first["message"] as? String ?? "请扫码"
                let key = first["key"] ?? NSNull()
                for _ in 0..<90 {
                    try await Task.sleep(for: .seconds(2))
                    let r = try await model.providers.login(entry.id, ["step": "poll", "key": key])
                    if let m = r["message"] as? String { message = m }
                    switch r["state"] as? String {
                    case "done": message = "登录成功"; await model.providers.refreshAccount(entry.id); return
                    case "waiting", "qr": continue
                    default: return
                    }
                }
                message = "二维码已过期"
            } catch { if !(error is CancellationError) { message = error.localizedDescription } }
        }
    }

    static func qr(_ s: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

private struct EditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var source: String
    let done: (String) -> Void

    var body: some View {
        NavigationStack {
            CodeEditor(text: $source)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                .navigationTitle("编辑脚本")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("检查并保存") { done(source) } }
                }
        }
        #if os(macOS)
        .frame(minWidth: 680, minHeight: 520)
        #endif
    }
}

struct ScriptFile: FileDocument {
    static let readableContentTypes: [UTType] = [.javaScript]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// Plain text for scripts: no smart quotes or dashes, no correction or capitals, which would break the code.
private struct CodeEditor {
    @Binding var text: String

    final class Coordinator: NSObject {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
    }
    func makeCoordinator() -> Coordinator { Coordinator($text) }
}

#if os(iOS)
extension CodeEditor: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        v.backgroundColor = .clear
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.smartInsertDeleteType = .no
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.spellCheckingType = .no
        v.text = text
        v.delegate = context.coordinator
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }
}

extension CodeEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ v: UITextView) { text.wrappedValue = v.text }
}
#else
extension CodeEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let v = scroll.documentView as! NSTextView
        v.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.isRichText = false
        v.allowsUndo = true
        v.string = text
        v.delegate = context.coordinator
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if let v = scroll.documentView as? NSTextView, v.string != text { v.string = text }
    }
}

extension CodeEditor.Coordinator: NSTextViewDelegate {
    func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { text.wrappedValue = v.string } }
}
#endif
