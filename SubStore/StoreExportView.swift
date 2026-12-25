import SwiftUI

struct StoreExportRoute: Identifiable {
    let item: StoreRecord
    let kind: StoreKind
    var shared = false
    var id: String { (shared ? "shared:" : "direct:") + item.id }
}

struct StoreExportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject var model: NativeSubStore
    let route: StoreExportRoute
    @AppStorage("store.export.platform") private var target = "Surge"
    @AppStorage("store.export.unsupported") private var unsupported = false
    @AppStorage("store.export.prettyYaml") private var prettyYaml = false
    @AppStorage("store.export.noFlow") private var noFlow = false
    @AppStorage("store.export.webPreview") private var webPreview = false
    @State private var content = ""
    @State private var issue: String?
    @State private var busy = false
    @State private var showExporter = false
    @State private var document: StoreDocument?
    @State private var previewData: Data?
    @State private var downloadName = ""

    private var options: [URLQueryItem] {
        guard route.kind != .file else { return [] }
        return [("includeUnsupportedProxy", unsupported), ("prettyYaml", prettyYaml), ("noFlow", noFlow)]
            .filter(\.1).map { URLQueryItem(name: $0.0, value: "true") }
    }

    private var selectedTarget: String? { route.kind == .file || target.isEmpty ? nil : target }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                exportOptions
                if busy { StoreLoadingView("正在获取输出") }
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if let previewData { output(previewData) }
            }
            .navigationTitle(route.item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
            .task { if route.shared { await model.loadShareEnvironment() } }
            .fileExporter(isPresented: $showExporter, document: document, contentType: .data,
                          defaultFilename: downloadName) { result in
                if case .failure(let error) = result { issue = error.localizedDescription }
            }
        }.navigationViewStyle(.stack)
    }

    private var exportOptions: some View {
        StoreGlassSection("输出") {
            if route.kind != .file {
                StoreChoicePicker(title: "输出平台", options: [("", "自动识别")] + StorePlatforms.all, selection: $target)
                Toggle("包含不受支持的节点", isOn: $unsupported)
                Toggle("格式化 YAML", isOn: $prettyYaml)
                Toggle("不查询流量信息", isOn: $noFlow)
            }
            Toggle("在浏览器中预览", isOn: $webPreview)
            // 第 13 条：下面这几个操作整行可点，行高和上面的开关行一致
            Group {
            Button("预览") {
                if webPreview, let url = outputURL(publicAddress: route.shared) { openURL(url) }
                else { Task { await fetchOutput() } }
            }.disabled(busy)
            Button("下载输出") { Task { await fetchOutput(save: true) } }.disabled(busy)
            if route.shared {
                Button("复制分享链接") { copyLink(publicAddress: true) }
            } else {
                Button("复制后端订阅链接") { copyLink(publicAddress: false) }
                if model.publicShareBase != model.backend {
                    Button("复制公网订阅链接") { copyLink(publicAddress: true) }
                }
                Button("导出原始配置 JSON") { Task { await rawConfig() } }.disabled(busy)
            }
            }
            .buttonStyle(StoreActionRowStyle())
        }
    }

    private func output(_ data: Data) -> some View {
        StoreGlassSection("预览") {
            if content.isEmpty && !data.isEmpty {
                Text("二进制输出 · \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))")
            } else if content.isEmpty {
                Text("输出为空").foregroundStyle(.secondary)
            } else {
                Button("复制结果") { StoreClipboard.copy(content) }
                Text(content).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
            }
            Button("存储到文件") { export(data) }
        }
    }

    private func outputURL(publicAddress: Bool) -> URL? {
        if route.shared {
            return model.shareURL(kind: route.kind, name: route.item.name, token: route.item.token,
                                  target: selectedTarget, options: options)
        }
        return model.downloadURL(route.item, kind: route.kind, publicAddress: publicAddress,
                                 target: selectedTarget, options: options)
    }

    private func copyLink(publicAddress: Bool) {
        guard let url = outputURL(publicAddress: publicAddress) else { issue = "无法生成链接。"; return }
        StoreClipboard.copy(url)
    }

    private func fetchOutput(save: Bool = false) async {
        guard !busy, let url = outputURL(publicAddress: route.shared) else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            var origin = parts
            origin?.path = ""
            origin?.query = nil
            guard let origin = origin?.string, let parts else { throw StoreFailure("输出链接无效。") }
            let data = try await NativeAPI.request(base: origin, parts.percentEncodedPath, query: parts.queryItems ?? [])
            previewData = data
            content = String(data: data, encoding: .utf8) ?? ""
            if save { export(data) }
        } catch { issue = error.localizedDescription }
    }

    private func rawConfig() async {
        busy = true
        issue = nil
        defer { busy = false }
        do {
            document = StoreDocument(try await model.rawRecord(route.item, kind: route.kind, base: model.backend))
            downloadName = "sub-store_\(route.kind.rawValue)_\(StoreDocument.fileName(route.item.name)).json"
            showExporter = true
        } catch { issue = error.localizedDescription }
    }

    private func export(_ data: Data) {
        document = StoreDocument(data)
        let title = StoreDocument.fileName(route.item.name)
        downloadName = route.kind == .file ? title : title + (target == "JSON" ? ".json" : ".txt")
        showExporter = true
    }
}

