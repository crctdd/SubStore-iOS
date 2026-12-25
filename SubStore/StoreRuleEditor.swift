import SwiftUI
import CoreFoundation

struct StoreRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NativeSubStore
    let save: (StoreRule, Bool) -> Void
    @State private var rule: StoreRule
    @State private var previewEnabled: Bool
    @State private var json: String?
    @State private var jsonEditor = false
    @State private var issue: String?
    @State private var expression = ""
    @State private var replacement = ""
    @State private var scriptOptions: String
    @State private var noCache: Bool
    @State private var insecure: Bool
    @State private var originalScriptOptions: String
    @State private var originalNoCache: Bool
    @State private var originalInsecure: Bool
    @State private var showParameters = false
    @State private var alternateScriptContent = ""

    init(rule: StoreRule, previewEnabled: Bool, model: NativeSubStore, save: @escaping (StoreRule, Bool) -> Void) {
        self.model = model
        self.save = save
        _rule = State(initialValue: rule)
        _previewEnabled = State(initialValue: previewEnabled)
        let args = rule.values["args"] as? [String: Any] ?? [:]
        let link = StoreDataCompatibility.scriptLink(args["content"] as? String ?? "")
        let local = args["mode"] as? String == "script"
        let options = StoreRule.prettyJSON(local ? args["arguments"] ?? [:] : args["arguments"] ?? link.arguments)
        _scriptOptions = State(initialValue: options)
        _originalScriptOptions = State(initialValue: options)
        _noCache = State(initialValue: !local && link.noCache)
        _insecure = State(initialValue: !local && link.insecure)
        _originalNoCache = State(initialValue: !local && link.noCache)
        _originalInsecure = State(initialValue: !local && link.insecure)
    }

    var body: some View {
        StoreGlassForm {
            StoreGlassSection("规则设置") {
                StoreOutlineField(title: "自定义名称", hint: rule.title, text: title)
                Toggle("启用规则", isOn: Binding(get: { rule.enabled }, set: { rule.values["disabled"] = !$0 }))
                Toggle("在预览中使用", isOn: $previewEnabled)
            }
            StoreGlassSection(rule.title) { controls }
            StoreGlassSection {
                Button {
                    json = jsonText(rule.values["args"] ?? NSNull())
                    jsonEditor = true
                } label: { Label("编辑原始参数", systemImage: "curlybraces") }
                if let issue { Text(issue).foregroundStyle(.red) }
            }
        }
        .navigationTitle(rule.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("应用", action: apply) }
        .sheet(isPresented: $jsonEditor) {
            NavigationView {
                StoreGlassForm {
                    StoreGlassSection("规则参数") {
                        StoreTextArea("JSON", text: Binding(get: { json ?? "" }, set: { json = $0 }),
                                      minHeight: 240, monospaced: true)
                        if let issue { Text(issue).foregroundStyle(.red) }
                    }
                }
                .navigationTitle("编辑参数")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { jsonEditor = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("应用") {
                            do {
                                rule.values["args"] = try parseJSON(json ?? "")
                                issue = nil
                                jsonEditor = false
                                let args = rule.values["args"] as? [String: Any] ?? [:]
                                if StoreRule.scripts.contains(rule.type) {
                                    let link = StoreDataCompatibility.scriptLink(args["content"] as? String ?? "")
                                    let local = args["mode"] as? String == "script"
                                    scriptOptions = jsonText(local ? args["arguments"] ?? [:] : args["arguments"] ?? link.arguments)
                                    originalScriptOptions = scriptOptions
                                    noCache = !local && link.noCache
                                    insecure = !local && link.insecure
                                    originalNoCache = noCache
                                    originalInsecure = insecure
                                }
                            } catch { issue = "请输入有效的 JSON。" }
                        }
                    }
                }
            }.navigationViewStyle(.stack)
        }
    }

    @ViewBuilder private var controls: some View {
        switch rule.type {
        case "Flag Operator":
            pick("动作", "mode", [("add", "添加"), ("remove", "移除")], initial: "add")
            pick("台湾旗帜样式", "tw", [("cn", "CN"), ("ws", "WS"), ("tw", "TW")], initial: "cn")
        case "Sort Operator":
            StoreChoicePicker(title: "排序", options: Self.orders + [("random", "随机")], selection: Binding(
                get: { rule.values["args"] as? String ?? "asc" }, set: { rule.values["args"] = $0 }))
        case "Resolve Domain Operator":
            pick("DNS 服务", "provider", ["Google", "IP-API", "Cloudflare", "Ali", "Tencent", "Custom"].map { ($0, $0) }, initial: "Custom")
            pick("解析类型", "type", [("IPv4", "IPv4"), ("IPv6", "IPv6")], initial: "IPv4")
            input("自定义 DNS 地址", "url", keyboard: .URL)
            input("EDNS IP", "edns")
            input("DNS 并发数", "dnsConcurrency", keyboard: .numberPad)
            input("总并发数", "concurrency", keyboard: .numberPad)
            input("超时（毫秒）", "timeout", keyboard: .numberPad)
            pick("过滤结果", "filter", [("disabled", "无需过滤"), ("removeFailed", "移除失败节点"),
                                      ("IPOnly", "仅 IP"), ("IPv4Only", "仅 IPv4"), ("IPv6Only", "仅 IPv6")], initial: "disabled")
            pick("缓存", "cache", Self.onOff, initial: "enabled")
            input("缓存时长", "cacheTtl", keyboard: .numberPad)
            pick("跳过证书验证", "tlsSkipCertVerify", Self.onOff, initial: "disabled")
        case "Region Filter", "Type Filter":
            Toggle("保留选中的节点", isOn: bool("keep", initial: true))
            let options = rule.type == "Region Filter" ? Self.regions : Self.protocols
            ForEach(options, id: \.self) { value in
                Toggle(value, isOn: Binding(get: { strings("value").wrappedValue.contains(value) }, set: { include in
                    let existing = strings("value").wrappedValue
                    strings("value").wrappedValue = include ? existing + [value] : existing.filter { $0 != value }
                }))
            }
        case "Regex Filter":
            Toggle("保留匹配节点", isOn: bool("keep", initial: true))
            regexLines(key: "regex")
        case "Regex Sort Operator":
            pick("排序方向", "order", Self.orders, initial: "asc")
            regexLines(key: "expressions")
        case "Regex Delete Operator":
            regexLines(key: nil)
        case "Regex Rename Operator":
            regexReplacement
        case "Handle Duplicate Operator":
            pick("操作", "action", [("rename", "重命名"), ("delete", "删除")], initial: "rename")
            StoreOutlineField(title: "判断重复的字段", hint: "name, server, port", text: Binding(
                get: { strings("field").wrappedValue.joined(separator: ", ") },
                set: { strings("field").wrappedValue = StoreRecordDraft.labels($0) }))
            if text("action", initial: "rename").wrappedValue == "rename" {
                pick("编号位置", "position", [("front", "名称前"), ("back", "名称后")], initial: "back")
                input("编号模板", "template")
                input("连接符", "link")
            }
        case StoreRule.addProxies:
            pick("来源类型", "sourceType", [("subscription", "订阅"), ("collection", "组合")], initial: "subscription")
            input("来源名称", "sourceName")
            StoreGlassMenu("选择来源") {
                let kind: StoreKind = text("sourceType", initial: "subscription").wrappedValue == "collection" ? .collection : .sub
                ForEach(model.records[kind] ?? []) { item in
                    Button(item.title) { set("sourceName", item.name) }
                }
            }
            Toggle("包含目标不支持的节点", isOn: bool("includeUnsupportedProxy"))
            pick("插入位置", "position", [("replace", "替换"), ("front", "顶部"), ("back", "底部")], initial: "replace")
        case let type where StoreRule.scripts.contains(type):
            script
        default:
            Text("此规则可通过原始参数编辑。").foregroundStyle(.secondary)
        }
    }

    private var script: some View {
        let content = text("content")
        let local = text("mode", initial: "link").wrappedValue == "script"
        return Group {
            StoreChoicePicker(title: "脚本来源", options: [("link", "链接"), ("script", "本地脚本")], selection: Binding(
                get: { text("mode", initial: "link").wrappedValue },
                set: { mode in
                    guard mode != text("mode", initial: "link").wrappedValue else { return }
                    let previous = text("content").wrappedValue
                    set("mode", mode)
                    set("content", alternateScriptContent)
                    alternateScriptContent = previous
                }
            ))
            if local {
                StoreCodeEditor(title: "脚本内容", code: content, language: text("editorLanguage"))
            } else {
                StoreTextArea("脚本链接", text: content, minHeight: 74)
                Toggle("不使用缓存", isOn: $noCache)
                Toggle("允许不安全的 HTTPS", isOn: $insecure)
            }
            Button { showParameters = true } label: { Label("编辑脚本参数", systemImage: "list.bullet.rectangle") }
                .sheet(isPresented: $showParameters) {
                    StoreScriptParameters(json: $scriptOptions)
                }
            DisclosureGroup("原始参数 JSON") {
                StoreTextArea("脚本参数", text: $scriptOptions, minHeight: 94, monospaced: true)
            }
        }
    }

    private var regexReplacement: some View {
        let pairs = rule.values["args"] as? [[String: String]] ?? []
        return Group {
            ForEach(Array(pairs.enumerated()), id: \.offset) { entry in
                let index = entry.offset
                StoreOutlineField(title: "表达式 \(index + 1)", hint: "正则表达式", text: replacementField(index, "expr"))
                StoreOutlineField(title: "替换为", hint: "可留空", text: replacementField(index, "now"))
                StoreGlassMenu("调整第 \(index + 1) 条") {
                    Button("上移") { moveExpression(index, by: -1) }.disabled(index == 0)
                    Button("下移") { moveExpression(index, by: 1) }.disabled(index == pairs.count - 1)
                    Button("删除", role: .destructive) {
                        var items = pairs
                        items.remove(at: index)
                        rule.values["args"] = items
                    }
                }
                Divider()
            }
            StoreOutlineField(title: "新表达式", hint: "正则表达式", text: $expression)
            StoreOutlineField(title: "替换为", hint: "可留空", text: $replacement)
            Button("添加替换规则") {
                rule.values["args"] = pairs + [["expr": expression, "now": replacement]]
                expression = ""
                replacement = ""
            }.disabled(expression.isEmpty)
        }
    }

    private func replacementField(_ index: Int, _ key: String) -> Binding<String> {
        Binding(get: {
            let data = rule.values["args"] as? [[String: String]] ?? []
            return data.indices.contains(index) ? data[index][key] ?? "" : ""
        }, set: { value in
            var data = rule.values["args"] as? [[String: String]] ?? []
            guard data.indices.contains(index) else { return }
            data[index][key] = value
            rule.values["args"] = data
        })
    }

    private func moveExpression(_ index: Int, by amount: Int) {
        var data = rule.values["args"] as? [[String: String]] ?? []
        guard data.indices.contains(index), data.indices.contains(index + amount) else { return }
        data.swapAt(index, index + amount)
        rule.values["args"] = data
    }

    private func regexLines(key: String?) -> some View {
        StoreTextArea("正则表达式（每行一个，按输入顺序执行）", text: Binding(get: {
            (key.flatMap { args[$0] as? [String] } ?? rule.values["args"] as? [String] ?? []).joined(separator: "\n")
        }, set: { value in
            let lines = value.components(separatedBy: "\n")
            if let key { set(key, lines) } else { rule.values["args"] = lines }
        }), minHeight: 150, monospaced: true)
    }

    private var title: Binding<String> {
        Binding(get: { rule.name }, set: { rule.values["customName"] = $0 })
    }

    private var args: [String: Any] { rule.values["args"] as? [String: Any] ?? [:] }

    private func set(_ key: String, _ value: Any) {
        var data = args
        if rule.type == "Regex Sort Operator", let old = rule.values["args"] as? [String] {
            data["expressions"] = old
        }
        if (rule.type == "Region Filter" || rule.type == "Type Filter"), let old = rule.values["args"] as? [String] {
            data["value"] = old
        }
        data[key] = value
        rule.values["args"] = data
    }

    private func text(_ key: String, initial: String = "") -> Binding<String> {
        Binding(get: {
            args[key] as? String ?? (args[key] as? NSNumber)?.stringValue ?? initial
        }, set: { set(key, $0) })
    }

    private func bool(_ key: String, initial: Bool = false) -> Binding<Bool> {
        Binding(get: { args[key] as? Bool ?? initial }, set: { set(key, $0) })
    }

    private func strings(_ key: String) -> Binding<[String]> {
        Binding(get: { args[key] as? [String] ?? rule.values["args"] as? [String] ?? [] },
                set: { set(key, $0) })
    }

    private func input(_ title: String, _ key: String, keyboard: UIKeyboardType = .default) -> some View {
        StoreOutlineField(title: title, hint: "选填", text: text(key), keyboard: keyboard)
    }

    private func pick(_ title: String, _ key: String, _ options: [(String, String)], initial: String = "") -> some View {
        StoreChoicePicker(title: title, options: options, selection: text(key, initial: initial))
    }

    private func jsonText(_ value: Any) -> String {
        let encoded = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .sortedKeys])
        return encoded.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    private func parseJSON(_ value: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(value.utf8), options: [.fragmentsAllowed])
    }

    private func apply() {
        if StoreRule.scripts.contains(rule.type) {
            guard let parameters = (try? parseJSON(scriptOptions)) as? [String: Any] else {
                issue = "脚本参数必须是 JSON 对象。"
                return
            }
            let changedArguments = scriptOptions != originalScriptOptions
            let changedFlags = noCache != originalNoCache || insecure != originalInsecure
            if text("mode", initial: "link").wrappedValue == "link", changedArguments || changedFlags {
                let link = text("content").wrappedValue
                let pieces = link.components(separatedBy: "#")
                let suffixes = pieces.dropFirst().filter { !$0.isEmpty }
                let existingFlags = suffixes.flatMap { $0.components(separatedBy: "&") }
                let onlyFlags = Set(["noCache", "insecure"])
                let flags = [noCache ? "noCache" : nil, insecure ? "insecure" : nil].compactMap { $0 }
                let params = parameters.sorted { $0.key < $1.key }.map { key, value in
                    let name = NativeAPI.segment(key)
                    if let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue {
                        return name
                    }
                    return name + "=" + NativeAPI.segment(value is NSNull ? "" : StoreRule.prettyJSON(value))
                }
                var finalLink = pieces.first ?? ""
                let arguments = changedArguments ? params : existingFlags.filter { !onlyFlags.contains($0) }
                if !arguments.isEmpty { finalLink += "#" + arguments.joined(separator: "&") }
                if !flags.isEmpty { finalLink += "#" + flags.joined(separator: "&") }
                set("content", finalLink)
            }
            if changedArguments { set("arguments", parameters) }
        }
        if rule.type == "Regex Filter" { set("regex", strings("regex").wrappedValue.filter { !$0.isEmpty }) }
        if rule.type == "Regex Sort Operator" { set("expressions", strings("expressions").wrappedValue.filter { !$0.isEmpty }) }
        if rule.type == "Regex Delete Operator" {
            rule.values["args"] = (rule.values["args"] as? [String] ?? []).filter { !$0.isEmpty }
        }
        save(rule, previewEnabled)
        dismiss()
    }

    private static let orders = [("asc", "升序"), ("desc", "降序")]
    private static let onOff = [("enabled", "开启"), ("disabled", "关闭")]
    private static let regions = ["HK", "TW", "SG", "JP", "UK", "US", "DE", "KR"]
    private static let protocols = ["ss", "ssr", "vmess", "vless", "trojan", "http", "h2-connect", "socks5", "snell",
                                    "tuic", "hysteria", "hysteria2", "juicity", "mieru", "sudoku", "masque", "shadowquic",
                                    "naive", "anytls", "trusttunnel", "openvpn", "gost-relay", "zerotier", "tailscale",
                                    "wireguard", "ssh", "external", "direct"]
}

