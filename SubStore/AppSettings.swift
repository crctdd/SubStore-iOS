import Foundation

struct AppSettings {
    private enum Keys {
        static let backendURL = "backendURL"
        static let backendURLs = "backendURLs"
        static let publicSubscriptionURL = "publicSubscriptionURL"
        static let tailscaleIP = "tailscaleIP"
        static let backendPort = "backendPort"
        static let useTailscale = "useTailscale"
        static let allowHTTPBackend = "allowHTTPBackend"
        static let allowTailnetHTTP = "allowTailnetHTTP"
        static let allowLANHTTP = "allowLANHTTP"
        static let allowPublicHTTP = "allowPublicHTTP"
        static let customHTTPHosts = "customHTTPHosts"
    }

    static var backendURL: String {
        get { UserDefaults.standard.string(forKey: Keys.backendURL) ?? "" }
        set { activateBackendURL(newValue) }
    }

    static var publicSubscriptionURL: String {
        get { UserDefaults.standard.string(forKey: Keys.publicSubscriptionURL) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Keys.publicSubscriptionURL) }
    }

    static func backendLabel(for url: String) -> String {
        (UserDefaults.standard.dictionary(forKey: "store.backend.labels")?[url] as? String) ?? ""
    }

    static func setBackendLabel(_ label: String, for url: String) {
        setBackendValue(label, url: url, key: "store.backend.labels")
    }

    static func publicShareURL(for url: String) -> String {
        if let stored = UserDefaults.standard.dictionary(forKey: "store.backend.publicURLs")?[url] as? String {
            return stored
        }
        return url == backendURL ? publicSubscriptionURL : ""
    }

    static func setPublicShareURL(_ value: String, for url: String) {
        setBackendValue(normalizeBackendURL(value), url: url, key: "store.backend.publicURLs")
        if url == backendURL { publicSubscriptionURL = normalizeBackendURL(value) }
    }

    private static func setBackendValue(_ value: String, url: String, key: String) {
        guard !url.isEmpty else { return }
        var values = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        values[url] = value
        UserDefaults.standard.set(values, forKey: key)
    }

    /// 用户保存过的后端地址。第一次升级到支持地址管理的版本时，会迁移当前地址一次。
    /// 存储键建立后（即使列表为空）不会再次自动迁移，避免已删除的当前地址重新出现。
    static var backendURLs: [String] {
        get {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: Keys.backendURLs) == nil {
                let current = normalizeBackendURL(defaults.string(forKey: Keys.backendURL) ?? "")
                let migrated = isValidBackendURL(current) ? [current] : []
                defaults.set(migrated, forKey: Keys.backendURLs)
                return migrated
            }

            let stored = defaults.stringArray(forKey: Keys.backendURLs) ?? []
            let normalized = normalizedBackendURLs(stored)
            if normalized != stored {
                defaults.set(normalized, forKey: Keys.backendURLs)
            }
            return normalized
        }
        set {
            UserDefaults.standard.set(normalizedBackendURLs(newValue), forKey: Keys.backendURLs)
        }
    }

    static var tailscaleIP: String {
        get { UserDefaults.standard.string(forKey: Keys.tailscaleIP) ?? "" }
        set {
            UserDefaults.standard.set(clean(newValue), forKey: Keys.tailscaleIP)
            synchronizeStoredTailscaleState()
        }
    }

    static var backendPort: String {
        get { UserDefaults.standard.string(forKey: Keys.backendPort) ?? "" }
        set {
            UserDefaults.standard.set(clean(newValue), forKey: Keys.backendPort)
            synchronizeStoredTailscaleState()
        }
    }

    /// `backendURL` 是实际连接地址的唯一真相。这个值只反映当前地址是否正好是已配置的 Tail 地址，
    /// 不再允许历史布尔值把 VPS 地址误判成 Tail 地址。
    static var useTailscale: Bool {
        let derived = backendMatchesTailAddress(backendURL)
        if UserDefaults.standard.object(forKey: Keys.useTailscale) == nil ||
            UserDefaults.standard.bool(forKey: Keys.useTailscale) != derived {
            UserDefaults.standard.set(derived, forKey: Keys.useTailscale)
        }
        return derived
    }

    // 网络策略默认值：Tailnet / LAN 的 HTTP 可用，公网 HTTP 默认关闭。
    // ATS 仅负责允许 URLSession 发出用户明确配置的 HTTP 请求，真正的范围限制由 NetworkPolicy 执行。
    static var allowHTTPBackend: Bool {
        get { bool(forKey: Keys.allowHTTPBackend, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.allowHTTPBackend) }
    }

    static var allowTailnetHTTP: Bool {
        get { bool(forKey: Keys.allowTailnetHTTP, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.allowTailnetHTTP) }
    }

    static var allowLANHTTP: Bool {
        get { bool(forKey: Keys.allowLANHTTP, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.allowLANHTTP) }
    }

    static var allowPublicHTTP: Bool {
        get { bool(forKey: Keys.allowPublicHTTP, defaultValue: false) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.allowPublicHTTP) }
    }

    /// 用户自定义允许的 HTTP 主机。支持一行一个、逗号或空格分隔，也可以直接粘贴完整 URL。
    static var customHTTPHosts: String {
        get { UserDefaults.standard.string(forKey: Keys.customHTTPHosts) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.customHTTPHosts) }
    }

    /// 原子激活一个后端地址，并同步兼容旧版本所用的 Tail 布尔值。
    /// 所有真正的路由仍只读取 `backendURL`。
    static func activateBackendURL(_ value: String) {
        let normalized = normalizeBackendURL(value)
        let previous = backendURL
        if previous != normalized {
            if !previous.isEmpty && UserDefaults.standard.dictionary(forKey: "store.backend.publicURLs")?[previous] == nil {
                setBackendValue(publicSubscriptionURL, url: previous, key: "store.backend.publicURLs")
            }
            let nextPublic = publicShareURL(for: normalized)
            UserDefaults.standard.set(normalized, forKey: Keys.backendURL)
            publicSubscriptionURL = nextPublic
        } else {
            UserDefaults.standard.set(normalized, forKey: Keys.backendURL)
        }
        rememberBackendURL(normalized)
        synchronizeStoredTailscaleState(for: normalized)
    }

    static func backendMatchesTailAddress(_ backend: String) -> Bool {
        backendMatchesTailAddress(backend, ip: tailscaleIP, port: backendPort)
    }

    static func backendMatchesTailAddress(_ backend: String, ip: String, port: String) -> Bool {
        let normalized = normalizeBackendURL(backend)
        let httpAddress = tailBackendURL(ip: ip, port: port, scheme: "http")
        let httpsAddress = tailBackendURL(ip: ip, port: port, scheme: "https")
        guard !normalized.isEmpty, !httpAddress.isEmpty else { return false }
        return normalized == httpAddress || normalized == httpsAddress
    }

    static func tailBackendURL(ip: String, port: String, scheme: String = "http") -> String {
        let cleanIP = clean(ip)
        let cleanPort = clean(port)
        guard !cleanIP.isEmpty, !cleanPort.isEmpty else { return "" }
        return normalizeBackendURL("\(scheme)://\(cleanIP):\(cleanPort)")
    }

    /// 把地址加入管理列表。已有地址保持原来的排序位置。
    static func rememberBackendURL(_ value: String) {
        let normalized = normalizeBackendURL(value)
        guard isValidBackendURL(normalized) else { return }

        var values = backendURLs
        guard !values.contains(where: { backendURLComparisonKey($0) == backendURLComparisonKey(normalized) }) else {
            return
        }
        values.append(normalized)
        backendURLs = values
    }

    /// 统一用户输入：补全 HTTP scheme、去掉首尾空白和路径末尾斜线，并规范 scheme/host 大小写。
    static func normalizeBackendURL(_ value: String) -> String {
        var result = clean(value)
        guard !result.isEmpty else { return "" }

        if !result.lowercased().hasPrefix("http://") && !result.lowercased().hasPrefix("https://") {
            // 已明确填写其他协议时保留原值，交给校验逻辑给出错误；不能把 ftp:// 误改成 http://ftp://。
            if result.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil {
                return result
            }
            result = "http://" + result
        }

        guard var components = URLComponents(string: result) else { return result }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()

        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.percentEncodedPath = path
        return components.string ?? result
    }

    /// 后端地址是请求基址，因此允许自定义 path，但不接受 query、fragment 或账号密码。
    static func isValidBackendURL(_ value: String) -> Bool {
        let normalized = normalizeBackendURL(value)
        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              components.query == nil,
              components.fragment == nil,
              components.user == nil,
              components.password == nil else {
            return false
        }
        return true
    }

    private static func bool(forKey key: String, defaultValue: Bool) -> Bool {
        guard UserDefaults.standard.object(forKey: key) != nil else { return defaultValue }
        return UserDefaults.standard.bool(forKey: key)
    }

    private static func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func synchronizeStoredTailscaleState(for backend: String? = nil) {
        let activeBackend = backend ?? (UserDefaults.standard.string(forKey: Keys.backendURL) ?? "")
        UserDefaults.standard.set(backendMatchesTailAddress(activeBackend), forKey: Keys.useTailscale)
    }

    private static func normalizedBackendURLs(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let normalized = normalizeBackendURL(value)
            guard isValidBackendURL(normalized) else { return nil }
            let key = backendURLComparisonKey(normalized)
            guard seen.insert(key).inserted else { return nil }
            return normalized
        }
    }

    private static func backendURLComparisonKey(_ value: String) -> String {
        normalizeBackendURL(value)
    }
}
