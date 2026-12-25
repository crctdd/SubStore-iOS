import SwiftUI
import UniformTypeIdentifiers

enum StoreListFilter: Hashable {
    case all, untagged, source(String), tag(String)

    func matches(_ item: StoreRecord) -> Bool {
        let tags = StoreRecordDraft.labels(item.data["tag"])
        switch self {
        case .all: return true
        case .untagged: return tags.isEmpty
        case .source(let source): return (item.data["sourceType"] as? String ?? item.data["source"] as? String) == source
        case .tag(let tag): return tags.contains(tag)
        }
    }
}

struct StoreFilterPicker: View {
    let records: [StoreRecord]
    var sources = false
    /// 是否在这里列出「未打标签」。分享页把它放到了第一个菜单，这里传 false。
    var untagged = true
    @Binding var filter: StoreListFilter

    var body: some View {
        var options: [(StoreListFilter, String)] = [(.all, "全部")]
        if sources { options += [(.source("remote"), "远程"), (.source("local"), "本地")] }
        if untagged { options.append((.untagged, "未打标签")) }
        options += StoreRecordDraft.labels(records.flatMap { StoreRecordDraft.labels($0.data["tag"]) }).map { (.tag($0), $0) }
        return StoreMenuPicker(options: options, selection: Binding(
            get: { !untagged && filter == .untagged ? .all : filter },
            set: { filter = $0 }
        ))
    }
}

struct StoreOrderRow: Identifiable {
    let id: String
    let title: String
}

struct StoreReorderSheet: View {
    let title: String
    let commit: ([String]) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [StoreOrderRow]
    @State private var busy = false
    @State private var issue: String?

    init(title: String, items: [StoreOrderRow], commit: @escaping ([String]) async throws -> Void) {
        self.title = title
        self.commit = commit
        _items = State(initialValue: items)
    }

    var body: some View {
        NavigationView {
            List {
                if let issue { Text(issue).foregroundStyle(.red) }
                if busy { StoreLoadingView("正在保存顺序") }
                ForEach(items) { Text($0.title).frame(minHeight: 38) }
                    .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                    .moveDisabled(busy)
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await commit(items.map(\.id)); dismiss() }
                            catch { issue = error.localizedDescription }
                        }
                    }.disabled(busy)
                }
            }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(busy)
    }
}

struct StoreDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data, .json, .plainText]
    var data: Data

    init(_ data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw StoreFailure("无法读取文件。")
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    static func read(_ url: URL) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    static func fileName(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let safe = name.components(separatedBy: illegal).joined(separator: "_")
        return safe.isEmpty ? "SubStore" : String(safe.prefix(100))
    }
}

enum StorePlatforms {
    static let all: [(String, String)] = [
        ("Stash", "Stash"), ("ClashMeta", "Mihomo"), ("Egern", "Egern"), ("Surfboard", "Surfboard"),
        ("Surge", "Surge"), ("SurgeMac", "Surge Mac"), ("Loon", "Loon"), ("ShadowRocket", "Shadowrocket"),
        ("QX", "Quantumult X"), ("sing-box", "sing-box"), ("V2Ray", "V2Ray"), ("URI", "URI"), ("JSON", "JSON")
    ]
}

struct StoreNodeDetails: View {
    let title: String
    let record: [String: Any]
    let backend: String
    @Environment(\.dismiss) private var dismiss
    @State private var loading = false
    @State private var network: [String: Any]?
    @State private var issue: String?

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection("节点详情") {
                    Button("复制节点详情") { StoreClipboard.copy(StoreRule.prettyJSON(record)) }
                    Text(StoreRule.prettyJSON(record)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
                StoreGlassSection("节点 IP 信息") {
                    if loading { StoreLoadingView("正在查询节点信息") }
                    if let issue { Text(issue).foregroundStyle(.secondary) }
                    if let network {
                        if let link = (network["shareUrl"] as? String).flatMap(URL.init(string:)),
                           ["https", "http"].contains(link.scheme ?? "") {
                            Button("复制节点链接") { StoreClipboard.copy(link) }
                        }
                        Text(StoreRule.prettyJSON(network)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    }
                    Button(network == nil ? "查询节点信息" : "重新查询") { Task { await load() } }.disabled(loading)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }.navigationViewStyle(.stack)
    }

    private func load() async {
        loading = true
        issue = nil
        defer { loading = false }
        do {
            let result = try await NativeAPI.json(base: backend, "/api/utils/node-info", method: "POST", body: record)
            guard let data = result as? [String: Any] else { throw StoreFailure("后端没有返回节点信息。") }
            network = data
        } catch { issue = error.localizedDescription }
    }
}