struct StoreQuickOptions: View {
    @Binding var rule: StoreRule?

    var body: some View {
        VStack(spacing: 0) {
            option("过滤无效节点", "useless")
            option("UDP 转发", "udp")
            option("跳过证书验证", "scert")
            option("TCP Fast Open", "tfo")
            option("VMess AEAD", "vmess aead")
            option("连接复用", "reuse")
            option("ECN", "ecn")
            option("阻止 QUIC", "block-quic", extra: [("auto", "自动"), ("on", "开启"), ("off", "关闭")])
            option("IP 版本", "ip-version", extra: [("dual", "双栈"), ("v4-only", "仅 IPv4"), ("v6-only", "仅 IPv6"),
                                                    ("prefer-v4", "优先 IPv4"), ("prefer-v6", "优先 IPv6")])
        }
    }

    private func option(_ title: String, _ key: String, extra: [(String, String)] = []) -> some View {
        let standard = [("ENABLED", "开启"), ("DISABLED", "关闭")]
        let options = key == "useless" ? [("DISABLED", "关闭"), ("ENABLED", "开启")]
            : [("DEFAULT", "跟随默认")] + (extra.isEmpty ? standard : extra)
        return VStack(spacing: 0) {
            // 第一项上方的分隔线由外层卡片画
            if key != "useless" { Divider().padding(.leading, 16) }
            StoreChoicePicker(title: title, options: options, selection: Binding(get: {
            let args = rule?.values["args"] as? [String: String] ?? [:]
            return args[key] ?? options[0].0
        }, set: { value in
            var item = rule ?? StoreRule(values: ["type": StoreRule.quick])
            var args = item.values["args"] as? [String: Any] ?? [:]
            args[key] = value
            item.values["args"] = args
            rule = item
        }))
            .padding(.horizontal, 16)
        }
    }
}

