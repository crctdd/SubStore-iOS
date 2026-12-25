import SwiftUI
import CoreImage.CIFilterBuiltins

struct StoreConnectionSettings: View {
    @ObservedObject var model: NativeSubStore
    let openAdvanced: () -> Void
    let openUtility: (StoreUtility) -> Void
    let redact: Bool
    @State private var address = AppSettings.backendURL
    @State private var publicAddress = AppSettings.publicSubscriptionURL
    @State private var tailIP = AppSettings.tailscaleIP
    @State private var port = AppSettings.backendPort
    /// 只用 Tailscale IP 连接后端（用户 2026-12-24：开关去掉，逻辑固定开启）。
    private let useTail = true
    @State private var allowHTTP = AppSettings.allowHTTPBackend
    @State private var allowTail = AppSettings.allowTailnetHTTP
    @State private var allowLAN = AppSettings.allowLANHTTP
    @State private var allowPublic = AppSettings.allowPublicHTTP
    @State private var custom = AppSettings.customHTTPHosts
    @State private var testResult: String?
    @State private var redactedResult: String?
    @State private var exported: String?
    @State private var testing = false
    @State private var saved = AppSettings.backendURLs

    @AppStorage("store.list.hideSync") private var hideSync = false
    @State private var showSavedBackends = false
    @State private var showPolicy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            connectionDetails
            StoreAppearanceSettings()
            aboutFooter
        }
        .onChange(of: model.backend) { value in
            address = value
            tailIP = AppSettings.tailscaleIP
            port = AppSettings.backendPort
            publicAddress = AppSettings.publicShareURL(for: value)
            saved = AppSettings.backendURLs
            redactedResult = nil
        }
        .onChange(of: redact) { value in
            if value { exported = nil }
        }
        .sheet(isPresented: Binding(get: { !redact && exported != nil }, set: { if !$0 { exported = nil } })) {
            if !redact, let exported { StoreConnectionQR(link: exported) }
        }
    }

    private var connectionDetails: some View {
        Group {
            StoreGlassSection("后端连接") {
                if useTail {
                    StoreOutlineField(title: "Tailscale IP", hint: "100.x.x.x", text: $tailIP, keyboard: .URL, masked: redact)
                    StoreOutlineField(title: "后端端口", hint: "3001", text: $port, keyboard: .numberPad, masked: redact)
                } else {
                    StoreOutlineField(title: "后端 URL", hint: "http://地址:端口", text: $address, keyboard: .URL, masked: redact)
                }
                // 胶囊玻璃按钮，居中；尺寸同原来的系统按钮，玻璃参数同底部导航栏（第 31 条）
                HStack(spacing: 12) {
                    Button("保存设置", action: save).buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true)).disabled(redact)
                    Button("测试连接") { test(redact ? AppSettings.backendURL : settingsAddress) }.buttonStyle(StoreGlassCapsuleButtonStyle()).disabled(testing)
                }
                .frame(maxWidth: .infinity)
                if testing {
                    StoreLoadingView("正在测试连接")
                } else if let result = redact ? redactedResult : testResult {
                    Text(result).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }

            StoreGlassSection("公网分享") {
                StoreOutlineField(title: "公网订阅地址", hint: "https://地址:端口", text: $publicAddress, keyboard: .URL, masked: redact)
                Text("用于复制链接，留空时使用后端地址。").font(.footnote).foregroundStyle(.secondary)
                // 胶囊玻璃按钮，居中（第 32 条）
                Button("保存地址") {
                    let url = AppSettings.normalizeBackendURL(publicAddress)
                    guard url.isEmpty || AppSettings.isValidBackendURL(url) else {
                        model.notice = "公网订阅地址无效。"
                        return
                    }
                    AppSettings.setPublicShareURL(url, for: model.backend)
                    publicAddress = url
                    model.notice = "已保存公网订阅地址。"
                }
                .buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                .disabled(redact)
                .frame(maxWidth: .infinity)
            }

            StoreGlassSection("连接管理") {
                settingsExpandable("已保存的后端", "server.rack", isExpanded: $showSavedBackends)
                if showSavedBackends {
                    // 展开内容与上面行的文字对齐（图标列 28 + 间距 12）
                    if saved.isEmpty { Text("没有已保存的后端").font(.footnote).foregroundStyle(.secondary).padding(.leading, 40) }
                    ForEach(saved, id: \.self) { value in
                        HStack {
                            Button {
                                address = value
                                publicAddress = AppSettings.publicShareURL(for: value)
                                // 选已保存的后端：把它的地址和端口填进 Tailscale IP / 端口
                                if let url = URL(string: value), let host = url.host {
                                    tailIP = host
                                    if let number = url.port { port = String(number) }
                                }
                                save()
                            } label: {
                                HStack {
                                    Text(redact ? StorePrivacy.mask : (AppSettings.backendLabel(for: value).isEmpty ? value : AppSettings.backendLabel(for: value))).font(.subheadline).multilineTextAlignment(.leading)
                                    Spacer()
                                    if value == model.backend { Image(systemName: "checkmark.circle.fill") }
                                }.frame(minHeight: 40)
                            }
                            .buttonStyle(.plain)
                            .disabled(redact)
                            Button(role: .destructive) {
                                AppSettings.backendURLs.removeAll { $0 == value }
                                saved = AppSettings.backendURLs
                            } label: {
                                Image(systemName: "trash").frame(width: 44, height: 44)
                            }.accessibilityLabel("移除已保存的后端").disabled(redact)
                        }
                        .padding(.leading, 40)
                    }
                }
                Divider()
                settingsExpandable("高级网络策略", "lock.shield", isExpanded: $showPolicy)
                if showPolicy {
                    VStack(alignment: .leading, spacing: 12) {
                        policySwitch("允许 HTTP 后端", isOn: $allowHTTP)
                        policySwitch("允许 Tailnet 地址", isOn: $allowTail).disabled(!allowHTTP)
                        policySwitch("允许局域网地址", isOn: $allowLAN).disabled(!allowHTTP)
                        policySwitch("允许公网 HTTP", isOn: $allowPublic).disabled(!allowHTTP)
                        StoreOutlineField(title: "自定义允许地址", hint: "用逗号分隔", text: $custom, keyboard: .URL, masked: redact)
                            .disabled(!allowHTTP)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 40)
                    .padding(.bottom, 8)
                    .padding(.trailing, 10)
                }
            }

            StoreGlassSection("服务管理") {
                settingsLink("分享连接配置", "qrcode") {
                    if let link = SharedSubStoreConfig.exportURL() { exported = link.absoluteString }
                    else { model.notice = "请先保存连接地址。" }
                }.disabled(redact)
                Divider()
                if !hideSync {
                    settingsLink("同步配置", "arrow.triangle.2.circlepath") { openUtility(.sync) }
                    Divider()
                }
                settingsLink("归档", "archivebox") { openUtility(.archive) }
                Divider()
                settingsLink("日志", "list.bullet.rectangle") { openUtility(.logs) }
                Divider()
                settingsLink("高级设置与备份", "slider.horizontal.3", action: openAdvanced).disabled(redact)
            }
        }
    }

    private func policySwitch(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
            Toggle(title, isOn: isOn).labelsHidden().fixedSize()
        }
        .frame(minHeight: 44)
    }

    /// 设置页统一的行：图标固定 28pt 宽一列、文字从同一位置开始、行高 48、右侧同样的箭头。
    private func settingsRowLabel(_ title: String, _ symbol: String, expanded: Bool? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(StorePalette.accent)
                .frame(width: 28, alignment: .center)
            Text(title).foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(expanded == true ? 90 : 0))
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func settingsLink(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { settingsRowLabel(title, symbol) }
            .buttonStyle(.plain)
    }

    /// 可展开的行：样式和 settingsLink 完全一样，展开时箭头转向下。
    private func settingsExpandable(_ title: String, _ symbol: String, isExpanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
        } label: {
            settingsRowLabel(title, symbol, expanded: isExpanded.wrappedValue)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isExpanded.wrappedValue ? .isSelected : [])
        .accessibilityHint(isExpanded.wrappedValue ? "收起" : "展开")
    }

    /// 设置页最底部：Sub-Store / Build 版本号 / crctdd，各自居中。
    private var aboutFooter: some View {
        VStack(spacing: 4) {
            Text("Sub-Store")
                .font(.title3.weight(.semibold))
                .foregroundStyle(StorePalette.aboutTitle)
            // 跟 App 版本号（project.yml 的 MARKETING_VERSION）挂钩
            Text("Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Link("crctdd", destination: URL(string: "https://github.com/crctdd")!)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color(red: 0x88 / 255, green: 0xBF / 255, blue: 0xFF / 255))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 12)
        .padding(.bottom, 24)
    }

    private var settingsAddress: String {
        useTail ? AppSettings.tailBackendURL(ip: tailIP, port: port) : AppSettings.normalizeBackendURL(address)
    }

    private func save() {
        let backend = settingsAddress
        let publicURL = AppSettings.normalizeBackendURL(publicAddress)
        guard (!useTail || !backend.isEmpty), backend.isEmpty || AppSettings.isValidBackendURL(backend) else {
            testResult = "请检查后端地址、Tailscale IP 或端口。"
            return
        }
        guard publicURL.isEmpty || AppSettings.isValidBackendURL(publicURL) else {
            testResult = "公网订阅地址无效。"
            return
        }
        AppSettings.tailscaleIP = tailIP.trimmingCharacters(in: .whitespacesAndNewlines)
        AppSettings.backendPort = port.trimmingCharacters(in: .whitespacesAndNewlines)
        AppSettings.allowHTTPBackend = allowHTTP
        AppSettings.allowTailnetHTTP = allowTail
        AppSettings.allowLANHTTP = allowLAN
        AppSettings.allowPublicHTTP = allowPublic
        AppSettings.customHTTPHosts = custom
        AppSettings.activateBackendURL(backend)
        AppSettings.setPublicShareURL(publicURL, for: backend)
        model.activateSavedBackend()
        saved = AppSettings.backendURLs
        testResult = "已保存连接设置。"
    }

    private func test(_ backend: String) {
        guard AppSettings.isValidBackendURL(backend) else {
            testResult = "请输入有效的后端地址。"
            redactedResult = "请先设置后端地址。"
            return
        }
        testing = true
        testResult = "正在测试…"
        redactedResult = "正在测试…"
        Task {
            defer { testing = false }
            do {
                let info = try await NativeAPI.json(base: backend, "/api/utils/env", timeout: StoreRequestPolicy.timeout(probe: true)) as? [String: Any]
                testResult = ["连接成功", info?["version"] as? String].compactMap { $0 }.joined(separator: " · ")
                redactedResult = "连接成功"
            } catch {
                testResult = error.localizedDescription
                redactedResult = "连接失败"
            }
        }
    }
}

struct StoreConnectionQR: View {
    @Environment(\.dismiss) private var dismiss
    let link: String
    var title = "分享连接配置"

    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                if let image = makeQR() {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 245).padding(12).background(.white)
                        .accessibilityLabel(title + "二维码")
                }
                Button("复制配置链接") { StoreClipboard.copy(link); dismiss() }
                    .buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
            }
            .padding()
            .navigationTitle(title)
            .navigationBarItems(leading: Button("关闭") { dismiss() })
        }.navigationViewStyle(.stack)
    }

    private func makeQR() -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

