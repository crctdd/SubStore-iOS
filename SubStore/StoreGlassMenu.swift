import SwiftUI
import UIKit

// MARK: - iOS 26 风格的玻璃弹出菜单（替代系统 Menu / contextMenu，所有系统版本一样）
//
// 用法和系统 Menu 一样：
//   StoreGlassMenu { Button("编辑") { … } } label: { Image(systemName: "ellipsis") }
//   StoreGlassMenu("复制") { Button("节点名称") { … } }
//   someRow.storeGlassContextMenu { Button("上移") { … } }   // 长按弹出
// 菜单里点任意一项都会先关闭菜单再执行。透明参数复用 StoreGlassSurface，和卡片完全一致。

/// 记录触发按钮在窗口里的位置：点的那一刻才读取，不在滚动时每帧更新。
final class StoreMenuAnchor {
    weak var view: UIView?
    var frame: CGRect {
        guard let view, view.window != nil else { return .zero }
        return view.convert(view.bounds, to: nil)
    }
}

private struct StoreMenuAnchorView: UIViewRepresentable {
    let anchor: StoreMenuAnchor
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        anchor.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}

struct StoreGlassMenu<Label: View, Content: View>: View {
    private let content: () -> Content
    private let label: Label
    @State private var anchor = StoreMenuAnchor()

    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label) {
        self.content = content
        self.label = label()
    }

    var body: some View {
        Button {
            StoreMenuPresenter.shared.show(from: anchor.frame, content: content)
        } label: {
            label
        }
        .background(StoreMenuAnchorView(anchor: anchor))
    }
}

extension StoreGlassMenu where Label == Text {
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension View {
    /// 长按弹出玻璃菜单（替代系统 contextMenu）。
    func storeGlassContextMenu<Content: View>(@ViewBuilder _ content: @escaping () -> Content) -> some View {
        modifier(StoreGlassContextMenu(content: content))
    }
}

private struct StoreGlassContextMenu<MenuContent: View>: ViewModifier {
    let content: () -> MenuContent
    @State private var anchor = StoreMenuAnchor()

    func body(content view: Content) -> some View {
        view
            .background(StoreMenuAnchorView(anchor: anchor))
            .onLongPressGesture(minimumDuration: 0.45) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                StoreMenuPresenter.shared.show(from: anchor.frame, content: content)
            }
            .accessibilityAction(named: Text("更多操作")) {
                StoreMenuPresenter.shared.show(from: anchor.frame, content: content)
            }
    }
}

// MARK: - 菜单里的选择项

/// 菜单里的一个开关项：右侧打勾表示开启（替代菜单里的 Toggle）。
struct StoreMenuToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            StoreMenuCheckLabel(title: title, checked: isOn)
        }
    }
}

/// 菜单里的单选项：当前选中的打勾（替代菜单里的 Picker）。
struct StoreMenuChoice<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { _, option in
            Button { selection = option.0 } label: {
                StoreMenuCheckLabel(title: option.1, checked: option.0 == selection)
            }
        }
    }
}

/// 菜单里的二级选择：显示「标题 · 当前值 ›」，点开换成选项列表（选项很多时用，比如语法语言）。
struct StoreMenuSubmenu<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        Button {
            let options = options
            let binding = $selection
            StoreMenuPresenter.shared.replace {
                StoreMenuChoice(options: options, selection: binding)
            }
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                Text(options.first { $0.0 == selection }?.1 ?? "").foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .environment(\.storeMenuKeepsOpen, true)
    }
}

struct StoreMenuCheckLabel: View {
    let title: String
    let checked: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .opacity(checked ? 1 : 0)
                .frame(width: 22)
            Text(title)
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

private struct StoreMenuKeepsOpenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// 为 true 的项点完不关闭菜单（二级菜单的入口）。
    var storeMenuKeepsOpen: Bool {
        get { self[StoreMenuKeepsOpenKey.self] }
        set { self[StoreMenuKeepsOpenKey.self] = newValue }
    }
}

// MARK: - 菜单项样式

