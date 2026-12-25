import Foundation
import SwiftUI

enum StorePage: String, CaseIterable, Identifiable {
    case subscriptions = "订阅", shares = "分享", files = "文件", settings = "设置"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .subscriptions: return "link"
        case .shares: return "square.and.arrow.up"
        case .files: return "folder"
        case .settings: return "gearshape"
        }
    }
}

enum StoreKind: String, CaseIterable, Identifiable {
    case sub, collection, file, artifact

    var id: Self { self }

    var plural: String {
        switch self {
        case .sub: return "subs"
        case .collection: return "collections"
        case .file: return "files"
        case .artifact: return "artifacts"
        }
    }

    var title: String {
        switch self {
        case .sub: return "订阅"
        case .collection: return "组合"
        case .file: return "文件"
        case .artifact: return "同步"
        }
    }

    var symbol: String {
        switch self {
        case .sub: return "link"
        case .collection: return "square.stack"
        case .file: return "doc.text"
        case .artifact: return "arrow.triangle.2.circlepath"
        }
    }

    var shareType: String { self == .collection ? "col" : rawValue }
    var collectionPath: String { self == .file ? "/api/wholeFiles" : "/api/\(plural)" }

    func downloadPath(_ name: String) -> String {
        switch self {
        case .collection: return "/download/collection/\(NativeAPI.segment(name))"
        case .file: return "/api/file/\(NativeAPI.segment(name))"
        default: return "/download/\(NativeAPI.segment(name))"
        }
    }
}

struct StoreRecord: Identifiable {
    let data: [String: Any]
    let name: String
    let title: String
    let token: String
    let shareType: String
    let id: String

    init(data: [String: Any]) {
        self.data = data
        let name = data["name"] as? String ?? ""
        let label = data["displayName"] as? String ?? data["display-name"] as? String ?? ""
        let token = data["token"] as? String ?? ""
        let type = data["type"] as? String ?? "sub"
        let key = (data["id"] as? String) ?? (data["id"] as? NSNumber)?.stringValue ?? ""
        self.name = name
        title = label.isEmpty ? name : label
        self.token = token
        shareType = type
        id = [type, name, token, key].joined(separator: "\u{001F}")
    }
    var expiredAt: Date? {
        StoreDataCompatibility.shareDeadline(data)
    }
    var isPaused: Bool? { data["relayPaused"] as? Bool }
    var kind: StoreKind {
        switch shareType {
        case "col": return .collection
        case "file": return .file
        default: return .sub
        }
    }
}

struct StoreFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum NativeAPI {
    static func segment(_ value: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func url(base: String, path: String, query: [URLQueryItem] = []) -> URL? {
        guard !base.isEmpty, var parts = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty {
            parts.percentEncodedQueryItems = query.map {
                URLQueryItem(name: segment($0.name), value: $0.value.map(segment))
            }
        }
        return parts.url
    }

    static func request(base: String, _ path: String, method: String = "GET",
                        query: [URLQueryItem] = [], body: Any? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        guard let address = url(base: base, path: path, query: query) else {
            throw StoreFailure("请先在设置中填写后端地址。")
        }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout ?? StoreRequestPolicy.timeout(probe: false))
        request.httpMethod = method
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        try await StoreRequestGate.shared.waitForTurn()
        do {
            let result: Data = try await withCheckedThrowingContinuation { continuation in
                NetworkManager.shared.perform(request) { data, response, error in
                    if let error { continuation.resume(throwing: error); return }
                    guard let data, let response = response as? HTTPURLResponse else {
                        continuation.resume(throwing: StoreFailure("后端没有返回数据。"))
                        return
                    }
                    if !(200..<300).contains(response.statusCode) {
                        continuation.resume(throwing: StoreFailure(message(in: data) ?? "后端返回 HTTP \(response.statusCode)。"))
                    } else {
                        continuation.resume(returning: data)
                    }
                }
            }
            await StoreRequestGate.shared.finish()
            return result
        } catch {
            await StoreRequestGate.shared.finish()
            throw error
        }
    }

    static func message(in data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        return error["message"] as? String
    }

    static func json(base: String, _ path: String, method: String = "GET",
                     query: [URLQueryItem] = [], body: Any? = nil, timeout: TimeInterval? = nil) async throws -> Any? {
        let data = try await request(base: base, path, method: method, query: query, body: body, timeout: timeout)
        guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              envelope["status"] as? String == "success" else {
            throw StoreFailure(message(in: data) ?? "无法读取后端返回的数据。")
        }
        return envelope["data"]
    }
}