private enum ShareExpiry: String, CaseIterable {
    case duration = "按时长", date = "指定时间", count = "按次数", lifetime = "长期有效"
}

private enum ShareUnit: String, CaseIterable {
    case second = "秒", minute = "分钟", hour = "小时", day = "天"
    case month = "月", quarter = "季", year = "年"

    var encoding: (factor: Double, suffix: String) {
        switch self {
        case .second: return (1, "s")
        case .minute: return (1, "m")
        case .hour: return (1, "h")
        case .day: return (1, "d")
        case .month: return (30, "d")
        case .quarter: return (90, "d")
        case .year: return (365, "d")
        }
    }

    var metadataKey: String? {
        switch self {
        case .day: return "day"
        case .month: return "month"
        case .quarter: return "season"
        case .year: return "year"
        case .second, .minute, .hour: return nil
        }
    }
}

struct StoreShareEditor: View {
    @ObservedObject var model: NativeSubStore
    @Environment(\.dismiss) private var dismiss
    let route: StoreShareRoute
    private let base: String
    @AppStorage(StoreEditorGrouping.key) private var grouping = StoreEditorGrouping.editing
    @State private var panel = Panel.display
    @State private var persistedShare: StoreRecord?
    @State private var pickSource = false
    @State private var showLinkQR = false
    @State private var checkingSources = false
    private enum Panel: String, CaseIterable { case display = "显示", content = "内容" }
    @State private var kind: StoreKind
    @State private var name: String
    @State private var displayName: String
    @State private var remark: String
    @State private var tags: String
    @State private var token: String
    @State private var icon: String
    @State private var isIconColor: Bool
    @State private var iconFit: String
    @State private var agePublicKey: String
    @State private var mode: ShareExpiry
    @State private var unit: ShareUnit
    @State private var duration: String
    @State private var count: String
    @State private var usedCount: String
    @State private var deadline: Date
    @State private var failure: String?
    @State private var links: URL?
    @State private var savedSignature: [String]?
    @State private var saving = false
    @State private var showAge = false
    @State private var showPauseConfirmation = false

