import SwiftUI

struct StoreArchiveView: View {
    private struct Entry: Identifiable {
        let id: String
        let data: [String: Any]
        var record: StoreRecord { StoreRecord(data: data) }
        var type: String { data["itemType"] as? String ?? record.shareType }
        var date: Date? { StoreDataCompatibility.number(data["archivedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) } }
    }

    private enum Change: String, CaseIterable {
        case restore = "还原", remove = "永久删除"
    }

    @ObservedObject var model: NativeSubStore
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [Entry] = []
    @State private var filter = StoreListFilter.all
    @State private var search = ""
    @State private var selected: Set<String>?
    @State private var folded: Set<String> = []
    @State private var busy = false
    @State private var issue: String?
    @State private var order = false
    @State private var pending: Change?
    @State private var ids: [String] = []

    private let groups = [("sub", "订阅"), ("col", "组合"), ("file", "文件"), ("artifact", "同步任务"), ("share", "分享")]

    private var visible: [Entry] {
        entries.filter { item in
            filter.matches(item.record) && (search.isEmpty || item.record.title.localizedStandardContains(search)
                || (item.data["remark"] as? String ?? "").localizedStandardContains(search))
        }
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection {
                    StoreOutlineField(title: "搜索归档", hint: "名称或备注", text: $search)
                    StoreFilterPicker(records: entries.map(\.record), filter: $filter)
                }
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if busy { StoreLoadingView("正在处理归档") }
                if selected != nil { selectionBar }
                if visible.isEmpty && !busy { StoreGlassSection { Text("没有匹配的归档").foregroundStyle(.secondary) } }
                ForEach(groups, id: \.0) { type, title in
                    let items = visible.filter { $0.type == type }
                    if !items.isEmpty { group(title, type: type, items: items) }
                }
            }
            .navigationTitle("归档")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .task { await load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .primaryAction) {
                    StoreGlassMenu {
                        Button("刷新") { Task { await load() } }
                        Button(selected == nil ? "批量选择" : "退出选择") { selected = selected == nil ? [] : nil }
                        Button("拖动排序") { order = true }.disabled(entries.count < 2 || busy)
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("归档操作") }
                }
            }
            .sheet(isPresented: $order) {
                StoreReorderSheet(title: "归档排序", items: entries.map { StoreOrderRow(id: $0.id, title: $0.record.title) }) { order in
                    _ = try await NativeAPI.json(base: model.backend, "/api/sort/archives", method: "POST", body: order)
                    await load()
                }
            }
            .storeGlassDialog("\(pending?.rawValue ?? "") \(ids.count) 项归档？", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), titleVisibility: .visible) {
                if let pending {
                    Button(pending.rawValue, role: pending == .remove ? .destructive : nil) {
                        let targets = ids
                        Task { await change(pending, targets) }
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }.navigationViewStyle(.stack)
    }

    private func group(_ title: String, type: String, items: [Entry]) -> some View {
        StoreGlassSection {
            DisclosureGroup(title + " · \(items.count)", isExpanded: Binding(
                get: { !folded.contains(type) },
                set: { if $0 { folded.remove(type) } else { folded.insert(type) } }
            )) {
                if selected != nil {
                    Button("选择本组") { selected?.formUnion(items.map(\.id)) }.disabled(busy)
                }
                ForEach(items) { entry in
                    row(entry)
                    if entry.id != items.last?.id { Divider() }
                }
            }
        }
    }

    private func row(_ item: Entry) -> some View {
        HStack(spacing: 12) {
            if let selected {
                Button {
                    if selected.contains(item.id) { self.selected?.remove(item.id) }
                    else { self.selected?.insert(item.id) }
                } label: { Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle") }
                    .accessibilityLabel("选择归档")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.record.title.isEmpty ? item.id : item.record.title)
                if let date = item.date { Text("归档于 " + StoreDateText.string(date)) }
                if let remark = item.data["remark"] as? String, !remark.isEmpty { Text(remark) }
                let tags = StoreRecordDraft.labels(item.data["tag"])
                if !tags.isEmpty { Text(tags.joined(separator: " · ")).foregroundStyle(.secondary) }
            }
            .font(.subheadline)
            Spacer()
            if selected == nil {
                StoreGlassMenu {
                    Button("还原") { prepare(.restore, [item.id]) }
                    Button("永久删除", role: .destructive) { prepare(.remove, [item.id]) }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }.disabled(busy)
            }
        }.frame(minHeight: 44)
    }

    private var selectionBar: some View {
        StoreGlassSection {
            Text("已选 \(selected?.count ?? 0) 项")
            HStack {
                Button("全选") { selected = Set(visible.map(\.id)) }
                Button("取消") { selected = nil }
                Button("还原") { prepare(.restore, Array(selected ?? [])) }.disabled(selected?.isEmpty ?? true)
                Button("删除", role: .destructive) { prepare(.remove, Array(selected ?? [])) }.disabled(selected?.isEmpty ?? true)
            }.buttonStyle(StoreGlassCapsuleButtonStyle())
        }.disabled(busy)
    }

    private func prepare(_ action: Change, _ targets: [String]) {
        ids = targets
        pending = action
    }

    private func load() async {
        guard !busy else { return }
        guard !model.backend.isEmpty else { issue = "请先保存后端连接。"; return }
        busy = true
        defer { busy = false }
        do {
            let result = try await NativeAPI.json(base: model.backend, "/api/archives")
            guard let rows = result as? [[String: Any]] else { throw StoreFailure("后端没有返回归档。") }
            entries = rows.compactMap {
                guard let id = StoreDataCompatibility.text($0["id"]), !id.isEmpty else { return nil }
                return Entry(id: id, data: $0)
            }
            selected = selected?.intersection(entries.map(\.id))
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func change(_ action: Change, _ targets: [String]) async {
        guard !busy, !targets.isEmpty else { return }
        busy = true
        let base = model.backend
        var failed: [String] = []
        for id in targets {
            guard model.backend == base else { break }
            let root = "/api/archives/" + NativeAPI.segment(id)
            do {
                _ = try await NativeAPI.json(base: base, action == .restore ? root + "/restore" : root,
                                              method: action == .restore ? "POST" : "DELETE")
            } catch { failed.append(id) }
        }
        busy = false
        selected = failed.isEmpty ? nil : Set(failed)
        await load()
        if !failed.isEmpty { issue = "\(failed.count) 项\(action.rawValue)失败，可重新选择重试。" }
        if action == .restore { await model.reloadRecords() }
    }
}