private struct StoreMenuItemStyle: ButtonStyle {
    let dismiss: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        StoreMenuItemBody(configuration: configuration, dismiss: dismiss)
    }
}

private struct StoreMenuItemBody: View {
    let configuration: ButtonStyleConfiguration
    let dismiss: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.storeMenuKeepsOpen) private var keepsOpen

    var body: some View {
        let destructive = configuration.role == .destructive
        configuration.label
            .labelStyle(StoreMenuLabelStyle())
            .font(.body)
            .lineLimit(2)
            .foregroundStyle(destructive ? Color(red: 1, green: 0.42, blue: 0.39) : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .padding(.horizontal, 14)
            .background {
                if configuration.isPressed {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08))
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 8)
            .opacity(enabled ? 1 : 0.4)
            .onChange(of: configuration.isPressed) { pressed in
                // 松手时关闭菜单（动作本身由 Button 执行）；二级入口不关闭
                if !pressed && !keepsOpen { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { dismiss() } }
            }
    }
}

/// 图标在左、文字在右，图标列固定宽度，所有项的文字对齐。
private struct StoreMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon
                .font(.body)
                .frame(width: 22)
            configuration.title
        }
    }
}

// MARK: - 弹出层

@MainActor
final class StoreMenuPresenter {
    static let shared = StoreMenuPresenter()

    private var host: UIHostingController<AnyView>?
    private var anchor: CGRect = .zero
    private var token = 0

    func show<Content: View>(from anchor: CGRect, @ViewBuilder content: @escaping () -> Content) {
        guard let window = Self.keyWindow() else { return }
        dismiss(animated: false)
        self.anchor = anchor
        present(in: window, content: AnyView(content()))
    }

    /// 在同一位置把菜单内容换掉（二级菜单）。
    func replace<Content: View>(@ViewBuilder content: @escaping () -> Content) {
        guard let window = host?.view.window ?? Self.keyWindow() else { return }
        dismiss(animated: false)
        present(in: window, content: AnyView(content()))
    }

    func dismiss(animated: Bool = true) {
        guard let host else { return }
        self.host = nil
        if animated {
            UIView.animate(withDuration: 0.16, animations: { host.view.alpha = 0 }) { _ in host.view.removeFromSuperview() }
        } else {
            host.view.removeFromSuperview()
        }
    }

    private func present(in window: UIWindow, content: AnyView) {
        token += 1
        let mode = StoreColorMode.current
        let overlay = StoreMenuOverlay(anchor: anchor, safe: window.safeAreaInsets, content: content) { [weak self] in self?.dismiss() }
            .tint(StorePalette.accent)
            .preferredColorScheme(mode.scheme)
        let controller = UIHostingController(rootView: AnyView(overlay))
        controller.view.backgroundColor = .clear
        controller.view.frame = window.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.overrideUserInterfaceStyle = mode.interfaceStyle
        window.addSubview(controller.view)
        host = controller
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}

private struct StoreMenuOverlay: View {
    let anchor: CGRect
    let safe: UIEdgeInsets
    let content: AnyView
    let dismiss: () -> Void

    @State private var size: CGSize = .zero
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let width: CGFloat = 262
    private let margin: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.size
            let maxHeight = max(160, bounds.height - safe.top - safe.bottom - margin * 2)
            let height = min(size.height, maxHeight)
            // 横向：按钮在右半边就右对齐，在左半边就左对齐；不超出屏幕
            let preferredX = anchor.midX > bounds.width / 2 ? anchor.maxX - width : anchor.minX
            let x = min(max(margin, preferredX), bounds.width - width - margin)
            // 纵向：下方放得下就放下方，否则放上方，再不行就贴边
            let below = anchor.maxY + 8
            let above = anchor.minY - 8 - height
            let fitsBelow = below + height <= bounds.height - safe.bottom - margin
            let y = fitsBelow ? below : max(safe.top + margin, above)
            let fromTop = fitsBelow
            let originX: CGFloat = anchor.midX > bounds.width / 2 ? 0.9 : 0.1