@MainActor
final class NativeSubStore: ObservableObject {
    @Published private(set) var backend = AppSettings.backendURL
    @Published private(set) var records: [StoreKind: [StoreRecord]] = [:]
    @Published private(set) var shares: [StoreRecord] = []
    @Published private(set) var loaded: Set<StorePage> = []
    @Published private(set) var busy: Set<StorePage> = []
    @Published private(set) var issues: [StorePage: String] = [:]
    @Published var notice: String?
    private var generation = UUID()

    func load(_ page: StorePage) async {
        guard page != .settings, !backend.isEmpty, !busy.contains(page) else { return }
        let snapshot = generation
        let base = backend
        busy.insert(page)
        defer { if snapshot == generation { busy.remove(page) } }
        do {
            switch page {
            case .subscriptions:
                async let subscriptions = list(.sub, base: base)
                async let collections = list(.collection, base: base)
                let result = try await (subscriptions, collections)
                guard snapshot == generation else { return }
                var updated = records
                updated[.sub] = result.0
                updated[.collection] = result.1
                records = updated
            case .shares:
                let result = try await NativeAPI.json(base: base, "/api/tokens")
                guard snapshot == generation else { return }
                shares = try rows(result)
            case .files:
                let result = try await list(.file, base: base)
                guard snapshot == generation else { return }
                records[.file] = result
            case .settings: break
            }
            if !loaded.contains(page) { loaded.insert(page) }
            if issues[page] != nil { issues[page] = nil }
        } catch {
            if snapshot == generation { issues[page] = error.localizedDescription }
        }
    }

    func reloadRecords() async {
        await load(.subscriptions)
        await load(.files)
        await load(.shares)
    }

    private func rows(_ result: Any?) throws -> [StoreRecord] {
        guard let values = result as? [[String: Any]] else { throw StoreFailure("后端列表格式无效。") }
        return values.map(StoreRecord.init).filter { !$0.name.isEmpty }
    }

    private func list(_ kind: StoreKind, base: String) async throws -> [StoreRecord] {
        try rows(await NativeAPI.json(base: base, kind.collectionPath))
    }

    func activateSavedBackend() {
        guard AppSettings.backendURL != backend else { return }
        generation = UUID()
        NetworkManager.shared.cancelAllRequests()
        records = [:]
        shares = []
        backendPrefix = nil
        issues = [:]
        loaded = []
        busy = []
        backend = AppSettings.backendURL
    }

    func recordDetail(_ route: StoreRecordRoute, base: String) async throws -> [String: Any] {
        guard let name = route.item?.name else { return [:] }
        let kind = route.kind == .file ? "wholeFile" : route.kind.rawValue
        let result = try await NativeAPI.json(base: base, "/api/\(kind)/\(NativeAPI.segment(name))")
        guard let data = result as? [String: Any], data["name"] as? String == name else {
            throw StoreFailure("后端没有返回完整记录。")
        }
        return data
    }

    func saveRecord(_ route: StoreRecordRoute, base: String, values: [String: Any]) async throws {
        guard base == backend else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
        let path = route.item.map { "/api/\(route.kind.rawValue)/\(NativeAPI.segment($0.name))" }
            ?? "/api/\(route.kind.plural)"
        let method = route.item == nil ? "POST" : "PATCH"
        _ = try await NativeAPI.json(base: base, path, method: method, body: values)
        // An in-flight list refresh may have fetched the record before the write.
        let page: StorePage = route.kind == .file ? .files : .subscriptions
        while busy.contains(page), base == backend {
            do { try await Task.sleep(nanoseconds: 100_000_000) }
            catch { return }
        }
        if base == backend { await load(page) }
    }

    func importRecord(_ data: Data, intoFiles: Bool, base: String) async throws {
        guard let values = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = values["name"] as? String, !name.isEmpty else {
            throw StoreFailure("请选择 Sub-Store 导出的单条 JSON 配置。")
        }
        let kind: StoreKind = intoFiles ? .file : values["subscriptions"] is [Any] ? .collection : .sub
        let hasFileType = ["file", "mihomoConfig", "mihomoProfile"].contains(values["type"] as? String ?? "")
        if intoFiles && (values["subscriptions"] != nil || values["subUserinfo"] != nil) || !intoFiles && hasFileType {
            throw StoreFailure("文件和订阅的配置类型不同。")
        }
        try await duplicate(values, kind: kind, base: base)
    }

