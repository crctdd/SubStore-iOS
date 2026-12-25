import SwiftUI
import UniformTypeIdentifiers

struct StoreRecordEditor: View {
    private enum Panel: String, CaseIterable {
        case display = "显示", source = "内容", process = "操作"
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NativeSubStore
    let route: StoreRecordRoute
    private let base: String
    @State private var draft: StoreRecordDraft
    @State private var panel = Panel.display
    @State private var ready: Bool
    @State private var loading = false
    @State private var working = false
    @State private var dirty = false
    @State private var confirmClose = false
    @State private var issue: String?
    @State private var preview: StoreDraftPreview?
    @State private var rules: [StoreRule] = []
    @State private var quickRule: StoreRule?
    @State private var skipPreview: Set<UUID> = []
    @State private var memberFilter = ""
    @AppStorage(StoreEditorGrouping.key) private var grouping = StoreEditorGrouping.editing
    @State private var reorderRules = false
    @State private var quickExpanded = true
    @AppStorage("store.editor.commonMode") private var commonMode = "expanded"
    @AppStorage("store.editor.actionButtons") private var actionButtons = "responsive"
    @State private var activeMemberTag: StoreListFilter = .all
    /// 成员原地排序（第 26 条）：拖动右侧把手换位，跟手、浮起、换位短震，和主页排序一样。
    @State private var orderingMembers = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotionForMembers
    @State private var draggingMember: String?
    @State private var memberDragY: CGFloat = 0
    @State private var memberConsumed: CGFloat = 0
    @AppStorage("store.editor.membersExpanded") private var membersExpanded = false
    @State private var showAge = false
    @State private var pickMembers = false
    @State private var tagCache = StoreTagCache()

    /// 保存成功后由列表页关闭本页（直接把 sheet 的 item 置空，不依赖环境 dismiss）。
    private let onSaved: (() -> Void)?

    init(model: NativeSubStore, route: StoreRecordRoute, onSaved: (() -> Void)? = nil) {
        self.model = model
        self.route = route
        self.onSaved = onSaved
        base = model.backend
        _draft = State(initialValue: StoreRecordDraft(route: route))
        _ready = State(initialValue: route.item == nil)
    }

    private var kind: StoreKind { route.kind }
    private var file: Bool { kind == .file }
    private var sourceKey: String { draft.mihomo ? "sourceType" : "source" }
    private var source: String { draft.values[sourceKey] as? String ?? "" }
    private var allowedRules: [(String, String)] {
        StoreRule.titles.filter {
            if !file { return $0.0 != StoreRule.addProxies }
            return $0.0 == "Script Operator" || $0.0 == "Response Transformer"
                || (draft.mihomo && $0.0 == StoreRule.addProxies)
        }
    }

    private var screenTitle: String { (route.item == nil ? "新建" : "编辑") + kind.title }