            ZStack(alignment: .topLeading) {
                Color.black.opacity(shown ? 0.12 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityLabel("关闭菜单")
                    .accessibilityAddTraits(.isButton)

                // 量尺寸用的隐藏副本：不放在 ScrollView 里，尺寸一定读得到（不依赖 preference 穿过 ScrollView）
                items
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { inner in
                        Color.clear
                            .onAppear { measured(inner.size) }
                            .onChange(of: inner.size) { measured($0) }
                    })
                    .hidden()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                ScrollView(.vertical, showsIndicators: false) {
                    items
                }
                .frame(width: width, height: size == .zero ? maxHeight : height)
                .modifier(StoreGlassSurface(shape: RoundedRectangle(cornerRadius: 30, style: .continuous), elevated: true))
                .scaleEffect(shown || reduceMotion ? 1 : 0.6, anchor: UnitPoint(x: originX, y: fromTop ? 0 : 1))
                .opacity(shown ? 1 : 0)
                .offset(x: x, y: y)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape, dismiss)
            }
            .onAppear {
                // 保底：万一尺寸没量到，也在很短时间后显示出来，不会出现「看不见但挡住点击」的情况
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { reveal() }
            }
        }
        .ignoresSafeArea()
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
                .buttonStyle(StoreMenuItemStyle(dismiss: dismiss))
        }
        .padding(.vertical, 8)
    }

    private func measured(_ new: CGSize) {
        guard new.height > 0 else { return }
        size = new
        reveal()
    }

    private func reveal() {
        guard !shown else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.72)) {
            shown = true
        }
    }
}

// MARK: - 紧凑的下拉选择（右侧「当前值 + 上下箭头」，点开是玻璃菜单）

struct StoreMenuPicker<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var placeholder = ""

    private var current: String { options.first { $0.0 == selection }?.1 ?? placeholder }

    var body: some View {
        StoreGlassMenu {
            StoreMenuChoice(options: options, selection: $selection)
        } label: {
            HStack(spacing: 4) {
                Text(current).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(StorePalette.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityValue(current)
    }
}

/// 卡片里整行可点的操作按钮：左对齐主题蓝文字，行高和开关行一致。
struct StoreActionRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(StorePalette.accent)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : (enabled ? 1 : 0.4))
    }
}

// MARK: - 「已复制」胶囊提示（中间偏上、水平居中，2 秒消失；尺寸与玻璃同「保存设置」胶囊按钮）

/// 所有复制到剪贴板的操作都走这里：写入剪贴板后弹「已复制」。
@MainActor
enum StoreClipboard {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
        StoreToastPresenter.shared.show("已复制")
    }

    static func copy(_ url: URL) {
        UIPasteboard.general.url = url
        StoreToastPresenter.shared.show("已复制")
    }
}

@MainActor
final class StoreToastPresenter {
    static let shared = StoreToastPresenter()
    private var host: UIHostingController<AnyView>?
    private var token = 0

    func show(_ text: String, duration: TimeInterval = 2) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow }) else { return }
        remove(animated: false)
        token += 1
        let current = token
        let mode = StoreColorMode.current
        let view = StoreToastView(text: text)
            .preferredColorScheme(mode.scheme)
        let controller = UIHostingController(rootView: AnyView(view))
        controller.view.backgroundColor = .clear
        controller.view.frame = window.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.isUserInteractionEnabled = false
        controller.overrideUserInterfaceStyle = mode.interfaceStyle
        window.addSubview(controller.view)
        host = controller
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.token == current else { return }
            self.remove(animated: true)
        }
    }

    private func remove(animated: Bool) {
        guard let host else { return }
        self.host = nil
        if animated {
            UIView.animate(withDuration: 0.2, animations: { host.view.alpha = 0 }) { _ in host.view.removeFromSuperview() }
        } else {
            host.view.removeFromSuperview()
        }
    }
}

private struct StoreToastView: View {
    let text: String
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            Text(text)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.vertical, 7)
                .padding(.horizontal, 12)
                .modifier(StoreGlassSurface(shape: Capsule(), floating: true))
                .opacity(shown ? 1 : 0)
                .scaleEffect(shown || reduceMotion ? 1 : 0.92)
                .frame(maxWidth: .infinity)
                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.32)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
    }
}