    func duplicateRecord(_ item: StoreRecord, kind: StoreKind, base: String) async throws {
        let values = try await recordDetail(StoreRecordRoute(kind: kind, item: item), base: base)
        try await duplicate(values, kind: kind, base: base)
    }

    private func duplicate(_ values: [String: Any], kind: StoreKind, base: String) async throws {
        var copy = values
        let name = (values["name"] as? String ?? kind.title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { throw StoreFailure("配置名称无效。") }
        let suffix = "_" + String(Int(Date().timeIntervalSince1970 * 1000)) + "-" + UUID().uuidString.prefix(4)
        copy["name"] = name + suffix
        let display = values["displayName"] as? String ?? values["display-name"] as? String
        if let display, !display.isEmpty {
            copy["displayName"] = display + suffix
            copy["display-name"] = display + suffix
        }
        try await saveRecord(StoreRecordRoute(kind: kind), base: base, values: copy)
    }

    func rawRecord(_ item: StoreRecord, kind: StoreKind, base: String) async throws -> Data {
        let root = kind == .file ? "wholeFile" : kind.rawValue
        let bytes = try await NativeAPI.request(base: base, "/api/\(root)/\(NativeAPI.segment(item.name))",
                                                query: [.init(name: "raw", value: "1")])
        let object = try JSONSerialization.jsonObject(with: bytes)
        guard let data = object as? [String: Any] else { throw StoreFailure("原始配置格式无效。") }
        if data["status"] as? String == "success", let inner = data["data"] as? [String: Any] {
            return try JSONSerialization.data(withJSONObject: inner, options: [.prettyPrinted])
        }
        guard data["name"] is String else { throw StoreFailure("后端没有返回原始配置。") }
        return bytes
    }

    func removeShares(_ items: [StoreRecord], archive: Bool, base: String) async throws -> [String] {
        guard base == backend else { throw StoreFailure("连接已切换，请重新选择。") }
        var failed: [String] = []
        for item in items {
            guard backend == base else { failed.append(item.id); continue }
            do { try await deleteShare(item, base: base, mode: archive ? "archive" : "permanent") }
            catch { failed.append(item.id) }
        }
        if backend == base { await load(.shares) }
        return failed
    }

    func saveOrder(_ ordered: [StoreRecord], page: StorePage, kind: StoreKind, base: String) async throws {
        guard base == backend else { throw StoreFailure("连接已切换，请重新排序。") }
        let shareOrder = page == .shares
        let list = shareOrder ? "tokens" : kind.plural
        let latest = shareOrder ? shares : records[kind] ?? []
        guard Set(latest.map(\.id)) == Set(ordered.map(\.id)) else {
            throw StoreFailure("列表在排序期间发生变化，请取消并重新排序。")
        }
        let keys = ordered.map { shareOrder ? "\($0.shareType)-\($0.name)-\($0.token)" : $0.name }
        _ = try await NativeAPI.json(base: base, "/api/sort/\(list)", method: "POST", body: keys)
        guard backend == base else { return }
        let authoritative = Dictionary(latest.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let reordered = ordered.map { authoritative[$0.id] ?? $0 }
        if shareOrder { shares = reordered }
        else { records[kind] = reordered }
    }

    func remove(_ item: StoreRecord, kind: StoreKind, archive: Bool = false) async throws {
        _ = try await NativeAPI.json(base: backend, "/api/\(kind.rawValue)/\(NativeAPI.segment(item.name))",
                                     method: "DELETE", query: [.init(name: "mode", value: archive ? "archive" : "permanent")])
        await load(kind == .file ? .files : .subscriptions)
    }

    func createShare(kind: StoreKind, name: String, metadata: [String: Any],
                     requestedToken: String?, options: [String: Any], renewing item: StoreRecord?) async throws -> String {
        let base = backend
        let snapshot = generation
        let payload = metadata.merging([
            "type": kind.shareType, "name": name
        ]) { _, identity in identity }
        var request = payload
        if let requestedToken, !requestedToken.isEmpty { request["token"] = requestedToken }

        let query = [URLQueryItem(name: "type", value: kind.shareType), .init(name: "name", value: name)]
        var previous: StoreRecord?
        if item != nil || requestedToken != nil {
            let existing = try rows(await NativeAPI.json(base: base, "/api/tokens", query: query))
            guard snapshot == generation else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
            if let requestedToken,
               requestedToken != item?.token,
               existing.contains(where: { $0.token == requestedToken }) {
                throw StoreFailure("这条订阅已使用此 Token，请换一个。")
            }
            previous = existing.first { $0.token == item?.token }
        }
        let replacingInPlace = previous.map { requestedToken == $0.token } ?? false
        if let previous, replacingInPlace {
            // The backend requires replacing an existing token to renew it.
            // Omitting the deletion mode preserves its reserved relay.
            try await deleteShare(previous, base: base, mode: nil)
        }
        guard snapshot == generation else { throw StoreFailure("连接已切换，请重新打开编辑器。") }
        let token: String
        do {
            let result = try await NativeAPI.json(base: base, "/api/token", method: "POST", body: ["payload": request, "options": options])
            guard let saved = (result as? [String: Any])?["token"] as? String, !saved.isEmpty else {
                throw StoreFailure("后端没有返回分享令牌。")
            }
            token = saved
        } catch {
            if replacingInPlace {
                if snapshot == generation { await load(.shares) }
                throw StoreFailure("旧分享已撤下，恢复未确认。可以保留当前 Token 再点一次保存。\n\(error.localizedDescription)")
            }
            throw error
        }
        if let previous, token != previous.token {
            do {
                try await deleteShare(previous, base: base, mode: "permanent")
            } catch {
                await load(.shares)
                throw StoreFailure("新分享已建立，旧分享的撤销未确认。请在分享列表检查。")
            }
        }
        await load(.shares)
        return token
    }

    private func deleteShare(_ item: StoreRecord, base: String, mode: String?) async throws {
        var query = [URLQueryItem(name: "type", value: item.shareType), .init(name: "name", value: item.name)]
        if let mode { query.append(.init(name: "mode", value: mode)) }
        _ = try await NativeAPI.json(base: base, "/api/token/\(NativeAPI.segment(item.token))", method: "DELETE", query: query)
    }

    func removeShare(_ item: StoreRecord, archive: Bool = false) async throws {
        try await deleteShare(item, base: backend, mode: archive ? "archive" : "permanent")
        await load(.shares)
    }

    func togglePause(_ item: StoreRecord) async throws {
        let latest = shares.first { $0.id == item.id } ?? item
        guard let paused = latest.isPaused else { return }
        let base = backend
        let snapshot = generation
        _ = try await NativeAPI.json(base: base, "/api/token/pause", method: "POST",
                                     body: ["type": latest.shareType, "name": latest.name, "token": latest.token, "paused": !paused])
        while busy.contains(.shares), snapshot == generation {
            do { try await Task.sleep(nanoseconds: 100_000_000) }
            catch { return }
        }
        guard snapshot == generation else { return }
        if let index = shares.firstIndex(where: { $0.id == latest.id }) {
            var values = shares[index].data
            values["relayPaused"] = !paused
            shares[index] = StoreRecord(data: values)
        }
        await load(.shares)
    }

    func shareURL(kind: StoreKind, name: String, token: String, target: String? = nil,
                  options: [URLQueryItem] = []) -> URL? {
        let base = publicShareBase
        var query = [URLQueryItem(name: "token", value: token)]
        if let target { query.append(.init(name: "target", value: target)) }
        query.append(contentsOf: options)
        return NativeAPI.url(base: base, path: "/share/\(kind.shareType)/\(NativeAPI.segment(name))", query: query)
    }

    func downloadURL(_ item: StoreRecord, kind: StoreKind, publicAddress: Bool, target: String?,
                     options: [URLQueryItem] = []) -> URL? {
        let base = publicAddress ? publicShareBase : backend
        let query = (kind == .file ? [] : target.map { [URLQueryItem(name: "target", value: $0)] } ?? []) + options
        return NativeAPI.url(base: base, path: kind.downloadPath(item.name), query: query)
    }

    var publicShareBase: String {
        let override = AppSettings.publicShareURL(for: backend)
        if !override.isEmpty { return override }
        if let prefix = backendPrefix, !prefix.isEmpty, backend.hasSuffix(prefix) {
            return String(backend.dropLast(prefix.count))
        }
        return backend
    }

    @Published private var backendPrefix: String?

    func loadShareEnvironment() async {
        let base = backend
        guard !base.isEmpty,
              let env = (try? await NativeAPI.json(base: base, "/api/utils/env")) as? [String: Any],
              backend == base else { return }
        let meta = env["meta"] as? [String: Any]
        let node = meta?["node"] as? [String: Any]
        let vars = node?["env"] as? [String: Any]
        backendPrefix = vars?["SUB_STORE_FRONTEND_BACKEND_PATH"] as? String
    }
}
