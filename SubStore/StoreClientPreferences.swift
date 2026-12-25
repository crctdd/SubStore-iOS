import SwiftUI

struct StoreClientPreferences: View {
    @AppStorage("store.list.simple") private var simple = false
    @AppStorage("store.list.remarks") private var remarks = true
    @AppStorage("store.list.showIcon") private var showIcon = true
    @AppStorage("store.list.defaultIcons") private var defaultIcons = false
    @AppStorage("store.list.iconFit") private var fit = "contain"
    @AppStorage("store.list.flowStyle") private var flowStyle = "background"
    @AppStorage("store.list.hideFiles") private var hideFiles = false
    @AppStorage("store.list.hideShares") private var hideShares = false
    @AppStorage("store.list.hideSync") private var hideSync = false
    @AppStorage("store.list.floatingAdd") private var floatAdd = false
    @AppStorage("store.list.floatingRefresh") private var floatRefresh = false
    @AppStorage("store.list.mode") private var listMode = "single-column"
    @AppStorage("store.list.wideMode") private var wideMode = "single-column"
    @AppStorage("store.list.narrowNavigation") private var narrowNavigation = false
    @AppStorage("store.export.webPreview") private var webPreview = false
    @AppStorage("store.editor.commonMode") private var commonMode = "expanded"
    @AppStorage("store.editor.actionButtons") private var actionButtons = "responsive"
    @AppStorage("store.editor.membersExpanded") private var membersExpanded = false
    @AppStorage(StoreRequestPolicy.timeoutKey) private var timeout = ""
    @AppStorage(StoreRequestPolicy.probeKey) private var checkTimeout = ""
    @AppStorage(StoreRequestPolicy.concurrencyKey) private var concurrency = ""
    @AppStorage(StoreRequestPolicy.spacingKey) private var wait = ""

    var body: some View {
        Group {
            StoreGlassSection("前端请求") {
                StoreOutlineField(title: "并发请求数", hint: "默认 5", text: $concurrency, keyboard: .numberPad)
                StoreOutlineField(title: "并发等待时间（毫秒）", hint: "默认 0", text: $wait, keyboard: .numberPad)
                StoreOutlineField(title: "连接测试超时（毫秒）", hint: "默认 5000", text: $checkTimeout, keyboard: .numberPad)
                StoreOutlineField(title: "普通请求超时（毫秒）", hint: "默认 50000", text: $timeout, keyboard: .numberPad)
            }
            StoreGlassSection("列表") {
                Toggle("简洁模式", isOn: $simple)
                Toggle("简洁模式显示备注", isOn: $remarks)
                Toggle("展示图标", isOn: $showIcon)
                Toggle("使用默认图标", isOn: $defaultIcons)
                StoreChoicePicker(title: "全局图标填充", options: [("contain", "完整显示"), ("cover", "裁切填满"),
                    ("fill", "拉伸"), ("none", "原始尺寸"), ("scale-down", "只缩小")], selection: $fit)
                StoreChoicePicker(title: "订阅流量进度", options: [("background", "显示"), ("hidden", "隐藏")], selection: $flowStyle)
                Toggle("悬浮添加按钮", isOn: $floatAdd)
                Toggle("悬浮刷新按钮", isOn: $floatRefresh)
                Toggle("隐藏文件页", isOn: $hideFiles)
                Toggle("隐藏分享页", isOn: $hideShares)
                Toggle("隐藏同步入口", isOn: $hideSync)
                StoreChoicePicker(title: "列表视图", options: Self.columns, selection: $listMode)
                Toggle("宽屏使用窄导航", isOn: $narrowNavigation)
                StoreChoicePicker(title: "宽屏窄导航列表", options: Self.columns, selection: $wideMode)
            }
            StoreGlassSection("编辑与预览") {
                Toggle("在浏览器预览", isOn: $webPreview)
                StoreChoicePicker(title: "通用选项", options: [("expanded", "展开"), ("collapsed", "折叠"), ("hidden", "隐藏")],
                                  selection: $commonMode)
                StoreChoicePicker(title: "规则按钮布局", options: [("responsive", "跟随屏幕"), ("compact", "紧凑"), ("loose", "宽松")],
                                  selection: $actionButtons)
                Toggle("默认展开手动订阅", isOn: $membersExpanded)
            }
            StoreAppearanceSettings()
        }
    }

    private static let columns = [("single-column", "单列"), ("dual-column", "双列")]