// MARK: - 居中提示框（iOS 26 风格玻璃，替代系统 alert；玻璃参数同底部导航栏）

@MainActor
final class StoreAlertPresenter {
    static let shared = StoreAlertPresenter()
    private var host: UIHostingController<AnyView>?

    /// 显示一条提示，点「确定」或点外面关闭后回调 onClose。
    func show(title: String = "SubStore", message: String, onClose: @escaping () -> Void) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow }) else { return }
        dismiss(animated: false)
        let mode = StoreColorMode.current
        let view = StoreGlassAlertView(title: title, message: message) { [weak self] in
            self?.dismiss()
            onClose()
        }
        .tint(StorePalette.accent)
        .preferredColorScheme(mode.scheme)
        let controller = UIHostingController(rootView: AnyView(view))
        controller.view.backgroundColor = .clear
        controller.view.frame = window.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.overrideUserInterfaceStyle = mode.interfaceStyle
        window.addSubview(controller.view)
        host = controller
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func dismiss(animated: Bool = true) {
        guard let host else { return }
        self.host = nil
        if animated {
            UIView.animate(withDuration: 0.18, animations: { host.view.alpha = 0 }) { _ in host.view.removeFromSuperview() }
        } else {
            host.view.removeFromSuperview()
        }
    }
}

private struct StoreGlassAlertView: View {
    let title: String
    let message: String
    let close: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.28 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)

            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text(title).font(.headline)
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 6)

                Button(action: close) {
                    Text("确定")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(StorePalette.accent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.07)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .frame(maxWidth: 300)
            // 玻璃参数和底部导航栏一致：实时模糊 + 原来的透明度和阴影
            .modifier(StoreGlassSurface(shape: RoundedRectangle(cornerRadius: 32, style: .continuous), floating: true))
            .scaleEffect(shown || reduceMotion ? 1 : 1.12)
            .opacity(shown ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, close)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.8)) { shown = true }
        }
    }
}

extension View {
    /// 用玻璃提示框显示一条可选消息；消息置为 nil 即关闭。
    func storeGlassAlert(message: Binding<String?>) -> some View {
        modifier(StoreGlassAlertModifier(message: message))
    }
}

private struct StoreGlassAlertModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .onAppear { present(message) }
            .onChange(of: message) { present($0) }
    }

    private func present(_ text: String?) {
        guard let text, !text.isEmpty else { StoreAlertPresenter.shared.dismiss(); return }
        let binding = $message
        StoreAlertPresenter.shared.show(message: text) { binding.wrappedValue = nil }
    }
}

// MARK: - 底部弹出的确认框（iOS 26 风格玻璃，替代系统 confirmationDialog；玻璃参数同底部导航栏）
//
// 用法和 confirmationDialog 一样，只是名字换成 storeGlassDialog：
//   .storeGlassDialog("清空日志？", isPresented: $confirm, titleVisibility: .visible) {
//       Button("清空", role: .destructive) { … }
//       Button("取消", role: .cancel) {}
//   } message: { Text("…") }

extension View {
    func storeGlassDialog<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
        @ViewBuilder actions: @escaping () -> Actions, @ViewBuilder message: @escaping () -> Message
    ) -> some View {
        modifier(StoreGlassDialogModifier(title: title, isPresented: isPresented,
                                          actions: { AnyView(actions()) }, message: { AnyView(message()) }))
    }

    func storeGlassDialog<Actions: View>(
        _ title: String, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
        @ViewBuilder actions: @escaping () -> Actions
    ) -> some View {
        modifier(StoreGlassDialogModifier(title: title, isPresented: isPresented,
                                          actions: { AnyView(actions()) }, message: nil))
    }
}

private struct StoreGlassDialogModifier: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let actions: () -> AnyView
    let message: (() -> AnyView)?
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented) { shown in
                if shown { present() } else { StoreDialogPresenter.shared.dismiss(token: token) }
            }
            .onAppear { if isPresented { present() } }
    }

    private func present() {
        let binding = $isPresented
        StoreDialogPresenter.shared.show(token: token, title: title, message: message?(), actions: actions()) {
            binding.wrappedValue = false
        }
    }
}

