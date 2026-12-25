import Foundation

/// 分享连接配置的导入 / 导出链接（原在旧的 ConfigShareViewController.swift 里，原生页面仍在用）。
struct SharedSubStoreConfig {
    static let scheme = "substoreios"

    static func exportURL() -> URL? {
        let backend = AppSettings.backendURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !backend.isEmpty else { return nil }

        var components = URLComponents()
        components.scheme = scheme
        components.host = "import"
        components.queryItems = [
            URLQueryItem(name: "backend", value: backend),
            URLQueryItem(name: "shareBase", value: AppSettings.publicShareURL(for: backend)),
            URLQueryItem(name: "name", value: AppSettings.backendLabel(for: backend)),
            URLQueryItem(name: "tail", value: AppSettings.tailscaleIP),
            URLQueryItem(name: "port", value: AppSettings.backendPort),
            URLQueryItem(name: "useTail", value: AppSettings.useTailscale ? "1" : "0"),
            URLQueryItem(name: "allowHTTP", value: AppSettings.allowHTTPBackend ? "1" : "0"),
            URLQueryItem(name: "allowTail", value: AppSettings.allowTailnetHTTP ? "1" : "0"),
            URLQueryItem(name: "allowLAN", value: AppSettings.allowLANHTTP ? "1" : "0"),
            URLQueryItem(name: "allowPublic", value: AppSettings.allowPublicHTTP ? "1" : "0"),
            URLQueryItem(name: "custom", value: AppSettings.customHTTPHosts)
        ]
        return components.url
    }

    @discardableResult
    static func importURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == "import",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] where item.value != nil {
            values[item.name] = item.value
        }

        guard let backend = values["backend"],
              AppSettings.isValidBackendURL(backend) else { return false }

        // Tail 参数必须先保存，再激活实际后端；这样导入 VPS 时不会被旧 useTail 值覆盖，
        // 导入 Tail 地址时也能由 backendURL 与 Tail 参数的精确匹配得到一致状态。
        if let value = values["tail"] { AppSettings.tailscaleIP = value }
        if let value = values["port"] { AppSettings.backendPort = value }
        if values["allowHTTP"] != nil { AppSettings.allowHTTPBackend = values["allowHTTP"] == "1" }
        if values["allowTail"] != nil { AppSettings.allowTailnetHTTP = values["allowTail"] == "1" }
        if values["allowLAN"] != nil { AppSettings.allowLANHTTP = values["allowLAN"] == "1" }
        if values["allowPublic"] != nil { AppSettings.allowPublicHTTP = values["allowPublic"] == "1" }
        if let value = values["custom"] { AppSettings.customHTTPHosts = value }
        AppSettings.activateBackendURL(backend)
        let normalized = AppSettings.normalizeBackendURL(backend)
        if let share = values["shareBase"], share.isEmpty || AppSettings.isValidBackendURL(share) {
            AppSettings.setPublicShareURL(share, for: normalized)
        }
        if let name = values["name"] { AppSettings.setBackendLabel(name, for: normalized) }
        return true
    }
}