    private static let mapping: [(String, String, Any)] = [
        ("isSimpleMode", "store.list.simple", false), ("isSimpleShowRemark", "store.list.remarks", true),
        ("isSimpleReicon", "store.list.showRefresh", true), ("isShowIcon", "store.list.showIcon", true),
        ("isDefaultIcon", "store.list.defaultIcons", false), ("iconFit", "store.list.iconFit", "contain"),
        ("isLeftRight", "store.list.swipeFromLeading", false), ("isSubItemMenuFold", "store.list.menusFolded", true),
        ("subProgressStyle", "store.list.flowStyle", "background"), ("hidePublicLinkActionButton", "store.list.hideOfficialSite", false),
        ("showFloatingAddButton", "store.list.floatingAdd", false), ("showFloatingRefreshButton", "store.list.floatingRefresh", false),
        ("istabBar", "store.list.hideSync", false), ("istabBar2", "store.list.hideFiles", false), ("istabBar3", "store.list.hideShares", false),
        ("listPageViewMode", "store.list.mode", "single-column"), ("listPageViewModeInWideScreenNarrowMode", "store.list.wideMode", "single-column"),
        ("useNarrowModeOnWideScreen", "store.list.narrowNavigation", false), ("displayPreviewInWebPage", "store.export.webPreview", false),
        ("editorCommonDisplayMode", "store.editor.commonMode", "expanded"), ("actionButtonsDisplayMode", "store.editor.actionButtons", "responsive")
    ]

    static func snapshot(defaults: UserDefaults = .standard) -> [String: Any] {
        var appearance = Dictionary(uniqueKeysWithValues: mapping.map { ($0.0, defaults.object(forKey: $0.1) ?? $0.2) })
        let storedGrouping = defaults.string(forKey: StoreEditorGrouping.key)
        appearance["editorGroupingMode"] = storedGrouping == StoreEditorGrouping.always.rawValue ? "always"
            : storedGrouping == StoreEditorGrouping.disabled.rawValue ? "disabled" : "edit-only"
        appearance["manualSubscriptionsDisplayMode"] = defaults.bool(forKey: "store.editor.membersExpanded") ? "expanded" : "collapsed"
        return appearance
    }

    static func apply(_ appearance: [String: Any], defaults: UserDefaults = .standard) {
        for (remote, local, fallback) in mapping {
            if let value = appearance[remote],
               (fallback is String && value is String) || (fallback is Bool && value is Bool) {
                defaults.set(value, forKey: local)
            }
        }
        if let mode = appearance["editorGroupingMode"] as? String {
            defaults.set((mode == "always" ? StoreEditorGrouping.always : mode == "disabled" ? .disabled : .editing).rawValue,
                         forKey: StoreEditorGrouping.key)
        }
        if let mode = appearance["manualSubscriptionsDisplayMode"] as? String {
            defaults.set(mode == "expanded", forKey: "store.editor.membersExpanded")
        }
    }

    static func reset(defaults: UserDefaults = .standard) {
        let keys = mapping.map { $0.1 } + [
            StoreEditorGrouping.key, "store.editor.membersExpanded", StoreColorMode.key,
            StoreTheme.key, StoreTheme.motionKey, StoreRequestPolicy.timeoutKey, StoreRequestPolicy.probeKey,
            StoreRequestPolicy.concurrencyKey, StoreRequestPolicy.spacingKey
        ]
        for key in keys { defaults.removeObject(forKey: key) }
    }
}

enum StoreRequestPolicy {
    static let timeoutKey = "store.request.timeout"
    static let probeKey = "store.request.probeTimeout"
    static let concurrencyKey = "store.request.concurrency"
    static let spacingKey = "store.request.spacing"

    static func timeout(probe: Bool = false) -> TimeInterval {
        let fallback = probe ? 5.0 : 50.0
        guard let value = UserDefaults.standard.string(forKey: probe ? probeKey : timeoutKey).flatMap(Double.init),
              value.isFinite, value > 0 else { return fallback }
        return min(max(value / 1000, 0.1), 600)
    }
}

actor StoreRequestGate {
    static let shared = StoreRequestGate()
    private var active = 0
    private var lastStart = Date.distantPast

    func waitForTurn() async throws {
        let defaults = UserDefaults.standard
        let maxActive = min(32, max(1, defaults.string(forKey: StoreRequestPolicy.concurrencyKey).flatMap(Int.init) ?? 5))
        let milliseconds = min(60_000, max(0, defaults.string(forKey: StoreRequestPolicy.spacingKey).flatMap(Int.init) ?? 0))
        while active >= maxActive || Date().timeIntervalSince(lastStart) * 1000 < Double(milliseconds) {
            try await Task.sleep(nanoseconds: 45_000_000)
        }
        try Task.checkCancellation()
        lastStart = Date()
        active += 1
    }

    func finish() { active -= 1 }
}