    /// 保存成功后由列表页关闭本页。
    private let onSaved: (() -> Void)?

    init(model: NativeSubStore, route: StoreShareRoute, onSaved: (() -> Void)? = nil) {
        self.model = model
        self.route = route
        self.onSaved = onSaved
        self.base = model.backend
        _persistedShare = State(initialValue: route.item)
        let link = route.item.flatMap { model.shareURL(kind: route.kind, name: route.name, token: $0.token) }
        _links = State(initialValue: link)
        let data = route.item?.data ?? [:]
        let durationState = Self.savedDuration(data)
        let initialMode: ShareExpiry
        switch data["mode"] as? String {
        case _ where StoreDataCompatibility.legacyShareUsesDate(data): initialMode = .date
        case "count": initialMode = .count
        default: initialMode = route.item == nil || StoreDataCompatibility.shareHasDuration(data) ? .duration : .lifetime
        }
        _mode = State(initialValue: initialMode)
        _unit = State(initialValue: durationState.unit)
        _duration = State(initialValue: durationState.value)
        _count = State(initialValue: StoreDataCompatibility.text(data["count"]) ?? "1")
        _usedCount = State(initialValue: StoreDataCompatibility.text(data["usedCount"]) ?? "0")
        _deadline = State(initialValue: route.item?.expiredAt
            ?? Date().addingTimeInterval(3600))
        _kind = State(initialValue: route.kind)
        _name = State(initialValue: route.name)
        let source = model.records[route.kind]?.first { $0.name == route.name }?.data ?? [:]
        _displayName = State(initialValue: (route.item == nil ? source : data)["displayName"] as? String
                             ?? (route.item == nil ? source : data)["display-name"] as? String ?? "")
        _remark = State(initialValue: (route.item == nil ? source : data)["remark"] as? String ?? "")
        _tags = State(initialValue: StoreRecordDraft.labels((route.item == nil ? source : data)["tag"]).joined(separator: ", "))
        _token = State(initialValue: route.item?.token ?? "")
        _icon = State(initialValue: data["icon"] as? String ?? "")
        _isIconColor = State(initialValue: data["isIconColor"] as? Bool ?? true)
        _iconFit = State(initialValue: data["iconFit"] as? String ?? "")
        _agePublicKey = State(initialValue: data["age-public-key"] as? String ?? "")
    }