    var body: some View {
        NavigationView {
            StoreGlassForm(header: { header }) {
                if ready {
                    if let issue {
                        StoreGlassSection { Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                    }
                    if working { StoreGlassSection { StoreLoadingView("正在处理") } }
                    if grouping.usesTabs(editing: route.item != nil) {
                        StoreCapsulePicker(Panel.allCases, selection: $panel) { $0.rawValue }
                        switch panel {
                        case .display: display
                        case .source: sourceAndOptions
                        case .process: processing
                        }
                    } else {
                        display
                        sourceAndOptions
                        processing
                    }
                    StoreGroupingSection()
                } else {
                    StoreGlassSection {
                        if loading || issue == nil {
                            StoreLoadingView("正在加载编辑资料")
                        } else {
                            Text(issue ?? "")
                            Button("重试") { Task { await load() } }
                        }
                    }
                }
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarHidden(true)
            .font(.body)
            .storeGlassDialog("放弃未保存的修改？", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .sheet(item: $preview) {
                StoreDraftPreviewScreen(preview: $0, backend: base, refresh: loadPreview)
            }
            .sheet(isPresented: $reorderRules) {
                NavigationView {
                    List {
                        ForEach(rules) { rule in Text(rule.name.isEmpty ? rule.title : rule.name) }
                            .onMove { from, to in rules.move(fromOffsets: from, toOffset: to); dirty = true }
                    }
                    .environment(\.editMode, .constant(.active))
                    .navigationTitle("调整规则顺序")
                    .toolbar { Button("完成") { reorderRules = false } }
                }.navigationViewStyle(.stack)
            }
            .sheet(isPresented: $showAge) {
                StoreAgeHelper(base: base) { publicKey in text("age-public-key").wrappedValue = publicKey }
            }
            .sheet(isPresented: $pickMembers) { memberPicker }
            .task {
                if route.item != nil { await load() }
                if !model.loaded.contains(.subscriptions) { await model.load(.subscriptions) }
            }
        }
        .navigationViewStyle(.stack)
        .interactiveDismissDisabled(dirty || working)
    }

    /// 顶部：取消胶囊 + 标题，下面两个胶囊按钮。直接放在页面上，固定不随内容滚动。
    private var header: some View {
        StoreEditorHeader(title: screenTitle, cancelEnabled: !working, cancel: {
            if dirty { confirmClose = true } else { dismiss() }
        }) {
            StoreEditorAction(title: file ? "即时预览" : "节点对比", symbol: "eye", enabled: ready && !working && hasName) {
                submit(previewOnly: true)
            }
            StoreEditorAction(title: "保存", symbol: "checkmark", enabled: ready && !working && hasName, prominent: true) {
                submit(previewOnly: false)
            }
        }
    }

    private var hasName: Bool {
        !(draft.values["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: 显示

    private var display: some View {
        Group {
            StoreFormHero(icon: text("icon"), name: text("name"), displayName: text("displayName"))
            StoreFormSection {
                StoreFormTagRow(title: "标签", suggestions: suggestions(for: "tag"), value: tags("tag"))
                StoreFormAreaRow(title: "备注", text: text("remark"))
            }
            StoreFormIconSection(url: text("icon"), color: flag("isIconColor", default: true), fit: text("iconFit"))
        }
    }

    // MARK: 内容

    private var sourceAndOptions: some View {
        Group {
            if file { fileSources }
            else { subscriptionContent }
            if !file && commonMode != "hidden" {
                StoreFormSection("协议与连通性", footer: "没改的项保持「跟随默认」") {
                    Button { withAnimation(.easeInOut(duration: 0.18)) { quickExpanded.toggle() } } label: {
                        HStack(spacing: 8) {
                            Text("节点通用选项")
                            Spacer()
                            if quickChanged > 0 {
                                Text("已改 \(quickChanged) 项").font(.caption.weight(.medium))
                                    .foregroundStyle(StorePalette.accent)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(StorePalette.accentFill, in: Capsule())
                            }
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(quickExpanded ? 90 : 0))
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if quickExpanded {
                        StoreQuickOptions(rule: Binding(get: { quickRule }, set: { quickRule = $0; dirty = true }))
                    }
                }
                .onAppear { quickExpanded = commonMode == "expanded" }
            }
        }
    }

    private var quickChanged: Int {
        let args = quickRule?.values["args"] as? [String: Any] ?? [:]
        return args.filter { key, value in
            let text = value as? String ?? ""
            return key == "useless" ? text != "DISABLED" : text != "DEFAULT"
        }.count
    }

    private var mergeMode: String { draft.values["mergeSources"] as? String ?? "" }
    private var usesRemote: Bool { source == "remote" || mergesSources }
    private var usesLocal: Bool { source == "local" || mergesSources }

    @ViewBuilder private var subscriptionContent: some View {
        if kind == .sub {
            StoreFormSection("来源", footer: mergesSources ? "按所选顺序把两边的节点合在一起" : nil) {
                StoreFormSegmentRow(options: [("remote", "远程订阅"), ("local", "本地订阅")], selection: text("source"))
                if mergeMode == "localFirst" {
                    localCode
                    remoteURLs
                } else {
                    if usesRemote { remoteURLs }
                    if usesLocal { localCode }
                }
                StoreFormPickerRow(title: "合并本地与远程", options: [
                    ("", "不合并"), ("localFirst", "本地在前"), ("remoteFirst", "远程在前")
                ], selection: text("mergeSources"))
            }
            if usesRemote {
                StoreFormSection("请求远程订阅") {
                    StoreFormToggleRow(title: "透传客户端 User-Agent", isOn: flag("passThroughUA"))
                    if draft.values["passThroughUA"] as? Bool != true {
                        StoreFormTextRow(title: "User-Agent", text: text("ua"), note: "留空用后端默认")
                    }
                    proxyRow
                    failureRow
                }
            }
            flowSection(collection: false)
        } else {
            StoreFormSection("成员订阅",
                             footer: selectedMembers.count > 1 ? "顺序决定节点的先后" : nil,
                             accessory: {
                HStack(spacing: 14) {
                    if selectedMembers.count > 1 || orderingMembers {
                        Button(orderingMembers ? "完成" : "排序") {
                            draggingMember = nil
                            memberDragY = 0
                            memberConsumed = 0
                            orderingMembers.toggle()
                            if orderingMembers { storeMemberHaptic.prepare() }
                        }
                    }
                    Button(selectedMembers.isEmpty ? "选择订阅" : "选择订阅 · \(selectedMembers.count)") { pickMembers = true }
                }
            }) { members }
            StoreFormSection("按标签自动纳入", footer: "带这些标签的订阅会自动加入") {
                StoreFormTagRow(title: "订阅标签", suggestions: suggestions(for: "subscriptionTags"), value: tags("subscriptionTags"))
            }
            StoreFormSection("请求") {
                proxyRow
                failureRow
            }
            flowSection(collection: true)
        }
        ageSection
    }

    private func flowSection(collection: Bool) -> some View {
        StoreFormSection("流量信息") {
            StoreFormToggleRow(title: "隐藏流量信息", isOn: flag("noFlow"))
            if draft.values["noFlow"] as? Bool != true {
                StoreFormTextRow(title: "自定义流量信息", text: text("subUserinfo"), note: "留空用订阅自带的，也可以填 URL")
                if collection {
                    StoreFormToggleRow(title: "使用首个订阅的流量", isOn: flag("firstSubFlow", default: true))
                }
            }
        }
    }

    private var proxyRow: some View {
        StoreFormTextRow(title: "请求代理", text: text("proxy"), note: "留空直连，可填代理地址、节点或策略")
    }

    private var ageSection: some View {
        StoreFormSection("输出加密", footer: "填写后输出会加密，留空不加密", accessory: {
            Button("生成密钥") { showAge = true }
        }) {
            StoreFormTextRow(title: "AGE 公钥", text: text("age-public-key"))
        }
    }

    private var remoteURLs: some View {
        StoreFormAreaRow(title: file ? "远程地址" : "订阅地址", text: text("url"), monospaced: true,
                         minHeight: 60, countLines: true, note: "每行一个地址")
    }

    private var localCode: some View {
        StoreCodeEditor(title: "本地内容", code: text("content"), language: text("editorLanguage"))
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    private var failureRow: some View {
        var options = [("disabled", "严格报错"), ("enabled", "忽略并提示"), ("quiet", "静默忽略")]
        if !file { options += [("fallbackNotify", "使用缓存并提示"), ("fallbackQuiet", "静默使用缓存")] }
        return StoreFormPickerRow(title: "下载失败时", options: options, selection: failurePolicy)
    }

    @ViewBuilder private var fileSources: some View {
        StoreFormSection("文件类型") {
            StoreFormSegmentRow(options: [("file", "普通文件"), ("mihomoConfig", "Mihomo 配置")], selection: text("type"))
            StoreFormToggleRow(title: "允许下载文件", isOn: flag("download"))
        }
        StoreFormSection("来源", footer: source == "none" ? "内容由下面的处理脚本生成" : nil) {
            if draft.mihomo {
                StoreFormSegmentRow(options: [("subscription", "订阅"), ("collection", "组合"),
                                              ("remote", "远程"), ("local", "本地"), ("none", "无")],
                                    selection: text(sourceKey))
            } else {
                StoreFormSegmentRow(options: [("remote", "远程地址"), ("local", "本地内容")], selection: text(sourceKey))
            }
            if draft.mihomo && ["subscription", "collection"].contains(source) {
                sourceNameRow
            }
            if draft.mihomo && ["local", "remote"].contains(source) {
                StoreFormSegmentRow(options: [("config", "完整配置"), ("proxy", "节点列表")], selection: text("mode"))
            }
            if draft.mihomo && (["subscription", "collection"].contains(source)
                || (["local", "remote"].contains(source) && draft.values["mode"] as? String == "proxy")) {
                StoreFormToggleRow(title: "包含目标不支持的节点", isOn: flag("includeUnsupportedProxy"))
            }
            if ["local", "remote"].contains(source) {
                if mergeMode == "localFirst" {
                    localCode
                    remoteURLs
                } else {
                    if usesRemote { remoteURLs }
                    if usesLocal { localCode }
                }
                StoreFormPickerRow(title: "合并来源", options: [
                    ("", "仅当前来源"), ("localFirst", "本地在前"), ("remoteFirst", "远程在前")
                ], selection: text("mergeSources"))
            }
        }
        StoreFormSection("网络") {
            if usesRemote {
                StoreFormTextRow(title: "请求 User-Agent", text: text("ua"), note: "留空用后端默认")
            }
            proxyRow
            failureRow
        }
        StoreFormSection("流量信息") {
            StoreFormTextRow(title: "信息地址", text: text("subInfoUrl"), keyboard: .URL, note: "留空不显示流量")
            if !(draft.values["subInfoUrl"] as? String ?? "").isEmpty {
                StoreFormTextRow(title: "User-Agent", text: text("subInfoUserAgent"), note: "留空用后端默认")
            }
        }
        ageSection
    }

    /// Mihomo 选订阅或组合时：一行显示当前选择，点开从已有项目里选。
    private var sourceNameRow: some View {
        let kindOfSource: StoreKind = source == "subscription" ? .sub : .collection
        let sources = model.records[kindOfSource] ?? []
        let current = text("sourceName").wrappedValue
        let title = sources.first { $0.name == current }?.title ?? current
        return StoreGlassMenu {
            ForEach(sources) { item in
                Button(item.title) { text("sourceName").wrappedValue = item.name }
            }
        } label: {
            HStack {
                Text(source == "subscription" ? "订阅" : "组合").foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(title.isEmpty ? "选择" : title).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
    }

    private var mergesSources: Bool {
        ["localFirst", "remoteFirst"].contains(draft.values["mergeSources"] as? String ?? "")
    }

    private var failurePolicy: Binding<String> {
        let key = file ? "ignoreFailedRemoteFile" : "ignoreFailedRemoteSub"
        return Binding(get: {
            if draft.values[key] as? Bool == true { return "quiet" }
            return draft.values[key] as? String ?? "disabled"
        }, set: { update(key, $0) })
    }

    private var selectedMembers: [String] { draft.values["subscriptions"] as? [String] ?? [] }

    /// 已选成员：一行一个，右侧红色减号移除。
    @ViewBuilder private var members: some View {
        let candidates = model.records[.sub] ?? []
        if selectedMembers.isEmpty {
            VStack(spacing: 4) {
                Text("还没有选择订阅").font(.subheadline.weight(.semibold))
                Text("点右上角「选择订阅」，或用下面的标签自动加入").font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18).padding(.horizontal, 16)
        } else {
            ForEach(Array(selectedMembers.enumerated()), id: \.element) { entry in
                let item = candidates.first { $0.name == entry.element }
                let title = item?.title ?? entry.element
                let labels = StoreRecordDraft.labels(item?.data["tag"])
                HStack(spacing: 12) {
                    Text(String(title.prefix(1)))
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(StorePalette.accent)
                        .frame(width: 30, height: 30)
                        .background(StorePalette.accentFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).lineLimit(1)
                        Text(labels.isEmpty ? "无标签" : labels.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if orderingMembers {
                        // 排序时右侧是拖动把手：按住上下拖动换位
                        Image(systemName: "line.3.horizontal")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { memberDragChanged(entry.element, $0.translation.height) }
                                .onEnded { _ in memberDragEnded() })
                            .accessibilityLabel("拖动排序 \(title)")
                            .accessibilityAdjustableAction { direction in
                                moveMember(entry.offset, by: direction == .increment ? 1 : -1)
                            }
                    } else {
                        Button {
                            update("subscriptions", selectedMembers.filter { $0 != entry.element })
                        } label: {
                            Image(systemName: "minus.circle.fill").font(.title3)
                                .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除 \(title)")
                    }
                }
                .padding(.leading, 16).padding(.trailing, 6)
                .frame(minHeight: 54)
                .background {
                    if draggingMember == entry.element {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.regularMaterial)
                            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
                    }
                }
                .scaleEffect(draggingMember == entry.element ? 1.03 : 1)
                .offset(y: draggingMember == entry.element ? memberDragY - memberConsumed : 0)
                .zIndex(draggingMember == entry.element ? 1 : 0)
                .storeGlassContextMenu {
                    Button("上移") { moveMember(entry.offset, by: -1) }.disabled(entry.offset == 0)
                    Button("下移") { moveMember(entry.offset, by: 1) }.disabled(entry.offset == selectedMembers.count - 1)
                }
            }
        }
    }

    /// 选择订阅：搜索、按标签筛选、全选 / 取消当前结果、逐个勾选。
    private var memberPicker: some View {
        let candidates = model.records[.sub] ?? []
        let allTags = StoreRecordDraft.labels(candidates.flatMap { StoreRecordDraft.labels($0.data["tag"]) })
        let visible = candidates.filter {
            let labels = StoreRecordDraft.labels($0.data["tag"])
            let termMatch = memberFilter.isEmpty || $0.title.localizedStandardContains(memberFilter)
                || $0.name.localizedStandardContains(memberFilter) || labels.contains { $0.localizedStandardContains(memberFilter) }
            return activeMemberTag.matches($0) && termMatch
        }
        return NavigationView {
            StoreGlassForm {
                StoreFormSection {
                    StoreFormTextRow(title: "搜索", text: $memberFilter)
                    StoreFormRow {
                        HStack {
                            Text("按标签筛选")
                            Spacer()
                            StoreMenuPicker(options: [(StoreListFilter.all, "全部"), (.untagged, "未打标签")]
                                                + allTags.map { (StoreListFilter.tag($0), $0) },
                                            selection: $activeMemberTag)
                        }
                    }
                }
                StoreFormSection("\(visible.count) 个订阅") {
                    StoreFormButtonBar {
                        Button("全选当前结果") {
                            update("subscriptions", selectedMembers + visible.map(\.name).filter { !selectedMembers.contains($0) })
                        }
                        Button("取消当前结果") {
                            let names = Set(visible.map(\.name))
                            update("subscriptions", selectedMembers.filter { !names.contains($0) })
                        }
                    }
                    ForEach(visible) { item in
                        let on = selectedMembers.contains(item.name)
                        Button {
                            let current = selectedMembers
                            update("subscriptions", on ? current.filter { $0 != item.name } : current + [item.name])
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(on ? StorePalette.accent : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).lineLimit(1)
                                    let labels = StoreRecordDraft.labels(item.data["tag"])
                                    Text(labels.isEmpty ? "无标签" : labels.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("选择订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { pickMembers = false } }
        }
        .navigationViewStyle(.stack)
    }

    /// 拖动中：手指越过半行就和相邻成员换位并短震（逻辑同主页排序）。
    private func memberDragChanged(_ name: String, _ height: CGFloat) {
        if draggingMember != name {
            draggingMember = name
            memberConsumed = 0
            storeMemberHaptic.prepare()
        }
        memberDragY = height
        let step: CGFloat = 54.5
        let dy = height - memberConsumed
        guard let index = selectedMembers.firstIndex(of: name) else { return }
        if dy > step / 2, index + 1 < selectedMembers.count {
            withAnimation(reduceMotionForMembers ? nil : .easeInOut(duration: 0.15)) { moveMember(index, by: 1) }
            memberConsumed += step
            storeMemberHaptic.selectionChanged()
            storeMemberHaptic.prepare()
        } else if dy < -step / 2, index > 0 {
            withAnimation(reduceMotionForMembers ? nil : .easeInOut(duration: 0.15)) { moveMember(index, by: -1) }
            memberConsumed -= step
            storeMemberHaptic.selectionChanged()
            storeMemberHaptic.prepare()
        }
    }

    private func memberDragEnded() {
        withAnimation(reduceMotionForMembers ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
            draggingMember = nil
            memberDragY = 0
            memberConsumed = 0
        }
    }

    private func moveMember(_ index: Int, by amount: Int) {
        var names = draft.values["subscriptions"] as? [String] ?? []
        guard names.indices.contains(index), names.indices.contains(index + amount) else { return }
        names.swapAt(index, index + amount)
        update("subscriptions", names)
    }

    /// 标签候选只在记录变化时重算一次，不再每次输入都把所有记录的标签翻一遍（第 19 条）。
    private func suggestions(for key: String) -> [String] {
        let kinds: [StoreKind] = key == "subscriptionTags" ? [.sub] : file ? [.file] : [.sub, .collection]
        let records = kinds.flatMap { model.records[$0] ?? [] }
        let stamp = records.map(\.id).joined(separator: "\u{1F}").hashValue
        if let cached = tagCache.values[key], tagCache.stamps[key] == stamp { return cached }
        let labels = StoreRecordDraft.labels(records.flatMap { StoreRecordDraft.labels($0.data["tag"]) })
        tagCache.values[key] = labels
        tagCache.stamps[key] = stamp
        return labels
    }

    private var processing: some View {
        StoreFormSection(file ? "文件处理" : "节点处理",
                         footer: rules.count > 1 ? "从上到下依次执行，关掉开关会跳过该规则" : nil,
                         accessory: {
            if rules.count > 1 { Button("排序") { reorderRules = true } }
        }) {
            if rules.isEmpty {
                VStack(spacing: 4) {
                    Text("还没有处理规则").font(.subheadline.weight(.semibold))
                    Text(file ? "内容原样输出" : "节点原样输出").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
            ForEach(Array(rules.enumerated()), id: \.element.id) { entry in
                ruleRow(entry.element, index: entry.offset)
            }
            StoreFormButtonBar {
                StoreGlassMenu {
                    ForEach(allowedRules, id: \.0) { option in
                        Button(option.1) { addRule(option.0) }
                    }
                } label: { Label("添加规则", systemImage: "plus.circle") }
                Button { importRule() } label: { Label("从剪贴板导入", systemImage: "doc.on.clipboard") }
            }
        }
    }

    /// 规则行：序号、名称、启用开关、进入编辑。长按可上移、下移、复制、删除。
    private func ruleRow(_ rule: StoreRule, index: Int) -> some View {
        HStack(spacing: 12) {
            NavigationLink {
                StoreRuleEditor(rule: rule, previewEnabled: !skipPreview.contains(rule.id), model: model) { updated, include in
                    if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = updated }
                    if include { skipPreview.remove(rule.id) } else { skipPreview.insert(rule.id) }
                    dirty = true
                }
                .navigationBarHidden(false)
            } label: {
                HStack(spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StorePalette.accent)
                        .frame(width: 24, height: 24)
                        .background(StorePalette.accentFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.name.isEmpty ? rule.title : rule.name).lineLimit(1)
                        if !rule.enabled {
                            Text("已停用").font(.caption).foregroundStyle(.secondary)
                        } else if skipPreview.contains(rule.id) {
                            Text("不参与预览").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .opacity(rule.enabled ? 1 : 0.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle("启用", isOn: Binding(get: {
                rules.first { $0.id == rule.id }?.enabled ?? false
            }, set: { enabled in
                guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
                rules[index].values["disabled"] = !enabled
                dirty = true
            }))
            .labelsHidden()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .storeGlassContextMenu {
            Button("上移") { move(rule, by: -1) }
            Button("下移") { move(rule, by: 1) }
            Button(skipPreview.contains(rule.id) ? "在预览中使用" : "不在预览中使用") {
                if skipPreview.contains(rule.id) { skipPreview.remove(rule.id) } else { skipPreview.insert(rule.id) }
            }
            Button("复制规则") {
                StoreClipboard.copy(StoreRule.prettyJSON(["source": ruleSource, "data": rule.values]))
            }
            Button("删除", role: .destructive) {
                rules.removeAll { $0.id == rule.id }
                skipPreview.remove(rule.id)
                dirty = true
            }
        }
    }

    private func addRule(_ type: String) {
        let rule = StoreRule(type: type)
        rules.append(rule)
        if type == "Response Transformer" { skipPreview.insert(rule.id) }
        dirty = true
    }

    private var ruleSource: String { file ? "file" : "sub" }

    private func importRule() {
        do {
            guard let content = UIPasteboard.general.string?.data(using: .utf8) else {
                throw StoreFailure("剪贴板没有规则。")
            }
            let rule = try StoreDataCompatibility.rule(content, forFile: file, allowed: Set(allowedRules.map(\.0)))
            rules.append(rule)
            if rule.type == "Response Transformer" { skipPreview.insert(rule.id) }
            dirty = true
        } catch { issue = error.localizedDescription }
    }

    private func move(_ rule: StoreRule, by amount: Int) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }), rules.indices.contains(index + amount) else { return }
        rules.swapAt(index, index + amount)
        dirty = true
    }

    private func update(_ key: String, _ value: Any) {
        draft.values[key] = value
        dirty = true
    }

    private func text(_ key: String) -> Binding<String> {
        Binding(get: { draft.values[key] as? String ?? "" }, set: { update(key, $0) })
    }

    private func tags(_ key: String) -> Binding<String> {
        Binding(get: {
            if let raw = draft.values[key] as? String { return raw }
            return StoreRecordDraft.labels(draft.values[key]).joined(separator: ", ")
        }, set: { update(key, $0) })
    }

    private func flag(_ key: String, default initial: Bool = false) -> Binding<Bool> {
        Binding(get: { draft.values[key] as? Bool ?? initial }, set: { update(key, $0) })
    }

    private func load() async {
        guard !loading && !ready else { return }
        loading = true
        defer { loading = false }
        do {
            let data = try await model.recordDetail(route, base: base)
            draft = StoreRecordDraft(route: route, detail: data)
            let all = (data["process"] as? [[String: Any]] ?? []).map(StoreRule.init(values:))
            quickRule = all.first { $0.type == StoreRule.quick }
            rules = all.filter { $0.type != StoreRule.quick }
            skipPreview = Set(rules.filter { $0.type == "Response Transformer" }.map(\.id))
            issue = nil
            ready = true
        } catch { issue = error.localizedDescription }
    }

    private func submit(previewOnly: Bool) {
        guard !working else { return }
        working = true
        issue = nil
        Task {
            defer { working = false }
            do {
                if previewOnly {
                    preview = try await loadPreview()
                } else {
                    let body = try payload(preview: false)
                    let name = body["name"] as? String ?? ""
                    if route.item?.name != name, model.records[kind]?.contains(where: { $0.name == name }) == true {
                        throw StoreFailure("该名称已存在。")
                    }
                    try await model.saveRecord(route, base: base, values: body)
                    // 先复位，避免 interactiveDismissDisabled(dirty || working) 拦住收起
                    dirty = false
                    working = false
                    if let onSaved { onSaved() } else { dismiss() }
                }
            } catch { issue = error.localizedDescription }
        }
    }

    private func payload(preview: Bool) throws -> [String: Any] {
        var body = try draft.payload(original: route.item?.name, preview: preview,
                                     skipping: skipPreview, rules: rules, quickRule: quickRule)
        if !file && body["source"] as? String == "remote" && body["passThroughUA"] as? Bool == true {
            body["ua"] = ""
        }
        return body
    }

    private func loadPreview() async throws -> StoreDraftPreview {
        guard model.backend == base else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
        let result = try await NativeAPI.json(base: base, "/api/preview/\(kind.rawValue)", method: "POST",
                                               body: try payload(preview: true))
        return StoreDraftPreview(raw: result)
    }

}

struct StoreDraftPreview: Identifiable {
    struct Node: Identifiable {
        let id: Int
        let sourceID: String?
        let name: String
        let type: String
        let address: String
        let raw: [String: Any]
    }

    let id = UUID()
    let original: String
    let processed: String
    let before: [Node]
    let after: [Node]
    let removed: [Node]

    init(raw: Any?) {
        let value = raw as? [String: Any]
        let result = value?["processed"] ?? raw
        original = value?["original"].map(StoreRule.prettyJSON) ?? ""
        processed = result.map(StoreRule.prettyJSON) ?? ""
        let source = Self.nodes(value?["original"])
        let output = Self.nodes(result)
        before = source
        after = output
        let ids = Set(output.compactMap(\.sourceID))
        removed = source.filter { $0.sourceID.map { !ids.contains($0) } ?? false }
    }

    static func nodes(_ value: Any?) -> [Node] {
        guard let data = value as? [[String: Any]] else { return [] }
        return data.enumerated().compactMap { index, item in
            guard let name = item["name"] as? String else { return nil }
            let sourceID = item["id"] as? String ?? (item["id"] as? NSNumber)?.stringValue
            let host = item["server"] as? String ?? (item["addresses"] as? [String])?.joined(separator: ", ") ?? ""
            let port = item["port"] as? String ?? (item["port"] as? NSNumber)?.stringValue ?? ""
            let address = [host, port].filter { !$0.isEmpty }.joined(separator: ":")
            return Node(id: index, sourceID: sourceID, name: name, type: item["type"] as? String ?? "",
                        address: address, raw: item)
        }
    }
}

private struct StoreDraftPreviewScreen: View {
    private enum ResultSide: String, CaseIterable {
        case after = "处理后", before = "处理前", removed = "已过滤"
    }

    @Environment(\.dismiss) private var dismiss
    let backend: String
    let refresh: () async throws -> StoreDraftPreview
    @State private var preview: StoreDraftPreview
    @State private var selectedNode: StoreDraftPreview.Node?
    @State private var showLogs = false
    @State private var busy = false
    @State private var issue: String?
    @State private var side = ResultSide.after
    @State private var search = ""
    @State private var raw = false

    init(preview: StoreDraftPreview, backend: String, refresh: @escaping () async throws -> StoreDraftPreview) {
        _preview = State(initialValue: preview)
        self.backend = backend
        self.refresh = refresh
    }

    private var nodes: [StoreDraftPreview.Node] {
        switch side {
        case .before: return preview.before
        case .after: return preview.after
        case .removed: return preview.removed
        }
    }

    private var output: String {
        switch side {
        case .before: return preview.original
        case .after: return preview.processed
        case .removed: return nodes.map(\.name).joined(separator: "\n")
        }
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                if busy { StoreLoadingView("正在更新预览") }
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if !preview.original.isEmpty {
                    let sides: [ResultSide] = preview.removed.isEmpty ? [.after, .before] : [.after, .before, .removed]
                    StoreCapsulePicker(sides, selection: $side) { $0.rawValue }
                }
                if !nodes.isEmpty && !raw {
                    StoreGlassSection {
                        StoreOutlineField(title: "搜索", hint: "节点名称、协议或地址", text: $search)
                        HStack {
                            StoreGlassMenu("复制") {
                                Button("节点名称") { StoreClipboard.copy(nodes.map(\.name).joined(separator: "\n")) }
                                Button("节点名称及协议") {
                                    StoreClipboard.copy(nodes.map { $0.name + " · " + $0.type }.joined(separator: "\n"))
                                }
                            }
                            Spacer()
                            Button("查看原始结果") { raw = true }
                        }
                    }
                    nodeList
                } else {
                    StoreGlassSection {
                        if !nodes.isEmpty { Button("查看节点列表") { raw = false } }
                        if output.isEmpty { Text("没有预览内容").foregroundStyle(.secondary) }
                        else {
                            Button("复制结果") { StoreClipboard.copy(output) }
                            if nodes.isEmpty {
                                StoreOutlineField(title: "查找内容", hint: "文本", text: $search)
                            }
                            Text(displayedText).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showLogs = true } label: { Image(systemName: "list.bullet.rectangle") }
                        .accessibilityLabel("日志")
                    Button(action: reloadPreview) { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新预览").disabled(busy)
                }
            }
            .sheet(isPresented: $showLogs) { StoreLogsView(backend: backend) }
            .sheet(item: $selectedNode) { node in
                StoreNodeDetails(title: node.name, record: node.raw, backend: backend)
            }
            .onChange(of: side) { _ in search = "" }
        }.navigationViewStyle(.stack)
    }

    private func reloadPreview() {
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                preview = try await refresh()
                if side == .removed && preview.removed.isEmpty { side = .after }
            } catch { issue = error.localizedDescription }
        }
    }

    private var displayedText: String {
        guard nodes.isEmpty, !search.isEmpty else { return output }
        return output.split(whereSeparator: \.isNewline)
            .filter { $0.localizedStandardContains(search) }.joined(separator: "\n")
    }

    private var nodeList: some View {
        let results = nodes.filter {
            search.isEmpty || $0.name.localizedStandardContains(search)
                || $0.address.localizedStandardContains(search) || $0.type.localizedStandardContains(search)
        }
        return LazyVStack(alignment: .leading, spacing: 0) {
            Text("\(results.count) 个节点").font(.subheadline.weight(.semibold)).padding(14)
            ForEach(results) { node in
                Divider().padding(.horizontal, 14)
                Button { selectedNode = node } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(node.name).font(.body.weight(.medium))
                            Text([node.type, node.address].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(14).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StorePanelSurface())
    }
}






/// 编辑页标签候选的缓存（引用类型，读写不触发重绘）。
final class StoreTagCache {
    var values: [String: [String]] = [:]
    var stamps: [String: Int] = [:]
}

/// 成员排序换位时的短震。
private let storeMemberHaptic = UISelectionFeedbackGenerator()
