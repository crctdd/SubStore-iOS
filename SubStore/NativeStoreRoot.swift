import SwiftUI
import UniformTypeIdentifiers

enum StorePalette {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    static let accent = pair(0x0755AF, 0x88BFFF)
    static let backdrop = pair(0xE8F2FD, 0x132033)
    static let accentFill = pair(0xE1EEFD, 0x203B57)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let background = Color(uiColor: .systemGroupedBackground)
}

/// 胶囊、按钮等的玻璃：所有系统版本统一用自定义透明蒙板玻璃（不用系统 glassEffect）。
struct StoreGlass<Shape: InsettableShape>: ViewModifier {
    let shape: Shape

    func body(content: Content) -> some View {
        // 悬浮的导航栏、工具栏、按钮盖在内容上，保留实时模糊和原来的透明度（用户 2026-12-24：改回以前的样子）
        content.modifier(StoreGlassSurface(shape: shape, floating: true))
    }
}

struct StoreShareRoute: Identifiable {
    var kind: StoreKind = .sub
    var name = ""
    var item: StoreRecord?
    var id: String { item?.id ?? kind.rawValue + name }
}

struct NativeStoreRoot: View {
    @StateObject private var model = NativeSubStore()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var redact = StorePrivacy.isHidden(StorePrivacy.settingsKey)
    @State private var maskList = StorePrivacy.isHidden(StorePrivacy.listKey)
    @State private var page: StorePage = .subscriptions
    @State private var kind: StoreKind = .sub
    @State private var sharing: StoreShareRoute?
    @State private var editor: StoreRecordRoute?
    @State private var showAdvanced = false
    @State private var exported: StoreExportRoute?
    @State private var nodeRoute: StoreSubscriptionNodes.Route?
    @State private var utility: StoreUtility?
    @State private var removal: StoreRecord?
    @State private var showRemoval = false
    @State private var showSearch = false
    @State private var keyboardVisible = false
    @State private var actionInProgress = false
    @State private var ordering: StoreOrderDraft?
    @State private var draggedOrderID: String?
    // 排序拖动：被拖的条目、手指位移、已经通过交换「消化」掉的位移、各行尺寸
    @State private var dragging: String?
    @State private var dragTranslation: CGSize = .zero
    @State private var dragConsumed: CGSize = .zero
    @State private var rowSizes: [String: CGSize] = [:]
    @State private var savingOrder = false

    @State private var filter = StoreListFilter.all
    @State private var shareKind: StoreKind?
    @State private var chosenShares: Set<String>?
    @State private var confirmBatchDelete = false
    @State private var importer = false
    @State private var importFiles = false
    @State private var exportDocument: StoreDocument?
    @State private var exportName = ""
    @State private var showExporter = false
    @State private var flowRevisions: [String: Int] = [:]
    @AppStorage("store.list.simple") private var simple = false
    @AppStorage("store.list.remarks") private var showRemarks = true
    @AppStorage("store.list.showIcon") private var showIcons = true
    @AppStorage("store.list.defaultIcons") private var defaultIcons = false
    @AppStorage("store.list.hideFiles") private var hideFiles = false
    @AppStorage("store.list.hideShares") private var hideShares = false
    @AppStorage("store.list.floatingAdd") private var floatingAdd = false
    @AppStorage("store.list.floatingRefresh") private var floatingRefresh = false
    @AppStorage("store.list.mode") private var gridMode = "single-column"
    @AppStorage("store.list.wideMode") private var wideGridMode = "single-column"
    @AppStorage("store.list.narrowNavigation") private var narrowNavigation = false
    @AppStorage(StoreColorMode.key) private var colorMode = StoreColorMode.dark
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var collapsedShareGroups: Set<StoreKind> = []