    private var editing: Bool { persistedShare != nil }

    private var relay: Bool {
        persistedShare?.isPaused != nil || model.shares.contains { $0.isPaused != nil }
    }

    private var signature: [String] {
        [kind.rawValue, name, mode.rawValue, unit.rawValue, duration, count, usedCount,
         String(deadline.timeIntervalSince1970), token, agePublicKey, displayName, remark,
         tags, icon, isIconColor ? "color" : "", iconFit]
    }

    private var activeLink: URL? {
        savedSignature == nil || savedSignature == signature ? links : nil
    }

    private var currentShare: StoreRecord? {
        guard let item = persistedShare else { return nil }
        return model.shares.first { $0.id == item.id } ?? item
    }

    private var screenTitle: String { editing ? "编辑分享" : "创建分享" }

    var body: some View {
        NavigationView {
            StoreGlassForm(header: { header }) {
                if let failure { StoreGlassSection { Text(failure).foregroundStyle(.red) } }
                if saving { StoreGlassSection { StoreLoadingView("正在处理分享") } }
                if grouping.usesTabs(editing: editing) {
                    StoreCapsulePicker(Panel.allCases, selection: $panel) { $0.rawValue }
                    switch panel {
                    case .display: appearanceSection
                    case .content: contentSections
                    }
                } else {
                    contentSections
                    appearanceSection
                }
                StoreGroupingSection()
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarHidden(true)
            .font(.body)
            .sheet(isPresented: $showAge) {
                StoreAgeHelper(base: base) { agePublicKey = $0 }
            }
            .sheet(isPresented: $showLinkQR) {
                if let activeLink { StoreConnectionQR(link: activeLink.absoluteString, title: "分享二维码") }
            }
            .sheet(isPresented: $pickSource) {
                StoreShareSourcePicker(model: model, initial: kind) { selectedKind, item in
                    chooseSource(kind: selectedKind, item: item)
                }
            }
            .storeGlassDialog("暂停此分享？", isPresented: $showPauseConfirmation, titleVisibility: .visible) {
                Button("暂停分享", role: .destructive) {
                    if let item = currentShare { updatePause(item) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("已连接的设备会断线，端口和 Token 保留，有效期继续计算。")
            }
            .task {
                if savedSignature == nil { savedSignature = signature }
                checkingSources = true
                defer { checkingSources = false }
                async let environment: Void = model.loadShareEnvironment()
                await model.load(.shares)
                await environment
                if let item = persistedShare, savedSignature == signature {
                    links = model.shareURL(kind: kind, name: name, token: item.token)
                }
                if !model.loaded.contains(.subscriptions) { await model.load(.subscriptions) }
                if kind == .file && !model.loaded.contains(.files) { await model.load(.files) }
            }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(saving)
    }

    /// 顶部：「完成」胶囊 + 标题，下面「复制链接 / 创建分享」。固定在顶部、不随内容滚动。
    private var header: some View {
        StoreEditorHeader(title: screenTitle, cancelTitle: "完成", cancelEnabled: !saving, cancel: { dismiss() }) {
            StoreEditorAction(title: "复制链接", symbol: "link", enabled: activeLink != nil) {
                guard let activeLink else { return }
                StoreClipboard.copy(activeLink.absoluteString)
            }
            StoreEditorAction(title: editing ? "保存" : "创建分享", symbol: "checkmark",
                              enabled: !name.isEmpty && !saving && !checkingSources, prominent: true, action: save)
        }
    }

    private var contentSections: some View {
        Group {
            StoreFormSection("分享来源", footer: editing ? "已创建的分享不能更换来源" : nil) {
                let display = model.records[kind]?.first { $0.name == name }?.title ?? name
                StoreFormNavRow(title: name.isEmpty ? "来源" : kind.title,
                                value: display.isEmpty ? "选择" : display,
                                symbol: kind.symbol, showsChevron: !editing) { pickSource = true }
                if checkingSources && name.isEmpty {
                    StoreLoadingView("正在载入分享来源").padding(.vertical, 12)
                }
            }
            linkSection
            relaySection
            StoreFormSection("有效期", footer: expiryFooter) { expiryFields }
            StoreFormSection("访问", footer: tokenFooter) {
                StoreFormTextRow(title: "自定义 Token", text: $token)
                if !token.isEmpty {
                    Button("改为自动生成") { token = ""; links = nil }
                        .buttonStyle(StoreGlassCapsuleButtonStyle())
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }
            }
            StoreFormSection("输出加密", footer: "填写后输出会加密，留空不加密", accessory: {
                Button("生成密钥") { showAge = true }.buttonStyle(StoreGlassCapsuleButtonStyle())
            }) {
                StoreFormTextRow(title: "AGE 公钥", text: $agePublicKey)
            }
        }
    }

    private var expiryFooter: String? {
        switch mode {
        case .date: return "需要 Sub-Store 后端 2.22.6 及以上"
        case .lifetime: return "不会自动过期，只能手动暂停或删除"
        default: return nil
        }
    }

    private var tokenFooter: String {
        guard let original = persistedShare?.token else { return "留空自动生成" }
        return token.trimmingCharacters(in: .whitespacesAndNewlines) == original
            ? "保留这个 Token，原链接继续可用" : "保存后旧链接会失效"
    }

    @ViewBuilder private var expiryFields: some View {
        StoreGlassSegment(options: ShareExpiry.allCases.map { ($0, $0.rawValue) }, selection: $mode)
            .padding(.horizontal, 12)
        .padding(.vertical, 10)
        switch mode {
        case .duration:
            StoreFormRow {
                HStack(spacing: 10) {
                    Text("时长")
                    Spacer(minLength: 8)
                    TextField("", text: $duration)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        .accessibilityLabel("时长")
                    StoreMenuPicker(options: ShareUnit.allCases.map { ($0, $0.rawValue) }, selection: $unit)
                }
            }
        case .date:
            StoreFormRow {
                DatePicker("到期时间", selection: $deadline, displayedComponents: [.date, .hourAndMinute])
            }
            StoreFormRow {
                Stepper("秒：\(Calendar.current.component(.second, from: deadline))", value: Binding(
                    get: { Calendar.current.component(.second, from: deadline) },
                    set: { seconds in
                        let original = Calendar.current.component(.second, from: deadline)
                        deadline = deadline.addingTimeInterval(Double(seconds - original))
                    }
                ), in: 0...59)
            }
        case .count:
            StoreFormTextRow(title: "可下载次数", text: $count, keyboard: .numberPad)
            StoreFormTextRow(title: "已使用次数", text: $usedCount, keyboard: .numberPad)
        case .lifetime:
            EmptyView()
        }
    }

    @ViewBuilder private var linkSection: some View {
        if let activeLink {
            StoreFormSection("分享链接") {
                Text(activeLink.absoluteString)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16).padding(.vertical, 12)
                StoreFormButtonBar {
                    Button { StoreClipboard.copy(activeLink.absoluteString) } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                    Button { showLinkQR = true } label: { Label("二维码", systemImage: "qrcode") }
                    ShareTextButton(title: "发送", value: activeLink.absoluteString)
                }
            }
        } else if persistedShare != nil {
            StoreFormSection("分享链接", footer: "设置有改动，保存后才生效") {
                Text("保存后生成新链接").foregroundStyle(.secondary)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var appearanceSection: some View {
        StoreFormSection("显示") {
            StoreFormTextRow(title: "显示名称", text: $displayName, note: "留空沿用来源名称")
            StoreFormTagRow(title: "标签", suggestions: model.shares.flatMap { StoreRecordDraft.labels($0.data["tag"]) },
                            value: $tags)
            StoreFormAreaRow(title: "备注", text: $remark)
        }
        StoreFormIconSection(url: $icon, color: $isIconColor, fit: $iconFit)
    }

    @ViewBuilder private var relaySection: some View {
        if let item = currentShare, let paused = item.isPaused {
            let expired = item.expiredAt.map { $0 <= .now } ?? false
            let status = StoreSharePresentation(item: item, expired: expired)
            StoreFormSection("中转状态") {
                StoreFormRow {
                    HStack {
                        Label(status.label, systemImage: paused ? "pause.circle" : "play.circle")
                            .foregroundStyle(status.color)
                        Spacer()
                        Button(paused ? "恢复" : "暂停") {
                            if paused { updatePause(item) } else { showPauseConfirmation = true }
                        }
                        .disabled(saving || expired)
                    }
                }
            }
        }
    }

    private func chooseSource(kind: StoreKind, item: StoreRecord) {
        self.kind = kind
        name = item.name
        displayName = item.data["displayName"] as? String ?? item.data["display-name"] as? String ?? ""
        remark = item.data["remark"] as? String ?? ""
        tags = StoreRecordDraft.labels(item.data["tag"]).joined(separator: ", ")
        links = nil
    }

    private func updatePause(_ item: StoreRecord) {
        guard !saving else { return }
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do { try await model.togglePause(item) }
            catch { failure = error.localizedDescription }
        }
    }

    private static func savedDuration(_ input: [String: Any]) -> (unit: ShareUnit, value: String) {
        let known: [String: ShareUnit] = ["second": .second, "minute": .minute, "hour": .hour,
                                         "day": .day, "month": .month, "season": .quarter, "year": .year]
        if let key = input["expiresUnit"] as? String, let unit = known[key] {
            if let value = input["expiresValue"] as? String { return (unit, value) }
            if let value = input["expiresValue"] as? NSNumber { return (unit, value.stringValue) }
        }
        if let seconds = StoreDataCompatibility.durationSeconds(input["expiresIn"]), seconds.isFinite {
            let supported: [(ShareUnit, Double)] = [(.year, 31_536_000), (.quarter, 7_776_000), (.month, 2_592_000),
                                                     (.day, 86_400), (.hour, 3600), (.minute, 60)]
            if let (unit, factor) = supported.first(where: { seconds / $0.1 >= 1 && (seconds / $0.1).rounded() == seconds / $0.1 }) {
                return (unit, NSDecimalNumber(value: seconds / factor).stringValue)
            }
            return (.second, NSDecimalNumber(value: seconds).stringValue)
        }
        if let end = StoreDataCompatibility.shareDeadline(input) {
            let seconds = max(1, end.timeIntervalSinceNow)
            let days = (seconds / 86_400 * 100).rounded(.up) / 100
            if seconds >= 864 { return (.day, NSDecimalNumber(value: days).stringValue) }
            return (.second, NSDecimalNumber(value: seconds.rounded(.up)).stringValue)
        }
        return (.day, "1")
    }

    private func expirationOptions() throws -> [String: Any] {
        switch mode {
        case .lifetime:
            return ["mode": "duration", "expiresUnit": "lifetime"]
        case .date:
            guard deadline > .now else { throw StoreFailure("请选择未来的到期时间。") }
            return ["mode": "datetime", "exp": Int(deadline.timeIntervalSince1970 * 1000)]
        case .count:
            guard !relay else { throw StoreFailure("当前中转后端支持按时间到期。") }
            guard let limit = Int(count), let used = Int(usedCount),
                  (1...9_007_199_254_740_991).contains(limit), (0...limit).contains(used) else {
                throw StoreFailure("请输入有效的次数，已使用次数不能超过上限。")
            }
            return ["mode": "count", "count": limit, "usedCount": used]
        case .duration:
            let normalized = duration.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
            guard let value = Double(normalized), value.isFinite, value > 0, value <= 365_000 else {
                throw StoreFailure("请输入有效的时长。")
            }
            let encoding = unit.encoding
            if let key = unit.metadataKey {
                let recordedValue = (value * 100).rounded() / 100
                guard recordedValue > 0 else { throw StoreFailure("请输入至少 0.01 的时长。") }
                return [
                    "mode": "duration",
                    "expiresIn": NSDecimalNumber(value: recordedValue * encoding.factor).stringValue + encoding.suffix,
                    "expiresValue": NSDecimalNumber(value: recordedValue).stringValue,
                    "expiresUnit": key
                ]
            }
            return ["mode": "duration", "expiresIn": NSDecimalNumber(value: value).stringValue + encoding.suffix]
        }
    }

    private func save() {
        let options: [String: Any]
        do { options = try expirationOptions() }
        catch { panel = .content; failure = error.localizedDescription; return }
        let customToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !customToken.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              customToken != ".", customToken != "..",
              !relay || NativeAPI.segment(customToken).utf8.count <= 512 else {
            failure = "Token 包含无效字符或过长。"
            return
        }
        guard !relay || kind != .file else {
            failure = "当前中转后端支持订阅和组合分享。"
            return
        }
        let key = agePublicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !relay || key.isEmpty else {
            failure = "当前中转后端不支持 AGE 加密输出。"
            panel = .content
            return
        }
        let labels = StoreRecordDraft.labels(tags)
        var metadata: [String: Any] = [
            "displayName": displayName, "remark": remark, "tag": labels,
            "icon": icon.trimmingCharacters(in: .whitespacesAndNewlines), "isIconColor": isIconColor
        ]
        if !iconFit.isEmpty { metadata["iconFit"] = iconFit }
        if !key.isEmpty { metadata["age-public-key"] = key }
        saving = true
        failure = nil
        Task {
            defer { saving = false }
            do {
                guard model.backend == base else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
                if mode == .date {
                    let env = try await NativeAPI.json(base: base, "/api/utils/env") as? [String: Any]
                    guard let version = env?["version"] as? String,
                          version.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).compare("2.22.6", options: .numeric) != .orderedAscending else {
                        throw StoreFailure("指定日期需要 Sub-Store 后端 2.22.6 或更高版本。")
                    }
                }
                guard model.backend == base else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
                let savedToken = try await model.createShare(kind: kind, name: name, metadata: metadata,
                                                              requestedToken: customToken.isEmpty ? nil : customToken,
                                                              options: options, renewing: persistedShare)
                persistedShare = model.shares.first { $0.name == name && $0.shareType == kind.shareType && $0.token == savedToken }
                    ?? StoreRecord(data: ["name": name, "type": kind.shareType, "token": savedToken])
                token = savedToken
                links = model.shareURL(kind: kind, name: name, token: savedToken)
                savedSignature = signature
                // 链接照样自动复制，然后收起页面
                if let links { StoreClipboard.copy(links.absoluteString) }
                saving = false
                if let onSaved { onSaved() } else { dismiss() }
            } catch {
                panel = .content
                failure = error.localizedDescription
            }
        }
    }
}

private struct ShareTextButton: View {
    let title: String
    let value: String
    @State private var presented = false

    var body: some View {
        Button(title) { presented = true }
            .sheet(isPresented: $presented) { StoreActivity(value: value) }
    }
}

private struct StoreActivity: UIViewControllerRepresentable {
    let value: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [value], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}


private struct StoreShareSourcePicker: View {
    @ObservedObject var model: NativeSubStore
    let apply: (StoreKind, StoreRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: StoreKind
    @State private var query = ""

    init(model: NativeSubStore, initial: StoreKind, apply: @escaping (StoreKind, StoreRecord) -> Void) {
        self.model = model
        self.apply = apply
        _kind = State(initialValue: initial)
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreCapsulePicker([.sub, .collection, .file], selection: $kind) { $0.title }
                StoreOutlineField(title: "搜索来源", hint: "", text: $query)
                let page: StorePage = kind == .file ? .files : .subscriptions
                let entries = (model.records[kind] ?? []).filter {
                    query.isEmpty || $0.title.localizedStandardContains(query) || $0.name.localizedStandardContains(query)
                        || StoreRecordDraft.labels($0.data["tag"]).contains { $0.localizedStandardContains(query) }
                }
                if model.busy.contains(page) && entries.isEmpty {
                    StoreLoadingView("正在载入来源")
                } else if entries.isEmpty {
                    StoreGlassSection {
                        Text(model.issues[page] ?? "没有匹配的来源").foregroundStyle(.secondary)
                        if model.issues[page] != nil { Button("重试") { Task { await model.load(page) } }.buttonStyle(StoreGlassCapsuleButtonStyle()) }
                    }
                }
                ForEach(entries) { item in
                    Button {
                        apply(kind, item)
                        dismiss()
                    } label: {
                        Label(item.title, systemImage: kind.symbol)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(StorePanelSurface())
                }
            }
            .navigationTitle("选择分享来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("取消") { dismiss() } }
            .task(id: kind) {
                let page: StorePage = kind == .file ? .files : .subscriptions
                if !model.loaded.contains(page) { await model.load(page) }
            }
        }.navigationViewStyle(.stack)
    }
}
