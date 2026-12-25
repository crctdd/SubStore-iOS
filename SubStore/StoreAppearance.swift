import SwiftUI

/// 主题外观（设置 → 其他设置）。新版用新的存储键，装上后一律先是深色，旧的「深浅外观」不继承。
enum StoreColorMode: String, CaseIterable, Identifiable {
    case dark, light, system

    static let key = "store.appearance.colorMode"
    var id: Self { self }

    var title: String {
        switch self {
        case .dark: return "深色模式"
        case .light: return "浅色模式"
        case .system: return "跟随系统"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return .unspecified
        }
    }

    static var current: StoreColorMode {
        UserDefaults.standard.string(forKey: key).flatMap(StoreColorMode.init(rawValue:)) ?? .dark
    }
}

/// 设置 → 其他设置 → 主题外观：点开样式同「仅编辑时分组」。
struct StoreColorModeMenu: View {
    @AppStorage(StoreColorMode.key) private var mode = StoreColorMode.dark

    var body: some View {
        StoreGlassMenu {
            StoreMenuChoice(options: StoreColorMode.allCases.map { ($0, $0.title) }, selection: $mode)
        } label: {
            HStack(alignment: .center, spacing: 6) {
                Text(mode.title)
                Image(systemName: "chevron.up.chevron.down")
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.body)
        .foregroundStyle(StorePalette.accent)
        .accessibilityLabel("主题外观")
        .accessibilityValue(mode.title)
    }
}

enum StoreTheme: String, CaseIterable, Identifiable {
    case midnight = "黑蓝", ocean = "海湾", iris = "鸢尾", jade = "青松", dusk = "落日", graphite = "石墨"

    static let key = "store.appearance.theme"
    static let motionKey = "store.appearance.animate"

    var id: Self { self }

    /// 显示名：第一个「黑蓝」显示为「默认」；存储值仍是 rawValue，旧设置不受影响。
    var title: String { self == .midnight ? "默认" : rawValue }

    func colors(dark: Bool) -> [UIColor] {
        let palette: [UInt32]
        switch self {
        case .midnight: palette = dark ? [0x070C15, 0x193757, 0x24284E] : [0xECF4FF, 0xA8C8ED, 0xC7C8F1]
        case .ocean: palette = dark ? [0x071E2D, 0x15527C, 0x166264] : [0xE2F5FF, 0x93D6FF, 0x9FE8DE]
        case .iris: palette = dark ? [0x170F27, 0x4E3476, 0x6F3258] : [0xF2E9FF, 0xC7ABF2, 0xF2B9D5]
        case .jade: palette = dark ? [0x071E19, 0x145342, 0x214866] : [0xEBF8EF, 0x9FDFBE, 0xA7D7EE]
        case .dusk: palette = dark ? [0x291516, 0x794037, 0x572342] : [0xFFF4E9, 0xFFC29F, 0xEFACC9]
        case .graphite: palette = dark ? [0x131619, 0x383F4B, 0x424050] : [0xF0F2F7, 0xB9C6D2, 0xCFC8DA]
        }
        return palette.map {
            UIColor(red: CGFloat(($0 >> 16) & 255) / 255, green: CGFloat(($0 >> 8) & 255) / 255,
                    blue: CGFloat($0 & 255) / 255, alpha: 1)
        }
    }
}

private struct StoreBackdropPausedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// 为 true 时背景渐变停止动画（编辑页弹出时，后面的主页不再动，第 19 条）。
    var storeBackdropPaused: Bool {
        get { self[StoreBackdropPausedKey.self] }
        set { self[StoreBackdropPausedKey.self] = newValue }
    }
}

struct StoreBackdrop: View {
    @AppStorage(StoreTheme.key) private var theme = StoreTheme.midnight
    @AppStorage(StoreTheme.motionKey) private var motion = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @Environment(\.storeBackdropPaused) private var paused

    var body: some View {
        StoreGradientLayer(colors: theme.colors(dark: scheme == .dark),
                           animated: motion && !reduced && scene == .active && !paused)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct StoreGradientLayer: UIViewRepresentable {
    let colors: [UIColor]
    let animated: Bool

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ surface: Surface, context: Context) {
        surface.apply(colors: colors, animated: animated)
    }

    final class Surface: UIView {
        private let base = CAGradientLayer()
        private let glow = CAGradientLayer()
        private var palette: [UIColor] = []

        init() {
            super.init(frame: .zero)
            clipsToBounds = true
            isUserInteractionEnabled = false
            base.startPoint = CGPoint(x: 0.13, y: 0)
            base.endPoint = CGPoint(x: 0.85, y: 1)
            base.locations = [0, 0.54, 1]
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.48, y: 0.43)
            glow.endPoint = CGPoint(x: 1, y: 0.96)
            layer.addSublayer(base)
            layer.addSublayer(glow)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            base.frame = bounds
            glow.frame = bounds.insetBy(dx: -bounds.width * 0.22, dy: -bounds.height * 0.16)
            CATransaction.commit()
        }

        func apply(colors: [UIColor], animated: Bool) {
            if colors != palette {
                palette = colors
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                base.colors = colors.map(\.cgColor)
                glow.colors = [colors[1].withAlphaComponent(0.72).cgColor, colors[1].withAlphaComponent(0).cgColor]
                CATransaction.commit()
            }
            if animated {
                animate(base, key: "startPoint", from: base.startPoint, to: CGPoint(x: 0.88, y: 0.38))
                animate(base, key: "endPoint", from: base.endPoint, to: CGPoint(x: 0.18, y: 0.94))
                animate(glow, key: "startPoint", from: glow.startPoint, to: CGPoint(x: 0.64, y: 0.68))
                animate(glow, key: "endPoint", from: glow.endPoint, to: CGPoint(x: 1.08, y: 1.11))
            } else {
                base.removeAllAnimations()
                glow.removeAllAnimations()
            }
        }

        private func animate(_ gradient: CAGradientLayer, key: String, from: CGPoint, to: CGPoint) {
            guard gradient.animation(forKey: key) == nil else { return }
            let drift = CABasicAnimation(keyPath: key)
            drift.fromValue = NSValue(cgPoint: from)
            drift.toValue = NSValue(cgPoint: to)
            drift.duration = 6
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            gradient.add(drift, forKey: key)
        }
    }
}

struct StoreAppearanceSettings: View {
    @AppStorage(StoreTheme.key) private var theme = StoreTheme.midnight
    @AppStorage(StoreTheme.motionKey) private var motion = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        StoreGlassSection("其他设置") {
            StoreEditorGroupingMenu(showsCurrent: true)
            Divider()
            StoreColorModeMenu()
            Divider()
            Toggle("动态渐变", isOn: $motion)
            Divider()
            Text("渐变背景").font(.subheadline.weight(.semibold))
            ForEach(StoreTheme.allCases) { option in
                Button { theme = option } label: {
                    HStack(spacing: 12) {
                        Circle().fill(LinearGradient(colors: option.colors(dark: scheme == .dark).map(Color.init(uiColor:)),
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(Circle().strokeBorder(.primary.opacity(0.16)))
                            .frame(width: 28, height: 28)
                            .accessibilityHidden(true)
                        Text(option.title)
                        Spacer()
                        if option == theme {
                            Image(systemName: "checkmark").foregroundStyle(StorePalette.accent)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == theme ? .isSelected : [])
            }
        }
    }
}