@MainActor
final class StoreDialogPresenter {
    static let shared = StoreDialogPresenter()
    private var host: UIHostingController<AnyView>?
    private var current: UUID?
    private var onClose: (() -> Void)?

    func show(token: UUID, title: String, message: AnyView?, actions: AnyView, onClose: @escaping () -> Void) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow }) else { onClose(); return }
        remove(animated: false)
        current = token
        self.onClose = onClose
        let mode = StoreColorMode.current
        let view = StoreGlassDialogView(title: title, message: message, actions: actions) { [weak self] in
            self?.close()
        }
        .tint(StorePalette.accent)
        .preferredColorScheme(mode.scheme)
        let controller = UIHostingController(rootView: AnyView(view))
        controller.view.backgroundColor = .clear
        controller.view.frame = window.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.overrideUserInterfaceStyle = mode.interfaceStyle
        window.addSubview(controller.view)
        host = controller
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    /// 外部把 isPresented 置为 false 时关闭（只关自己那一个）。
    func dismiss(token: UUID) {
        guard current == token else { return }
        onClose = nil
        remove(animated: true)
    }

    /// 点了按钮或点了外面：关闭并把 isPresented 置回 false。
    private func close() {
        let callback = onClose
        onClose = nil
        remove(animated: true)
        callback?()
    }

    private func remove(animated: Bool) {
        current = nil
        guard let host else { return }
        self.host = nil
        if animated {
            UIView.animate(withDuration: 0.2, animations: { host.view.alpha = 0 }) { _ in host.view.removeFromSuperview() }
        } else {
            host.view.removeFromSuperview()
        }
    }
}

private struct StoreGlassDialogView: View {
    let title: String
    let message: AnyView?
    let actions: AnyView
    let close: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.28 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)

            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    if !title.isEmpty { Text(title).font(.headline) }
                    if let message {
                        message.font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.top, 6)

                VStack(spacing: 8) {
                    actions.buttonStyle(StoreDialogButtonStyle(close: close))
                }
            }
            .padding(16)
            .frame(maxWidth: 500)
            // 玻璃参数和底部导航栏一致
            .modifier(StoreGlassSurface(shape: RoundedRectangle(cornerRadius: 34, style: .continuous), floating: true))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .offset(y: shown || reduceMotion ? 0 : 420)
            .opacity(shown ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, close)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.86)) { shown = true }
        }
    }
}

/// 确认框里的按钮：整宽胶囊；危险操作红字，取消加粗。
private struct StoreDialogButtonStyle: ButtonStyle {
    let close: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        StoreDialogButtonBody(configuration: configuration, close: close)
    }
}

private struct StoreDialogButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let close: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let role = configuration.role
        configuration.label
            .font(role == .cancel ? .body.weight(.semibold) : .body)
            .foregroundStyle(role == .destructive ? Color(red: 1, green: 0.42, blue: 0.39) : StorePalette.accent)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed
                ? (scheme == .dark ? 0.22 : 0.14)
                : (scheme == .dark ? 0.12 : 0.07))))
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
            .onChange(of: configuration.isPressed) { pressed in
                // 松手后关闭（按钮动作先执行）
                if !pressed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { close() } }
            }
    }
}

// MARK: - 胶囊玻璃按钮（尺寸同系统 bordered 常规尺寸；玻璃参数同底部导航栏）

struct StoreGlassCapsuleButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        StoreGlassCapsuleButtonBody(configuration: configuration, prominent: prominent)
    }
}

private struct StoreGlassCapsuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(prominent ? .body.weight(.semibold) : .body)
            .foregroundStyle(configuration.role == .destructive ? Color(red: 1, green: 0.42, blue: 0.39) : StorePalette.accent)
            .lineLimit(1)
            // 与系统 .bordered / .borderedProminent 常规尺寸相同的内边距
            .padding(.vertical, 7)
            .padding(.horizontal, 12)
            .modifier(StoreGlassSurface(shape: Capsule(), floating: true))
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
