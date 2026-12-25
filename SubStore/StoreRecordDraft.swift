import Foundation

struct StoreRecordRoute: Identifiable {
    let kind: StoreKind
    var item: StoreRecord?
    var mihomo = false
    var id: String { kind.rawValue + ":" + (item?.id ?? (mihomo ? "mihomo" : "new")) }
}

struct StoreRecordDraft {
    let kind: StoreKind
    var values: [String: Any]

    init(route: StoreRecordRoute, detail: [String: Any]? = nil) {
        kind = route.kind
        values = detail ?? route.item?.data ?? [:]
        values["displayName"] = values["displayName"] ?? values["display-name"]
        if kind == .file {
            values["type"] = values["type"] as? String == "mihomoProfile"
                ? "mihomoConfig" : values["type"] ?? (route.mihomo ? "mihomoConfig" : "file")
            values["sourceType"] = values["sourceType"] ?? "collection"
            values["mode"] = values["mode"] ?? "config"
        }
        if kind != .collection {
            values["source"] = values["source"] ?? (kind == .file ? "local" : "remote")
        } else {
            values["subscriptions"] = values["subscriptions"] ?? [String]()
            values["firstSubFlow"] = values["firstSubFlow"] ?? true
        }
    }

    var mihomo: Bool { values["type"] as? String == "mihomoConfig" }

    func payload(original: String?, preview: Bool = false, skipping: Set<UUID> = [],
                 rules: [StoreRule], quickRule: StoreRule?) throws -> [String: Any] {
        var result = values
        let name = (result["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != "..",
              !["UNTITLED", "UNTITLED-mihomoConfig", "UNTITLED-mihomoProfile"].contains(name) else {
            throw StoreFailure("请输入有效名称，名称不能包含斜线或使用保留字。")
        }
        result["name"] = name
        let display = (result["displayName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        result["displayName"] = display
        result["display-name"] = display
        for key in ["age-public-key", "iconFit"] {
            let value = (result[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            result[key] = value.isEmpty ? (original == nil ? nil : NSNull()) : value
        }
        let source = result[mihomo ? "sourceType" : "source"] as? String
        if source == "remote" {
            let links = (result["url"] as? String ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !links.isEmpty, links.allSatisfy(Self.validLink) else {
                throw StoreFailure("请填写有效的远程地址，每行一个。")
            }
            result["url"] = links.joined(separator: "\n")
        }
        if mihomo, source == "subscription" || source == "collection" {
            let sourceName = (result["sourceName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sourceName.isEmpty else { throw StoreFailure("请选择 Mihomo 配置的来源。") }
            result["sourceName"] = sourceName
        }

        for key in ["tag", "subscriptionTags"] {
            if key == "tag" || kind == .collection { result[key] = Self.labels(result[key]) }
        }
        let ignoreKey = kind == .file ? "ignoreFailedRemoteFile" : "ignoreFailedRemoteSub"
        if result[ignoreKey] as? String == "disabled" { result[ignoreKey] = false }
        result.removeValue(forKey: "_savedUA")

        let savedRules = rules.filter {
            !(kind == .file && !mihomo && $0.type == StoreRule.addProxies)
                && !(preview && skipping.contains($0.id))
        }
        result["process"] = ([quickRule].compactMap { $0 } + savedRules).map(\.values)
        return result
    }

    static func labels(_ raw: Any?) -> [String] {
        let input = raw as? [String] ?? (raw as? String ?? "")
            .split(whereSeparator: { ",，".contains($0) || $0.isNewline }).map(String.init)
        var seen: Set<String> = []
        return input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func validLink(_ value: String) -> Bool {
        if value.hasPrefix("/") { return value.count > 1 }
        guard let url = URLComponents(string: value), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host?.isEmpty == false
    }
}

struct StoreRule: Identifiable {
    static let quick = "Quick Setting Operator"
    static let addProxies = "Add Proxies From Subscription Operator"
    static let scripts = ["Script Filter", "Script Operator", "Response Transformer"]
    static let titles: [(String, String)] = [
        ("Flag Operator", "国旗"), ("Sort Operator", "节点排序"), ("Resolve Domain Operator", "域名解析"),
        ("Region Filter", "地区筛选"), ("Type Filter", "协议筛选"), ("Regex Filter", "正则筛选"),
        ("Regex Sort Operator", "正则排序"), ("Regex Delete Operator", "正则删除"),
        ("Regex Rename Operator", "正则重命名"), ("Handle Duplicate Operator", "处理重复节点"),
        ("Script Filter", "脚本筛选"), ("Script Operator", "脚本处理"),
        ("Response Transformer", "响应转换"), (addProxies, "从订阅添加节点")
    ]

    let id = UUID()
    var values: [String: Any]
    var type: String { values["type"] as? String ?? "" }
    var title: String { Self.titles.first { $0.0 == type }?.1 ?? type }
    var name: String { values["customName"] as? String ?? "" }
    var enabled: Bool { values["disabled"] as? Bool != true }

    init(values: [String: Any]) { self.values = values }

    init(type: String) {
        let args: Any
        switch type {
        case "Flag Operator": args = ["mode": "add", "tw": "cn"]
        case "Sort Operator": args = "asc"
        case "Resolve Domain Operator": args = ["provider": "Custom", "type": "IPv4", "cache": "enabled"]
        case "Type Filter", "Region Filter": args = ["keep": true, "value": [String]()] as [String: Any]
        case "Regex Filter": args = ["keep": true, "regex": [String]()] as [String: Any]
        case "Regex Sort Operator": args = ["order": "asc", "expressions": [String]()] as [String: Any]
        case "Regex Delete Operator", "Regex Rename Operator": args = [String]()
        case "Handle Duplicate Operator":
            args = ["action": "rename", "position": "back", "link": "-", "template": "0 1 2 3 4 5 6 7 8 9",
                    "field": ["name"]] as [String: Any]
        case Self.addProxies:
            args = ["sourceType": "subscription", "sourceName": "", "includeUnsupportedProxy": false,
                    "position": "replace"] as [String: Any]
        default: args = Self.scripts.contains(type) ? ["mode": "link", "content": ""] : [:]
        }
        values = ["id": id.uuidString, "type": type, "args": args]
    }

    func copyForImport() -> StoreRule {
        var record = StoreRule(values: values)
        record.values["id"] = record.id.uuidString
        return record
    }

    static func prettyJSON(_ value: Any) -> String {
        if let value = value as? String { return value }
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
