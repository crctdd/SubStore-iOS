import SwiftUI

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        // 所有开关（包括 UIKit 设置页）打开时统一用主题蓝
        _ = StorePalette.applySwitchTint

        // 冷启动扫码导入时先落盘，原生界面第一次加载就能拿到新配置。
        if let url = connectionOptions.urlContexts.first?.url {
            _ = SharedSubStoreConfig.importURL(url)
        }

        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.067, green: 0.071, blue: 0.078, alpha: 1)
                : UIColor(red: 0.949, green: 0.953, blue: 0.961, alpha: 1)
        }
        window.rootViewController = UIHostingController(rootView: NativeStoreRoot())
        window.makeKeyAndVisible()
        self.window = window
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url, SharedSubStoreConfig.importURL(url) else { return }
        NotificationCenter.default.post(name: .subStoreConfigImported, object: nil)
        showImportedBanner()
    }

    private func showImportedBanner() {
        guard window != nil else { return }
        // 玻璃提示框（第 28 条），和 App 里其他提示一致
        StoreAlertPresenter.shared.show(title: "配置已导入", message: "连接地址和高级网络策略已经保存。") {}
    }
}
