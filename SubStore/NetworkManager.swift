import Foundation

struct NetworkPolicyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum NetworkPolicy {
    static func validate(url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            throw NetworkPolicyError(message: "后端 URL 无效")
        }

        if scheme == "https" { return }
        guard scheme == "http" else {
            throw NetworkPolicyError(message: "仅支持 HTTP 或 HTTPS 后端")
        }

        guard AppSettings.allowHTTPBackend else {
            throw NetworkPolicyError(message: "HTTP 后端已在高级网络设置中关闭")
        }

        let normalizedHost = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))

        if customHosts().contains(normalizedHost) { return }
        if isLoopback(normalizedHost) { return }
        if AppSettings.allowTailnetHTTP && isTailnet(normalizedHost) { return }
        if AppSettings.allowLANHTTP && isLAN(normalizedHost) { return }
        if AppSettings.allowPublicHTTP { return }

        throw NetworkPolicyError(
            message: "HTTP 地址 \(host) 未被当前网络策略允许。请到「高级网络设置」开启对应范围，或加入自定义允许地址。"
        )
    }

    private static func customHosts() -> Set<String> {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;，；"))
        let values = AppSettings.customHTTPHosts.components(separatedBy: separators).filter { !$0.isEmpty }
        var result = Set<String>()

        for raw in values {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let url = URL(string: trimmed), let host = url.host {
                result.insert(host.lowercased())
                continue
            }

            // 允许输入 host:port；这里只保存 host，端口继续由连接设置控制。
            if let url = URL(string: "http://\(trimmed)"), let host = url.host {
                result.insert(host.lowercased())
            } else {
                result.insert(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
            }
        }

        return result
    }

    private static func isLoopback(_ host: String) -> Bool {
        host == "localhost" || host == "::1" || ipv4(host).map { $0[0] == 127 } == true
    }

    private static func isTailnet(_ host: String) -> Bool {
        if host.hasSuffix(".ts.net") { return true }
        guard let octets = ipv4(host) else { return false }
        // Tailscale IPv4 space: 100.64.0.0/10 => 100.64.0.0 - 100.127.255.255
        return octets[0] == 100 && (64...127).contains(octets[1])
    }

    private static func isLAN(_ host: String) -> Bool {
        if host.hasSuffix(".local") || (!host.contains(".") && host != "localhost") { return true }

        let lower = host.lowercased()
        if lower.hasPrefix("fe80:") || lower.hasPrefix("fc") || lower.hasPrefix("fd") { return true }

        guard let octets = ipv4(host) else { return false }
        if octets[0] == 10 { return true }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        if octets[0] == 169 && octets[1] == 254 { return true }
        return false
    }

    private static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard let value = Int(part), (0...255).contains(value) else { return nil }
            values.append(value)
        }
        return values
    }
}

final class NetworkManager {
    static let shared = NetworkManager()
    private let readSession: URLSession
    private let writeSession: URLSession
    private let taskLock = NSLock()
    private var activeTasks: [UUID: URLSessionDataTask] = [:]

    private init() {
        let readConfig = URLSessionConfiguration.ephemeral
        readConfig.timeoutIntervalForRequest = 30
        readConfig.timeoutIntervalForResource = 60
        readConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        readConfig.waitsForConnectivity = true
        readSession = URLSession(configuration: readConfig)

        let writeConfig = URLSessionConfiguration.ephemeral
        writeConfig.timeoutIntervalForRequest = 30
        writeConfig.timeoutIntervalForResource = 60
        writeConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Never queue a mutation for later delivery to a backend the user may
        // have switched away from while connectivity was unavailable.
        writeConfig.waitsForConnectivity = false
        writeSession = URLSession(configuration: writeConfig)
    }

    @discardableResult
    func perform(
        _ request: URLRequest,
        completion: @escaping (Data?, URLResponse?, Error?) -> Void
    ) -> URLSessionDataTask? {
        guard let url = request.url else {
            completion(nil, nil, NetworkPolicyError(message: "请求 URL 无效"))
            return nil
        }

        do {
            try NetworkPolicy.validate(url: url)
        } catch {
            completion(nil, nil, error)
            return nil
        }

        let requestID = UUID()
        let method = request.httpMethod?.uppercased() ?? "GET"
        let session = (method == "GET" || method == "HEAD") ? readSession : writeSession
        taskLock.lock()
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            self?.removeTask(requestID)
            completion(data, response, error)
        }
        activeTasks[requestID] = task
        taskLock.unlock()
        task.resume()
        return task
    }

    /// 切换后端时取消所有进行中的请求，避免旧后端的响应写回当前界面。
    func cancelAllRequests() {
        taskLock.lock()
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        taskLock.unlock()
        for task in tasks {
            task.cancel()
        }
    }

    private func removeTask(_ requestID: UUID) {
        taskLock.lock()
        activeTasks.removeValue(forKey: requestID)
        taskLock.unlock()
    }
}
