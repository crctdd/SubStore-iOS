import SwiftUI

enum StoreUtility: String, Identifiable {
    case sync = "同步配置", archive = "归档", logs = "日志"
    var id: Self { self }
}

struct NativeStoreTools: View {
    let utility: StoreUtility
    @ObservedObject var model: NativeSubStore

    var body: some View {
        switch utility {
        case .sync: StoreSyncView(model: model)
        case .archive: StoreArchiveView(model: model)
        case .logs: StoreLogsView(backend: model.backend)
        }
    }
}

struct StoreLogsView: View {
    struct Entry: Identifiable {
        let data: [String: Any]
        let offset: Int

        var id: String {
            StoreDataCompatibility.text(data["id"]) ?? "\(time?.timeIntervalSince1970 ?? 0):\(offset)"
        }
        var message: String { data["message"] as? String ?? data["content"] as? String ?? "" }
        var level: String { data["level"] as? String ?? "" }
        var traceID: String? { data["traceId"] as? String }
        var time: Date? {
            StoreDataCompatibility.number(data["time"]).map { Date(timeIntervalSince1970: $0 > 1e12 ? $0 / 1000 : $0) }
        }
        var timeLabel: String { time.map(StoreDateText.withSeconds) ?? "" }
        var source: String? {
            guard message.hasPrefix("["), let close = message.firstIndex(of: "]") else { return nil }
            return String(message[message.index(after: message.startIndex)..<close])
        }
        var copied: String { [timeLabel, level, message].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    let backend: String
    var traceID: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @AppStorage("store.logs.limit") private var limit = "100"
    @AppStorage("store.logs.interval") private var interval = "5"
    @AppStorage("store.logs.autoRefresh") private var auto = false
    @AppStorage("store.logs.regex") private var regex = false
    @AppStorage("store.logs.ignoreCase") private var ignoreCase = true
    @State private var keyword = ""
    @State private var appliedKeyword = ""
    @State private var entries: [Entry] = []
    @State private var total = 0
    @State private var capacity = 0
    @State private var busy = false
    @State private var issue: String?
    @State private var selection: Set<String>?
    @State private var confirmClear = false

    var body: some View {
        NavigationView {
            StoreGlassForm {
                controls
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if busy && entries.isEmpty { StoreLoadingView("正在读取日志") }
                if entries.isEmpty && !busy { StoreGlassSection { Text("没有匹配的日志").foregroundStyle(.secondary) } }
                if selection != nil { selectionBar }
                ForEach(entries) { entry in logRow(entry) }
            }
            .refreshable { await load() }
            .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    StoreGlassMenu {
                        Button("刷新") { Task { await load() } }
                        Button(selection == nil ? "选择日志" : "退出选择") { selection = selection == nil ? [] : nil }
                        Button("清空日志", role: .destructive) { confirmClear = true }.disabled(busy)
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("日志操作") }
                }
            }
            .task(id: "\(appliedKeyword)\u{1F}\(limit)\u{1F}\(regex)\u{1F}\(ignoreCase)") {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                await load()
            }
            .task(id: "\(auto):\(interval):\(scene == .active)") {
                guard auto, scene == .active else { return }
                let seconds = (Int(interval) ?? 5).clamped(to: 1...3600)
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000) }
                    catch { return }
                    await load()
                }
            }
            .storeGlassDialog("清空日志？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { Task { await clear() } }
                Button("取消", role: .cancel) {}
            }
        }.navigationViewStyle(.stack)
    }

    private var controls: some View {
        StoreGlassSection("查询") {
            StoreOutlineField(title: "关键词", hint: "搜索日志", text: $keyword)
                .onSubmit { appliedKeyword = keyword }
            HStack {
                Button("搜索") { appliedKeyword = keyword; Task { await load() } }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                Button("清除筛选") { keyword = ""; appliedKeyword = "" }
            }
            Toggle("忽略大小写", isOn: $ignoreCase)
            Toggle("正则表达式", isOn: $regex)
            StoreOutlineField(title: "最多显示条数", hint: "100", text: $limit, keyboard: .numberPad)
            Toggle("自动刷新", isOn: $auto)
            if auto {
                StoreOutlineField(title: "刷新间隔（秒）", hint: "5", text: $interval, keyboard: .numberPad)
            }
            if capacity > 0 { Text("当前 \(entries.count) 条 · 匹配 \(total) 条 · 容量 \(capacity)").font(.caption) }
        }
    }

    private var selectionBar: some View {
        StoreGlassSection {
            HStack {
                Button("全选") { selection = Set(entries.map(\.id)) }
                Button("取消全选") { selection = [] }
                Button("复制已选") {
                    let ids = selection ?? []
                    StoreClipboard.copy(entries.filter { ids.contains($0.id) }.map(\.copied).joined(separator: "\n\n"))
                }.disabled(selection?.isEmpty ?? true)
            }.buttonStyle(StoreGlassCapsuleButtonStyle())
        }
    }

    private func logRow(_ entry: Entry) -> some View {
        StoreGlassSection {
            HStack {
                if let selection {
                    Button { toggle(entry.id) } label: {
                        Image(systemName: selection.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                    }.accessibilityLabel("选择日志")
                }
                Text([entry.timeLabel, entry.level].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                StoreGlassMenu {
                    Button("复制记录") { StoreClipboard.copy(entry.copied) }
                    if let source = entry.source { Button("按来源筛选") { filter(source) } }
                    if !entry.level.isEmpty { Button("按级别筛选") { filter(entry.level) } }
                    if let traceID = entry.traceID { Button("筛选此请求") { filter(traceID) } }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
            }
            Text(entry.message).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func filter(_ text: String) {
        regex = false
        keyword = text
        appliedKeyword = text
    }

    private func toggle(_ id: String) {
        guard var result = selection else { return }
        if !result.insert(id).inserted { result.remove(id) }
        selection = result
    }

    private var traceQuery: [URLQueryItem] { traceID.map { [.init(name: "traceId", value: $0)] } ?? [] }

    private func load() async {
        guard !busy, !backend.isEmpty else { return }
        let key = appliedKeyword
        let useRegex = regex
        let insensitive = ignoreCase
        let maxItems = (Int(limit) ?? 100).clamped(to: 1...50_000)
        if useRegex && !key.isEmpty, (try? NSRegularExpression(pattern: key)) == nil {
            issue = "正则表达式无效。"
            return
        }
        busy = true
        defer { busy = false }
        do {
            var query = traceQuery + [
                URLQueryItem(name: "limit", value: String(maxItems)),
                .init(name: "regex", value: String(useRegex)), .init(name: "ignoreCase", value: String(insensitive))
            ]
            if !key.isEmpty { query.append(.init(name: "keyword", value: key)) }
            let result = try await NativeAPI.json(base: backend, "/api/logs", query: query)
            let meta = result as? [String: Any] ?? [:]
            guard let logs = result as? [[String: Any]] ?? meta["logs"] as? [[String: Any]] else {
                throw StoreFailure("后端没有返回日志。")
            }
            guard key == appliedKeyword, useRegex == regex, insensitive == ignoreCase,
                  maxItems == (Int(limit) ?? 100).clamped(to: 1...50_000) else {
                Task { await load() }
                return
            }
            entries = logs.enumerated().map { Entry(data: $0.element, offset: $0.offset) }
            total = (meta["total"] as? NSNumber)?.intValue ?? entries.count
            capacity = (meta["maxCount"] as? NSNumber)?.intValue ?? 0
            selection = selection?.intersection(entries.map(\.id))
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func clear() async {
        guard !busy else { return }
        busy = true
        do {
            _ = try await NativeAPI.json(base: backend, "/api/logs", method: "DELETE", query: traceQuery)
            entries = []
            selection = nil
            busy = false
            await load()
        } catch {
            busy = false
            issue = error.localizedDescription
        }
    }
}

private extension Int {
    func clamped(to values: ClosedRange<Int>) -> Int { Swift.min(values.upperBound, Swift.max(values.lowerBound, self)) }
}