    var body: some View {
        normalPage
        .background(StoreBackdrop().environment(\.storeBackdropPaused, editor != nil || sharing != nil))
        .safeAreaInset(edge: .top, spacing: 2) { header }
        .safeAreaInset(edge: .bottom, spacing: 4) {
            if !keyboardVisible && !showSearch { tabs }
        }
        .accessibilityHidden(showSearch)
        .overlay {
            if showSearch {
                StoreSearchOverlay(model: model, maskList: maskList) {
                    showSearch = false
                } open: { result in
                    showSearch = false
                    if result.isShare {
                        sharing = StoreShareRoute(kind: result.record.kind, name: result.record.name, item: result.record)
                    } else {
                        exported = StoreExportRoute(item: result.record, kind: result.kind)
                    }
                }
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .preferredColorScheme(colorMode.scheme)
        .tint(StorePalette.accent)
        .onChange(of: model.backend) { _ in
            ordering = nil
            draggedOrderID = nil
            dragging = nil
            chosenShares = nil
            flowRevisions = [:]
        }
        .onChange(of: kind) { _ in filter = .all }
        .onChange(of: page) { _ in filter = .all; chosenShares = nil }
        .onChange(of: hideFiles) { if $0 && page == .files { page = .subscriptions } }
        .onChange(of: hideShares) { if $0 && page == .shares { page = .subscriptions } }
        .task(id: model.backend) {
            await model.loadShareEnvironment()
        }
        .task(id: model.backend + "|" + page.rawValue) {
            if !model.loaded.contains(page) { await model.load(page) }
        }
        .sheet(item: $sharing) { StoreShareEditor(model: model, route: $0, onSaved: { sharing = nil }) }
        .sheet(item: $editor) { StoreRecordEditor(model: model, route: $0, onSaved: { editor = nil }) }
        .sheet(item: $exported) { route in StoreExportView(model: model, route: route) }
        .sheet(item: $nodeRoute) { route in StoreSubscriptionNodes(route: route) }
        .sheet(item: $utility, onDismiss: { Task { await model.load(page) } }) { selected in
            NativeStoreTools(utility: selected, model: model)
        }
        .sheet(isPresented: $showAdvanced, onDismiss: { Task { await model.load(page) } }) {
            StoreAdvancedSettings(model: model)
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.json, .plainText]) { result in
            let files = importFiles
            let base = model.backend
            perform {
                let data = try StoreDocument.read(result.get())
                try await model.importRecord(data, intoFiles: files, base: base)
                model.notice = "配置已导入。"
            }
        }
        .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .json, defaultFilename: exportName) {
            if case .failure(let error) = $0 { model.notice = error.localizedDescription }
        }
        .storeGlassDialog("处理已选分享？", isPresented: $confirmBatchDelete, titleVisibility: .visible) {
            Button("移至归档") { removeSelected(archive: true) }
            Button("永久删除", role: .destructive) { removeSelected(archive: false) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已选择 \(chosenShares?.count ?? 0) 项。删除会停止对应的中转连接。")
        }
        .storeGlassDialog(removalTitle, isPresented: $showRemoval, titleVisibility: .visible) {
            if let removal {
                Button("移至归档") { remove(removal, archive: true) }
                Button("永久删除", role: .destructive) { remove(removal, archive: false) }
            }
            Button("取消", role: .cancel) { self.removal = nil }
        } message: {
            if page == .shares { Text("删除将停止这条分享的中转连接。") }
        }
        // 居中提示改成 iOS 26 风格玻璃提示框（第 27 条），玻璃参数同底部导航栏
        .storeGlassAlert(message: Binding(get: { model.notice }, set: { model.notice = $0 }))
        .onReceive(NotificationCenter.default.publisher(for: .subStoreConfigImported)) { _ in
            model.activateSavedBackend()
        }
    }

    private var normalPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if page == .settings {
                    StoreConnectionSettings(model: model, openAdvanced: { showAdvanced = true }, openUtility: { utility = $0 }, redact: redact)
                } else {
                    listBody
                }
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
        }
        .id(page)
        .refreshable { await refreshPage() }
        .overlay(alignment: .bottomTrailing) {
            if page != .settings, !model.backend.isEmpty, chosenShares == nil, !keyboardVisible, ordering == nil {
                VStack(spacing: 8) {
                    if floatingAdd {
                        tool("plus", "悬浮添加", action: create).modifier(StoreGlass(shape: Circle()))
                    }
                    if floatingRefresh {
                        tool("arrow.clockwise", "悬浮刷新") { Task { await refreshPage() } }
                            .modifier(StoreGlass(shape: Circle()))
                    }
                }.padding(16)
            }
        }
    }

    private var removalTitle: String {
        let name = masksCurrentList ? StorePrivacy.mask : (removal?.title ?? "")
        return "删除「\(name)」？"
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(page.rawValue).font(.largeTitle.weight(.bold)).lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                if let host = URLComponents(string: model.backend)?.host {
                    Label(redact ? StorePrivacy.mask : host, systemImage: "server.rack")
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if page == .settings {
                eye(redact, scope: "连接信息") {
                    redact.toggle()
                    StorePrivacy.setHidden(redact, for: StorePrivacy.settingsKey)
                }
                .modifier(StoreGlass(shape: Capsule()))
            } else if !model.backend.isEmpty {
                HStack(spacing: 0) {
                    if page == .subscriptions || page == .shares {
                        eye(maskList, scope: "列表信息") {
                            maskList.toggle()
                            StorePrivacy.setHidden(maskList, for: StorePrivacy.listKey)
                        }.disabled(ordering != nil)
                    }
                    if model.busy.contains(page) {
                        ProgressView().frame(width: 44, height: 44).accessibilityLabel("正在刷新")
                    } else {
                        tool("arrow.clockwise", "刷新") { Task { await refreshPage() } }.disabled(ordering != nil)
                    }
                    tool("magnifyingglass", "搜索") {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { showSearch = true }
                    }.disabled(ordering != nil)
                    if chosenShares == nil { orderButton }
                    StoreGlassMenu {
                        if page == .files {
                            fileCreationActions
                        } else if page == .subscriptions {
                            Button("新建订阅") { editor = StoreRecordRoute(kind: .sub) }
                            Button("新建组合") { editor = StoreRecordRoute(kind: .collection) }
                            Button("导入原版配置") { importFiles = false; importer = true }
                        } else {
                            Button("创建分享", action: create)
                            Button(chosenShares == nil ? "选择分享" : "退出选择") {
                                chosenShares = chosenShares == nil ? [] : nil
                            }
                        }
                    } label: {
                        Image(systemName: "plus").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("新建与管理")
                    .disabled(ordering != nil)

                }
                .modifier(StoreGlass(shape: Capsule()))
            }
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 18)
        .padding(.top, 5)
        .padding(.bottom, 5)
        .frame(maxWidth: .infinity)
    }

    private var activeKind: StoreKind { page == .files ? .file : kind }

    private var allRecords: [StoreRecord] {
        page == .shares ? model.shares : model.records[activeKind] ?? []
    }

    private var visibleRecords: [StoreRecord] {
        // 订阅页、分享页始终显示全部（第 12、17 条）；只有文件页按筛选过滤
        (ordering?.records ?? allRecords).filter { item in
            page != .files || masksCurrentList || filter.matches(item)
        }
    }

    private var orderButton: some View {
        Button(action: toggleOrder) {
            Group {
                if savingOrder { ProgressView() }
                else {
                    Image(systemName: "pencil").font(.body.weight(.semibold))
                        .foregroundStyle(ordering == nil ? Color.primary : StorePalette.accent)
                }
            }
            .frame(width: 44, height: 44)
            .background(ordering != nil ? StorePalette.accentFill : Color.clear, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ordering == nil ? "编辑排序" : "完成排序")
        .accessibilityAddTraits(ordering == nil ? [] : .isSelected)
        .disabled(savingOrder || actionInProgress || (ordering == nil && (allRecords.count < 2 || model.busy.contains(page))))
    }

    private func toggleOrder() {
        guard !savingOrder else { return }
        draggedOrderID = nil
        dragging = nil
        guard let ordering else {
            self.ordering = StoreOrderDraft(base: model.backend, records: allRecords)
            return
        }
        if ordering.records.map(\.id) == ordering.original {
            self.ordering = nil
            return
        }
        let selectedPage = page
        let selectedKind = activeKind
        savingOrder = true
        Task {
            defer { savingOrder = false }
            do {
                try await model.saveOrder(ordering.records, page: selectedPage, kind: selectedKind, base: ordering.base)
                self.ordering = nil
            } catch { model.notice = "排序保存失败，请再次点编辑重试。\n" + error.localizedDescription }
        }
    }

    private var masksCurrentList: Bool {
        maskList && (page == .subscriptions || page == .shares)
    }

    private func eye(_ hidden: Bool, scope: String, action: @escaping () -> Void) -> some View {
        tool(hidden ? "eye.slash" : "eye", hidden ? "显示\(scope)" : "隐藏\(scope)", action: action)
            .accessibilityValue(hidden ? "已隐藏" : "可见")
    }

    private func tool(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(StorePage.allCases.filter { $0 != .files || !hideFiles }.filter { $0 != .shares || !hideShares }) { tab in
                Button {
                    guard page != tab, ordering == nil else { return }
                    showSearch = false
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { page = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol).font(.body.weight(.semibold)).accessibilityHidden(true)
                        Text(tab.rawValue).font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    .foregroundStyle(page == tab ? StorePalette.accent : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .padding(.vertical, 2)
                    .background(page == tab ? StorePalette.accentFill : .clear, in: Capsule())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == tab ? [.isSelected] : [])
            }
        }
        .padding(5)
        .modifier(StoreGlass(shape: Capsule()))
        .frame(maxWidth: 540)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var listBody: some View {
        if model.backend.isEmpty {
            empty("连接 Sub-Store", "请先保存后端地址。", "server.rack") {
                Button("打开连接设置") { page = .settings }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
            }
        } else {
            if page == .subscriptions {
                StoreCapsulePicker([StoreKind.sub, .collection], selection: $kind) { $0.title }
                    .disabled(ordering != nil)
            }
            // 第 12、17 条：订阅页、分享页不再有筛选菜单，直接显示全部；只有文件页保留标签筛选
            if page == .files, !allRecords.isEmpty, !masksCurrentList {
                HStack {
                    StoreFilterPicker(records: allRecords, sources: false, filter: $filter)
                    Spacer(minLength: 0)
                }.disabled(ordering != nil)
            }
            if page == .shares, chosenShares != nil { shareSelectionBar }
            if let issue = model.issues[page] {
                Label(masksCurrentList ? "加载失败" : issue, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            let visible = visibleRecords
            if visible.isEmpty {
                if model.busy.contains(page), !model.loaded.contains(page) {
                    StoreLoadingView("正在加载").padding(.vertical, 40)
                } else {
                    if page == .files {
                        // 第 14 条：文件页空状态只留图标和「暂无文件」，在框内居中
                        VStack(spacing: 10) {
                            Image(systemName: page.symbol).font(.title).foregroundStyle(StorePalette.accent).accessibilityHidden(true)
                            Text("暂无\(page.rawValue)").font(.headline)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 140, alignment: .center)
                        .padding(26)
                        .modifier(StorePanelSurface())
                    } else {
                        empty("暂无\(page.rawValue)", "从右上角新建。", page.symbol) {
                            Button("新建", action: create).buttonStyle(StoreGlassCapsuleButtonStyle())
                        }
                    }
                }
            } else {
                if page == .shares {
                    ForEach([StoreKind.sub, .collection, .file]) { group in
                        let entries = visible.filter { $0.kind == group }
                        if !entries.isEmpty {
                            StoreGlassSection {
                                DisclosureGroup(group.title + "分享 · \(entries.count)", isExpanded: Binding(
                                    get: { !collapsedShareGroups.contains(group) },
                                    set: { if $0 { collapsedShareGroups.remove(group) } else { collapsedShareGroups.insert(group) } }
                                )) {
                                    if chosenShares != nil {
                                        Button("选择本组") { chosenShares?.formUnion(entries.map(\.id)) }
                                    }
                                    recordRows(entries)
                                }
                            }
                        }
                    }
                } else if page == .subscriptions && kind == .sub {
                    // 订阅页分成两块：上面本地、下面远程，各自左上角有小标题
                    let local = visible.filter { StoreListFilter.source("local").matches($0) }
                    let remote = visible.filter { !StoreListFilter.source("local").matches($0) }
                    sourceGroup("本地", local)
                    sourceGroup("远程", remote)
                } else {
                    recordRows(visible).modifier(StorePanelSurface())
                }

            }
        }
    }

    /// 订阅页的一块（本地 / 远程）：小标题在卡片里左上角；没有条目时不显示这一块。
    @ViewBuilder private func sourceGroup(_ title: String, _ entries: [StoreRecord]) -> some View {
        if !entries.isEmpty {
            let mode = sizeClass == .regular && narrowNavigation ? wideGridMode : gridMode
            let header = Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if mode == "dual-column" {
                // 双列时每个条目本身是一张卡片，小标题放在这一组的左上角
                VStack(alignment: .leading, spacing: 8) {
                    header.padding(.leading, 6)
                    recordRows(entries)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.horizontal, 18)
                        .padding(.top, 14)
                        .padding(.bottom, 2)
                    recordRows(entries)
                }
                .modifier(StorePanelSurface())
            }
        }
    }

    @ViewBuilder private func recordRows(_ entries: [StoreRecord]) -> some View {
        let mode = sizeClass == .regular && narrowNavigation ? wideGridMode : gridMode
        if mode == "dual-column" {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                ForEach(entries) { reorderableRow($0, in: entries).modifier(StorePanelSurface()) }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(entries) { item in
                    reorderableRow(item, in: entries)
                    if item.id != entries.last?.id { Divider().padding(.leading, 62) }
                }
            }
        }
    }

    @ViewBuilder private func reorderableRow(_ item: StoreRecord, in entries: [StoreRecord]) -> some View {
        if ordering != nil && !savingOrder {
            let active = dragging == item.id
            row(item)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { rowSizes[item.id] = proxy.size }
                        .onChange(of: proxy.size) { rowSizes[item.id] = $0 }
                })
                // 被拖的条目浮起来：略放大、带阴影、盖在其他条目上面，并跟着手指移动
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.regularMaterial)
                            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
                    }
                }
                .scaleEffect(active ? 1.03 : 1)
                .offset(active ? CGSize(width: dragTranslation.width - dragConsumed.width,
                                        height: dragTranslation.height - dragConsumed.height) : .zero)
                .zIndex(active ? 1 : 0)
            .accessibilityAction(named: Text("向前移动")) { moveRow(item.id, by: -1, in: entries) }
            .accessibilityAction(named: Text("向后移动")) { moveRow(item.id, by: 1, in: entries) }
        } else {
            row(item)
        }
    }

    private func moveRow(_ id: String, onto target: String, in entries: [StoreRecord]) -> Bool {
        guard !savingOrder, var draft = ordering else { return false }
        guard draft.move(id, onto: target, within: entries.map(\.id)) else { return false }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { ordering = draft }
        draggedOrderID = nil
        return true
    }

    private func moveRow(_ id: String, by offset: Int, in entries: [StoreRecord]) {
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries.indices.contains(index + offset) else { return }
        _ = moveRow(id, onto: entries[index + offset].id, in: entries)
    }

    /// 拖动时能移动的范围：分享按类型分组显示时只在本组内移动，其他情况是当前可见列表。
    private func orderEntries(for id: String) -> [StoreRecord] {
        let visible = visibleRecords
        guard page == .shares, shareKind == nil, let item = visible.first(where: { $0.id == id }) else { return visible }
        return visible.filter { $0.kind == item.kind }
    }

    private var orderColumns: Int {
        let mode = sizeClass == .regular && narrowNavigation ? wideGridMode : gridMode
        return mode == "dual-column" ? 2 : 1
    }

    /// 手指每越过半行就和相邻条目交换一次位置，并短震一下；条目本身一直跟着手指。
    private func dragChanged(_ id: String, _ translation: CGSize) {
        guard !savingOrder, ordering != nil else { return }
        if dragging != id {
            dragging = id
            dragConsumed = .zero
            StoreHaptics.selection.prepare()
        }
        dragTranslation = translation
        let size = rowSizes[id] ?? CGSize(width: 320, height: 60)
        let columns = orderColumns
        let stepY = max(size.height + (columns == 2 ? 8 : 0.5), 30)
        let stepX = max(size.width + 8, 60)
        let dy = translation.height - dragConsumed.height
        if dy > stepY / 2, shift(id, by: columns) { dragConsumed.height += stepY }
        else if dy < -stepY / 2, shift(id, by: -columns) { dragConsumed.height -= stepY }
        if columns == 2 {
            let dx = translation.width - dragConsumed.width
            if dx > stepX / 2, shift(id, by: 1) { dragConsumed.width += stepX }
            else if dx < -stepX / 2, shift(id, by: -1) { dragConsumed.width -= stepX }
        }
    }

    private func shift(_ id: String, by offset: Int) -> Bool {
        let entries = orderEntries(for: id)
        guard var draft = ordering,
              let index = entries.firstIndex(where: { $0.id == id }),
              entries.indices.contains(index + offset),
              draft.move(id, onto: entries[index + offset].id, within: entries.map(\.id)) else { return false }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { ordering = draft }
        StoreHaptics.selection.selectionChanged()
        StoreHaptics.selection.prepare()
        return true
    }

    private func dragEnded() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
            dragging = nil
            dragTranslation = .zero
            dragConsumed = .zero
        }
    }

    private var shareSelectionBar: some View {
        StoreGlassSection {
            Text("已选 \(chosenShares?.count ?? 0) 项").font(.subheadline)
            HStack {
                Button("全选") { chosenShares = Set(visibleRecords.map(\.id)) }
                Button("选过期") {
                    chosenShares = Set(visibleRecords.filter { item in
                        (item.expiredAt.map { $0 <= .now } ?? false)
                            || StoreSharePresentation(item: item, expired: false).label == "次数已用完"
                    }.map(\.id))
                }
                Button("删除", role: .destructive) { confirmBatchDelete = true }
                    .disabled(chosenShares?.isEmpty ?? true)
                Button("取消") { chosenShares = nil }
            }.buttonStyle(StoreGlassCapsuleButtonStyle())
        }
    }

    private func removeSelected(archive: Bool) {
        let ids = chosenShares ?? []
        let entries = model.shares.filter { ids.contains($0.id) }
        let base = model.backend
        perform {
            let failed = try await model.removeShares(entries, archive: archive, base: base)
            chosenShares = failed.isEmpty ? nil : Set(failed)
            if !failed.isEmpty { model.notice = "\(failed.count) 项处理失败，可重试。" }
        }
    }

    private func empty<Actions: View>(_ title: String, _ detail: String, _ symbol: String,
                                      @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title).foregroundStyle(StorePalette.accent).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            actions()
        }
        .multilineTextAlignment(.center)
        .padding(26)
        .frame(maxWidth: .infinity)
        .modifier(StoreGlass(shape: RoundedRectangle(cornerRadius: 24, style: .continuous)))
    }

    private func row(_ item: StoreRecord) -> some View {
        let itemKind = page == .shares ? item.kind : activeKind
        let hasNodeButton = page == .subscriptions && showIcons && chosenShares == nil
        return VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 3) {
            if hasNodeButton {
                Button {
                    nodeRoute = .init(item: item, kind: itemKind, backend: model.backend, masked: masksCurrentList)
                } label: {
                    StoreRecordIcon(item: item, kind: itemKind, fallbackOnly: defaultIcons || masksCurrentList)
                        .frame(width: 40, height: 40)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 5)
                .disabled(ordering != nil)
                .accessibilityLabel("查看节点")
            }
            Button {
                if page == .shares, var selected = chosenShares {
                    if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    chosenShares = selected
                } else if page == .shares {
                    sharing = StoreShareRoute(kind: item.kind, name: item.name, item: item)
                } else {
                    exported = StoreExportRoute(item: item, kind: itemKind)
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    if let selection = chosenShares {
                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(StorePalette.accent).frame(width: 36, height: 36)
                    } else if showIcons && !hasNodeButton {
                        StoreRecordIcon(item: item, kind: itemKind, fallbackOnly: defaultIcons || masksCurrentList)
                            .frame(width: 40, height: 40)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(masksCurrentList ? StorePrivacy.mask : item.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                            .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                        if masksCurrentList {
                            Text(StorePrivacy.mask).font(.subheadline).foregroundStyle(.secondary)
                        } else if page == .shares {
                            StoreShareStatus(item: item)
                            if !simple, let created = StoreDataCompatibility.number(item.data["createdAt"]) {
                                Text("创建于 " + StoreDateText.created(Date(timeIntervalSince1970: created / 1000)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            let detail = description(for: item, kind: itemKind)
                            if !detail.isEmpty {
                                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                                    .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                            }
                        }
                        if !masksCurrentList {
                            let tags = StoreRecordDraft.labels(item.data["tag"])
                            if !tags.isEmpty { Text(tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                            if page == .shares, (!simple || showRemarks), let remark = item.data["remark"] as? String, !remark.isEmpty {
                                Text(remark).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(ordering != nil)
            if ordering != nil {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(StorePalette.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { dragChanged(item.id, $0.translation) }
                            .onEnded { _ in dragEnded() }
                    )
                    .allowsHitTesting(!savingOrder)
                    .accessibilityLabel("拖动排序")
            } else if chosenShares == nil { StoreGlassMenu {
                if page == .shares {
                    Button { exported = StoreExportRoute(item: item, kind: item.kind, shared: true) } label: {
                        Label("预览分享与输出", systemImage: "eye")
                    }
                    Button { editSource(item) } label: { Label("编辑分享来源", systemImage: "link") }
                    Button { copyShare(item) } label: { Label("复制分享链接", systemImage: "doc.on.doc") }
                    Divider().padding(.vertical, 6).padding(.horizontal, 20)
                    if let paused = item.isPaused {
                        Button { perform { try await model.togglePause(item) } } label: {
                            Label(paused ? "恢复分享" : "暂停分享", systemImage: paused ? "play.fill" : "pause.fill")
                        }
                        .disabled(item.expiredAt.map { $0 <= .now } ?? false)
                    }
                    Button { sharing = StoreShareRoute(kind: item.kind, name: item.name, item: item) } label: {
                        Label("编辑或续期", systemImage: "calendar.badge.clock")
                    }
                } else {
                    Button { exported = StoreExportRoute(item: item, kind: itemKind) } label: {
                        Label("预览与导出", systemImage: "arrow.up.doc")
                    }
                    Button { editor = StoreRecordRoute(kind: itemKind, item: item) } label: {
                        Label("编辑\(itemKind.title)", systemImage: "pencil")
                    }
                    Button { sharing = StoreShareRoute(kind: itemKind, name: item.name) } label: {
                        Label("创建分享", systemImage: "square.and.arrow.up")
                    }
                    if itemKind == .sub {
                        Button { forceRefresh(item) } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    }
                    Button { duplicate(item, kind: itemKind) } label: { Label("复制配置", systemImage: "plus.square.on.square") }
                    Button { rawExport(item, kind: itemKind) } label: { Label("导出原始配置", systemImage: "square.and.arrow.up") }
                }
                Divider().padding(.vertical, 6).padding(.horizontal, 20)
                Button(role: .destructive) {
                    removal = item
                    showRemoval = true
                } label: { Label("删除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(StorePalette.accent)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(masksCurrentList ? "更多操作" : "\(item.title)的更多操作")
            .disabled(actionInProgress)
            }
        }
            if page == .subscriptions, kind == .sub, !masksCurrentList {
                StoreFlowBadge(record: item, base: model.backend, revision: flowRevisions[item.id, default: 0])
                    .padding(.leading, showIcons ? 52 : 0)
                    // 流量条右端和标题文字对齐到「…」按钮左边，不再拉到卡片边缘
                    .padding(.trailing, 50)
                    .padding(.bottom, 4)
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 8)

    }

    private func description(for item: StoreRecord, kind: StoreKind) -> String {
        if (!simple || showRemarks), let remark = item.data["remark"] as? String, !remark.isEmpty { return remark }
        if kind == .collection { return "\( (item.data["subscriptions"] as? [String] ?? []).count ) 个成员" }
        return item.data["source"] as? String == "local" ? "本地内容" : ""
    }

    private func editSource(_ item: StoreRecord) {
        let base = model.backend
        perform {
            let route = StoreRecordRoute(kind: item.kind, item: item)
            let record = try await model.recordDetail(route, base: base)
            guard base == model.backend else { return }
            editor = StoreRecordRoute(kind: item.kind, item: StoreRecord(data: record))
        }
    }

    private func duplicate(_ item: StoreRecord, kind: StoreKind) {
        let base = model.backend
        perform {
            try await model.duplicateRecord(item, kind: kind, base: base)
            model.notice = "已复制配置。"
        }
    }

    private func rawExport(_ item: StoreRecord, kind: StoreKind) {
        let base = model.backend
        perform {
            exportDocument = StoreDocument(try await model.rawRecord(item, kind: kind, base: base))
            exportName = "sub-store_\(kind.rawValue)_\(StoreDocument.fileName(item.name)).json"
            showExporter = true
        }
    }

    private func forceRefresh(_ item: StoreRecord) {
        let base = model.backend
        perform {
            _ = try await NativeAPI.request(base: base, StoreKind.sub.downloadPath(item.name),
                                             query: [.init(name: "noCache", value: "true")])
            guard base == model.backend else { return }
            flowRevisions[item.id, default: 0] += 1
        }
    }

    private func refreshPage() async {
        guard ordering == nil else { return }
        await model.load(page)
        if page == .subscriptions {
            for item in model.records[.sub] ?? [] { flowRevisions[item.id, default: 0] += 1 }
        }
    }

    private func create() {
        if page == .shares { sharing = StoreShareRoute() }
        else { editor = StoreRecordRoute(kind: page == .files ? .file : kind) }
    }

    @ViewBuilder private var fileCreationActions: some View {
        Button("普通文件") { create() }
        Button("Mihomo 配置") { editor = StoreRecordRoute(kind: .file, mihomo: true) }
        Button("导入原版配置") { importFiles = true; importer = true }
    }

    private func copyShare(_ item: StoreRecord) {
        guard let url = model.shareURL(kind: item.kind, name: item.name, token: item.token) else { return }
        StoreClipboard.copy(url.absoluteString)
    }

    private func remove(_ item: StoreRecord, archive: Bool) {
        removal = nil
        let selectedPage = page
        let selectedKind = kind
        perform {
            if selectedPage == .shares { try await model.removeShare(item, archive: archive) }
            else { try await model.remove(item, kind: selectedPage == .files ? .file : selectedKind, archive: archive) }
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        guard !actionInProgress else { return }
        actionInProgress = true
        Task {
            defer { actionInProgress = false }
            do { try await action() }
            catch { model.notice = error.localizedDescription }
        }
    }
}

private struct StoreOrderDraft {
    let base: String
    let original: [String]
    var records: [StoreRecord]

    init(base: String, records: [StoreRecord]) {
        self.base = base
        self.records = records
        original = records.map(\.id)
    }

    mutating func move(_ id: String, onto target: String, within visibleIDs: [String]) -> Bool {
        guard id != target, visibleIDs.contains(id), visibleIDs.contains(target) else { return false }
        let visible = Set(visibleIDs)
        let slots = records.indices.filter { visible.contains(records[$0].id) }
        var reordered = slots.map { records[$0] }
        guard let source = reordered.firstIndex(where: { $0.id == id }),
              let destination = reordered.firstIndex(where: { $0.id == target }) else { return false }
        let record = reordered.remove(at: source)
        reordered.insert(record, at: destination)
        for (slot, item) in zip(slots, reordered) { records[slot] = item }
        return true
    }
}


/// 创建时间：2026 / 12 / 23 / 22:43（第 15 条）。
/// 全 App 统一的日期格式：2026 / 12 / 23 / 22:43（分享创建时间、流量到期都用它）。
enum StoreDateText {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy / MM / dd / HH:mm"
        return formatter
    }()
    static func created(_ date: Date) -> String { formatter.string(from: date) }
    static func string(_ date: Date) -> String { formatter.string(from: date) }
    private static let secondsFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy / MM / dd / HH:mm:ss"
        return formatter
    }()
    /// 日志用：带秒。
    static func withSeconds(_ date: Date) -> String { secondsFormatter.string(from: date) }
}

/// 排序拖动换位时的短震。
private enum StoreHaptics {
    static let selection = UISelectionFeedbackGenerator()
}

private struct StoreShareStatus: View {
    let item: StoreRecord
    @Environment(\.scenePhase) private var scene
    @State private var reachedDeadline: Date?

    var body: some View {
        let expired = item.expiredAt.map { $0 <= .now || $0 == reachedDeadline } ?? false
        let status = StoreSharePresentation(item: item, expired: expired)
        let count = StoreDataCompatibility.number(item.data["count"])
        let used = StoreDataCompatibility.number(item.data["usedCount"]) ?? 0
        let countText = count.map { "剩余 \(max(0, $0 - used).formatted(.number.precision(.fractionLength(0)))) 次" }
        // 第 15 条：状态右边不再显示到期日期；按次数的显示剩余次数，长期有效的照旧
        let detail: String? = item.expiredAt != nil ? nil : (countText ?? "长期有效")

        (Text(status.label).foregroundColor(status.color) + Text(detail.map { " · \($0)" } ?? "").foregroundColor(.secondary))
            .font(.subheadline)
            .task(id: Deadline(date: item.expiredAt, active: scene == .active)) {
                guard scene == .active, let end = item.expiredAt else { return }
                // Wake only at the deadline. Cap each sleep to avoid numeric overflow.
                while end > .now {
                    let remaining = min(end.timeIntervalSinceNow, 86_400)
                    guard remaining > 0 else { break }
                    do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000) + 1_000_000) }
                    catch { return }
                }
                reachedDeadline = end
            }
    }

    private struct Deadline: Equatable {
        let date: Date?
        let active: Bool
    }
}


struct StoreSharePresentation {
    let item: StoreRecord
    let expired: Bool

    private var exhausted: Bool {
        guard let count = StoreDataCompatibility.number(item.data["count"]),
              let used = StoreDataCompatibility.number(item.data["usedCount"]) else { return false }
        return count > 0 && used >= count
    }

    var label: String {
        if expired { return "已过期" }
        if exhausted { return "次数已用完" }
        return item.isPaused == true ? "已暂停" : "运行中"
    }

    var color: Color {
        if expired || exhausted { return .secondary }
        return item.isPaused == true ? Color(uiColor: .systemRed) : Color(uiColor: .systemGreen)
    }
}
