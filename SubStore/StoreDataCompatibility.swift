import Foundation

enum StoreDataCompatibility {
    static func text(_ value: Any?) -> String? {
        (value as? String) ?? (value as? NSNumber)?.stringValue
    }

    static func number(_ value: Any?) -> Double? {
        guard let number = text(value).flatMap(Double.init), number.isFinite else { return nil }
        return number
    }

    static func shareDeadline(_ data: [String: Any]) -> Date? {
        for key in ["exp", "expiresAt"] {
            if let timestamp = number(data[key]), timestamp > 0 {
                return Date(timeIntervalSince1970: timestamp >= 1e11 ? timestamp / 1000 : timestamp)
            }
        }
        return nil
    }

    static func legacyShareUsesDate(_ data: [String: Any]) -> Bool {
        if data["mode"] as? String == "datetime" { return true }
        guard (data["mode"] as? String ?? "").isEmpty,
              (text(data["expiresIn"]) ?? "").isEmpty,
              number(data["expiresValue"]) == nil else { return false }
        return (number(data["exp"]) ?? 0) > 0
    }

    static func shareHasDuration(_ data: [String: Any]) -> Bool {
        if let unit = text(data["expiresUnit"]), unit == "lifetime" { return false }
        return durationSeconds(data["expiresIn"]) != nil
            || (text(data["expiresUnit"])?.isEmpty == false && (number(data["expiresValue"]) ?? 0) > 0)
            || shareDeadline(data) != nil
    }

    static func durationSeconds(_ value: Any?) -> Double? {
        guard let raw = text(value)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        let numberPart = raw.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard let amount = Double(numberPart), amount > 0, amount.isFinite else { return nil }
        let unit = raw.dropFirst(numberPart.count).trimmingCharacters(in: .whitespaces)
        let scales: [(Set<String>, Double)] = [
            (["", "ms", "msec", "msecs", "millisecond", "milliseconds"], 0.001),
            (["s", "sec", "secs", "second", "seconds"], 1),
            (["m", "min", "mins", "minute", "minutes"], 60),
            (["h", "hr", "hrs", "hour", "hours"], 3600),
            (["d", "day", "days"], 86_400),
            (["w", "week", "weeks"], 604_800),
            (["y", "yr", "yrs", "year", "years"], 31_536_000)
        ]
        return scales.first { $0.0.contains(unit) }.map { amount * $0.1 }
    }

    static func scriptLink(_ text: String) -> (base: String, arguments: [String: Any], noCache: Bool, insecure: Bool) {
        let pieces = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "#")
        func decode(_ text: String) -> [String: Any] {
            if let data = (text.removingPercentEncoding ?? text).data(using: .utf8),
               let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return json }
            var values: [String: Any] = [:]
            for pair in text.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let name = parts.first, !name.isEmpty else { continue }
                let key = String(name).removingPercentEncoding ?? String(name)
                if parts.count == 1 || parts[1].isEmpty { values[key] = true }
                else {
                    let value = String(parts[1])
                    values[key] = value.removingPercentEncoding ?? value
                }
            }
            return values
        }
        var args = pieces.count > 1 ? decode(pieces[1]) : [:]
        var flags: [String: Any] = [:]
        if pieces.count > 2 {
            flags = decode(pieces[2])
        } else {
            for name in ["noCache", "insecure"] { flags[name] = args.removeValue(forKey: name) }
        }
        func isEnabled(_ value: Any?) -> Bool {
            if let value = value as? Bool { return value }
            if let value = value as? String { return !value.isEmpty }
            return false
        }
        return (pieces.first ?? "", args, isEnabled(flags["noCache"]), isEnabled(flags["insecure"]))
    }

    static func rule(_ data: Data, forFile: Bool, allowed: Set<String>) throws -> StoreRule {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = object["data"] as? [String: Any],
              let type = values["type"] as? String, allowed.contains(type) else {
            throw StoreFailure("找不到适用的处理规则。")
        }
        let source = object["source"] as? String
        guard forFile ? source == "file" : source == nil || ["sub", "subs", "collection"].contains(source ?? "") else {
            throw StoreFailure("文件和订阅的处理规则类型不同。")
        }
        return StoreRule(values: values).copyForImport()
    }
}
