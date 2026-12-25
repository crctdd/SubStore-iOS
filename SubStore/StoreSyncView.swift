import SwiftUI

struct StoreSyncView: View {
    private struct EditRoute: Identifiable {
        var original: StoreRecord?
        var id: String { original?.id ?? "new" }
    }

    @ObservedObject var model: NativeSubStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var artifacts: [StoreRecord] = []
    @State private var filter = StoreListFilter.all
    @State private var query = ""
    @State private var artifactStore: String?
    @State private var artifactStoreStatus: String?
    @State private var globalCron = ""
    @State private var gitLab = false
    @State private var cronSupported = true
    @State private var issue: String?
    @State private var busy = false
    @State private var editor: EditRoute?
    @State private var order = false
    @State private var restore = false
    @State private var showStore = false
    @State private var removal: StoreRecord?
    @State private var showRemoval = false

    var body: some View {
        NavigationView {
            StoreGlassForm {
                overview
                StoreGlassSection {
                    StoreOutlineField(title: "查找同步任务", hint: "名称、标签或备注", text: $query)
                    StoreFilterPicker(records: artifacts, filter: $filter)
                }
                if busy { StoreLoadingView("正在处理同步任务") }
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if visible.isEmpty && !busy { StoreGlassSection { Text("没有匹配的同步任务") } }
                ForEach(visible) { row($0) }
            }
            .navigationTitle("同步配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(busy) }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { order = true } label: { Image(systemName: "line.3.horizontal") }
                        .accessibilityLabel("排序").disabled(artifacts.count < 2 || busy)
                    Button { editor = EditRoute() } label: { Image(systemName: "plus") }
                        .accessibilityLabel("新建同步任务").disabled(busy || model.backend.isEmpty)
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .sheet(item: $editor, onDismiss: { Task { await load() } }) { route in
                StoreSyncEditor(model: model, initial: route.original, tasks: artifacts, globalCron: globalCron, cronSupported: cronSupported)
            }
            .sheet(isPresented: $order) {
                StoreReorderSheet(title: "同步任务顺序", items: artifacts.map { StoreOrderRow(id: $0.name, title: $0.title) }) {
                    _ = try await NativeAPI.json(base: model.backend, "/api/sort/artifacts", method: "POST", body: $0)
                    await load()
                }
            }
            .storeGlassDialog("从同步仓库恢复任务？", isPresented: $restore, titleVisibility: .visible) {
                Button("从仓库恢复", role: .destructive) { run("/api/artifacts/restore") }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此操作会使用仓库内的配置更新同步任务。仓库状态 \(artifactStoreStatus ?? "未知")。")
            }
            .storeGlassDialog("删除同步任务？", isPresented: $showRemoval, titleVisibility: .visible) {
                if let removal {
                    Button("移至归档") { delete(removal, archive: true) }
                    Button("永久删除", role: .destructive) { delete(removal, archive: false) }
                }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showStore) {
                NavigationView {
                    StoreGlassForm {
                        StoreGlassSection("同步仓库") {
                            Text("状态 " + (artifactStoreStatus ?? "未知"))
                            if let artifactStore, let url = Self.httpURL(artifactStore) {
                                Text(artifactStore).textSelection(.enabled)
                                Link("打开仓库", destination: url)
                                Button("复制地址") { StoreClipboard.copy(url) }
                            }
                        }
                    }
                    .navigationTitle("同步仓库")
                    .toolbar { Button("关闭") { showStore = false } }
                }.navigationViewStyle(.stack)
            }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(busy)
    }

    private var visible: [StoreRecord] {
        artifacts.filter { item in
            filter.matches(item) && (query.isEmpty || item.title.localizedStandardContains(query)
                || item.name.localizedStandardContains(query) || (item.data["remark"] as? String ?? "").localizedStandardContains(query))
        }
    }

    private var overview: some View {
        StoreGlassSection("定时与仓库") {
            Label(globalCron.isEmpty ? "未配置全局定时" : "全局定时 " + globalCron, systemImage: "clock")
            HStack {
                Button("全部同步") { run("/api/sync/artifacts") }.disabled(artifacts.isEmpty || busy)
                if !gitLab { Button("从仓库恢复") { restore = true }.disabled(artifactStore == nil || busy) }
                Button("查看仓库") { showStore = true }
            }.buttonStyle(StoreGlassCapsuleButtonStyle())
        }
    }

    private func row(_ item: StoreRecord) -> some View {
        StoreGlassSection {
            HStack {
                Button { editor = EditRoute(original: item) } label: {
                    HStack {
                        StoreRecordIcon(item: item, kind: .artifact, fallbackOnly: false).frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text(sourceName(item) + " · " + (item.data["platform"] as? String ?? "原始文件"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).disabled(busy)
                StoreGlassMenu {
                    Button("编辑") { editor = EditRoute(original: item) }
                    Button("同步此任务") { run("/api/sync/artifact/" + NativeAPI.segment(item.name)) }
                    if let url = (item.data["url"] as? String).flatMap(Self.httpURL) {
                        Button("复制同步链接") { StoreClipboard.copy(url) }
                        Button("打开同步结果") { openURL(url) }
                    }
                    if let source = sourceURL(item) {
                        Button("预览来源") { openURL(source) }
                        Button("复制来源地址") { StoreClipboard.copy(source) }
                    }
                    Button("删除", role: .destructive) { removal = item; showRemoval = true }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                    .disabled(busy)
            }
            let tags = StoreRecordDraft.labels(item.data["tag"])
            if !tags.isEmpty { Text(tags.joined(separator: " · ")).font(.caption) }
            if let remark = item.data["remark"] as? String, !remark.isEmpty { Text(remark).font(.subheadline) }
            if let cron = item.data["cron"] as? String, !cron.isEmpty { Text("任务定时 " + cron).font(.caption) }
            if let updated = StoreDataCompatibility.number(item.data["updated"]), updated > 0 {
                Text("上次同步 " + StoreDateText.string(Date(timeIntervalSince1970: updated > 1e12 ? updated / 1000 : updated))).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func sourceName(_ item: StoreRecord) -> String {
        item.data["source"] as? String ?? "未选择来源"
    }

    private func sourceURL(_ item: StoreRecord) -> URL? {
        guard let name = item.data["source"] as? String, !name.isEmpty else { return nil }
        let kind: StoreKind
        switch item.data["type"] as? String {
        case "file": kind = .file
        case "collection": kind = .collection
        default: kind = .sub
        }
        let query = ["includeUnsupportedProxy", "prettyYaml"].filter { item.data[$0] as? Bool == true }
            .map { URLQueryItem(name: $0, value: "true") }
        let target = item.data["platform"] as? String
        return model.downloadURL(StoreRecord(data: ["name": name]), kind: kind,
                                 publicAddress: false, target: target, options: query)
    }

    static func httpURL(_ string: String) -> URL? {
        guard let url = URL(string: string), ["http", "https"].contains(url.scheme ?? ""), url.host != nil else { return nil }
        return url
    }

    private func load() async {
        guard !busy else { return }
        let base = model.backend
        guard !base.isEmpty else { issue = "请先保存后端连接。"; return }
        busy = true
        defer { busy = false }
        async let settings = try? NativeAPI.json(base: base, "/api/settings") as? [String: Any]
        async let env = try? NativeAPI.json(base: base, "/api/utils/env") as? [String: Any]
        do {
            let raw = try await NativeAPI.json(base: base, "/api/artifacts")
            guard let rows = raw as? [[String: Any]] else { throw StoreFailure("后端没有返回同步任务。") }
            artifacts = rows.map(StoreRecord.init)
            issue = nil
        } catch { issue = error.localizedDescription }
        let (config, info) = await (settings, env)
        let store = config?["artifactStore"] as? String
        artifactStore = store?.isEmpty == false ? store : nil
        artifactStoreStatus = config?["artifactStoreStatus"] as? String
        gitLab = config?["syncPlatform"] as? String == "gitlab"
        let meta = info?["meta"] as? [String: Any]
        let node = meta?["node"] as? [String: Any]
        let vars = node?["env"] as? [String: Any]
        globalCron = vars?["SUB_STORE_BACKEND_SYNC_CRON"] as? String ?? ""
        if let backend = info?["backend"] as? String { cronSupported = backend == "Node" }
    }

    private func run(_ path: String, method: String = "GET", query: [URLQueryItem] = []) {
        guard !busy else { return }
        let base = model.backend
        busy = true
        issue = nil
        Task {
            do {
                _ = try await NativeAPI.json(base: base, path, method: method, query: query)
                busy = false
                await load()
            } catch {
                busy = false
                issue = error.localizedDescription
            }
        }
    }

    private func delete(_ record: StoreRecord, archive: Bool) {
        run("/api/artifact/" + NativeAPI.segment(record.name), method: "DELETE",
            query: [.init(name: "mode", value: archive ? "archive" : "permanent")])
    }
}

private struct StoreSyncEditor: View {
    @ObservedObject var model: NativeSubStore
    let initial: StoreRecord?
    let tasks: [StoreRecord]
    let globalCron: String
    let cronSupported: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: Any]
    @State private var issue: String?
    @State private var busy = false
    @State private var age = false
    @State private var sourceSearch = ""
    private let base: String

    init(model: NativeSubStore, initial: StoreRecord?, tasks: [StoreRecord], globalCron: String, cronSupported: Bool) {
        self.model = model
        self.initial = initial
        self.tasks = tasks
        self.globalCron = globalCron
        self.cronSupported = cronSupported
        base = model.backend
        _values = State(initialValue: initial?.data ?? ["type": "file", "platform": "Stash", "upload": true, "sync": false])
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection("显示") {
                    StoreOutlineField(title: "名称", hint: "英文字母、数字、点、下划线或连字符", text: text("name"))
                        .disabled(initial != nil)
                    StoreOutlineField(title: "显示名称", hint: "选填", text: text("displayName"))
                    StoreTextArea("备注", text: text("remark"), minHeight: 72)
                    StoreTagField(title: "标签", suggestions: tasks.flatMap { StoreRecordDraft.labels($0.data["tag"]) }, value: tags)
                    StoreIconFields(url: text("icon"), color: flag("isIconColor", fallback: true), fit: text("iconFit"))
                }
                sourceSection
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if busy { StoreLoadingView("正在保存同步任务") }
            }
            .navigationTitle(initial == nil ? "新建同步任务" : "编辑同步任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(busy) }
            }
            .task {
                if !model.loaded.contains(.subscriptions) { await model.load(.subscriptions) }
                if !model.loaded.contains(.files) { await model.load(.files) }
                if let initial {
                    if let record = (try? await NativeAPI.json(base: base, "/api/artifact/" + NativeAPI.segment(initial.name))) as? [String: Any] {
                        for (key, value) in record where values[key] == nil { values[key] = value }
                    }
                }
            }
            .sheet(isPresented: $age) { StoreAgeHelper(base: base) { values["age-public-key"] = $0 } }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(busy)
    }

    private var sourceKind: StoreKind {
        switch values["type"] as? String {
        case "collection": return .collection
        case "file": return .file
        default: return .sub
        }
    }

    private var sourceSection: some View {
        StoreGlassSection("内容与同步") {
            StoreChoicePicker(title: "来源类型", options: [("subscription", "订阅"), ("collection", "组合"), ("file", "文件")],
                              selection: Binding(get: { values["type"] as? String ?? "subscription" }, set: {
                                  if values["type"] as? String != $0 { values["source"] = "" }
                                  values["type"] = $0
                              }))
            StoreOutlineField(title: "查找来源", hint: "名称", text: $sourceSearch)
            StoreChoicePicker(title: "来源", options: [("", "请选择")] + (model.records[sourceKind] ?? [])
                .filter { sourceSearch.isEmpty || $0.title.localizedStandardContains(sourceSearch) }.map { ($0.name, $0.title) },
                              selection: text("source"))
            StoreOutlineField(title: "AGE 公钥", hint: "选填", text: text("age-public-key"))
            Button("AGE 密钥工具") { age = true }
            Toggle("同步至云端", isOn: flag("upload", fallback: true))
            StoreOutlineField(title: "定时 Cron", hint: globalCron.isEmpty ? "留空则使用全局定义" : globalCron, text: text("cron"))
                .disabled(!cronSupported)
            if sourceKind != .file {
                Toggle("包含不受支持的节点", isOn: flag("includeUnsupportedProxy"))
                Toggle("格式化 YAML", isOn: flag("prettyYaml"))
                StoreChoicePicker(title: "输出平台", options: StorePlatforms.all + [("Clash", "Clash（旧版）")],
                                  selection: text("platform"))
            }
        }
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { StoreDataCompatibility.text(values[key]) ?? "" }, set: { values[key] = $0 })
    }

    private func flag(_ key: String, fallback: Bool = false) -> Binding<Bool> {
        Binding(get: { values[key] as? Bool ?? fallback }, set: { values[key] = $0 })
    }

    private var tags: Binding<String> {
        Binding(get: {
            (values["tag"] as? String) ?? StoreRecordDraft.labels(values["tag"]).joined(separator: ", ")
        }, set: { values["tag"] = $0 })
    }

    private func save() {
        guard !busy else { return }
        let name = text("name").wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil,
              ![".", "..", "UNTITLED"].contains(name), !text("source").wrappedValue.isEmpty else {
            issue = "请输入有效名称并选择来源。"
            return
        }
        guard initial != nil || !tasks.contains(where: { $0.name == name }) else { issue = "任务名称已存在。"; return }
        var payload = values
        payload["name"] = name
        payload["tag"] = StoreRecordDraft.labels(values["tag"])
        payload["display-name"] = payload["displayName"]
        payload["cron"] = text("cron").wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        for key in ["iconFit", "age-public-key"] where text(key).wrappedValue.isEmpty {
            payload[key] = initial == nil ? nil : NSNull()
        }
        let path = initial.map { "/api/artifact/" + NativeAPI.segment($0.name) } ?? "/api/artifacts"
        let method = initial == nil ? "POST" : "PATCH"
        busy = true
        Task {
            defer { busy = false }
            do {
                guard model.backend == base else { throw StoreFailure("连接已切换。") }
                _ = try await NativeAPI.json(base: base, path, method: method, body: payload)
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}