private struct StoreScriptParameters: View {
    private struct Parameter: Identifiable {
        let id = UUID()
        var key: String
        var value: String
        var flag: Bool
        var preservesJSON: Bool
    }

    @Binding var json: String
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [Parameter] = []
    @State private var issue: String?

    var body: some View {
        NavigationView {
            StoreGlassForm {
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                ForEach($entries) { $item in
                    StoreGlassSection {
                        StoreOutlineField(title: "键", hint: "参数名", text: $item.key)
                        Toggle("只传键名", isOn: $item.flag)
                        if !item.flag {
                            StoreOutlineField(title: "值", hint: "参数值", text: $item.value)
                            Toggle("按 JSON 解释值", isOn: $item.preservesJSON)
                        }
                        Button("删除参数", role: .destructive) { entries.removeAll { $0.id == item.id } }.buttonStyle(StoreGlassCapsuleButtonStyle())
                    }
                }
                Button("添加参数") { entries.append(Parameter(key: "", value: "", flag: false, preservesJSON: false)) }
                    .buttonStyle(StoreGlassCapsuleButtonStyle())
            }
            .navigationTitle("脚本参数")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("应用", action: apply) }
            }
            .task {
                guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
                    issue = "请先修正原始 JSON。"
                    return
                }
                entries = object.sorted { $0.key < $1.key }.map { name, value in
                    let isFlag = (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
                    return Parameter(key: name, value: isFlag ? "" : StoreRule.prettyJSON(value),
                                     flag: isFlag, preservesJSON: !(value is String) && !isFlag)
                }
            }
        }.navigationViewStyle(.stack)
    }

    private func apply() {
        var result: [String: Any] = [:]
        for entry in entries {
            let key = entry.key.filter { !$0.isWhitespace }
            guard !key.isEmpty, result[key] == nil else {
                issue = "键名不能为空或重复。"
                return
            }
            if entry.flag { result[key] = true }
            else if entry.preservesJSON {
                guard let data = try? JSONSerialization.jsonObject(with: Data(entry.value.utf8), options: [.fragmentsAllowed]) else {
                    issue = "参数 \(key) 的值不是有效 JSON。"
                    return
                }
                result[key] = data
            } else { result[key] = entry.value }
        }
        json = StoreRule.prettyJSON(result)
        dismiss()
    }
}


