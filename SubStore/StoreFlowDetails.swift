import SwiftUI

struct StoreFlowData {
    let plan: String?
    let site: URL?
    let expires: Date?
    let remainingDays: Int?
    let total: Double?
    let used: Double?
    let status: String?

    init(result: Any?) {
        let data = result as? [String: Any] ?? [:]
        let usage = data["usage"] as? [String: Any] ?? [:]
        plan = data["planName"] as? String
        if let url = (data["appUrl"] as? String).flatMap(URL.init(string:)),
           ["https", "http"].contains(url.scheme ?? ""), url.host != nil { site = url } else { site = nil }
        expires = StoreDataCompatibility.number(data["expires"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        remainingDays = (data["remainingDays"] as? NSNumber)?.intValue
        total = StoreDataCompatibility.number(data["total"])
        if let upload = StoreDataCompatibility.number(usage["upload"]),
           let download = StoreDataCompatibility.number(usage["download"]) { used = upload + download } else { used = nil }
        status = data.isEmpty ? "无流量信息" : nil
    }

    var progress: Double? {
        guard let total, let used, total > 0 else { return nil }
        return min(1, max(0, used / total))
    }

    static func bytes(_ value: Double) -> String {
        let safe = max(0, min(value, Double(Int64.max / 2)))
        return ByteCountFormatter.string(fromByteCount: Int64(safe), countStyle: .binary)
    }
}

actor StoreFlowCache {
    static let shared = StoreFlowCache()
    private var values: [String: (Date, StoreFlowData)] = [:]
    private var inFlight: [String: Task<StoreFlowData, Never>] = [:]
    private var active = 0

    func read(base: String, record: StoreRecord, refresh: Bool = false) async -> StoreFlowData? {
        let data = record.data
        let local = data["source"] as? String == "local"
        let merged = ["localFirst", "remoteFirst"].contains(data["mergeSources"] as? String ?? "")
        guard !base.isEmpty, data["noFlow"] as? Bool != true,
              !local || merged || (data["subUserinfo"] as? String)?.isEmpty == false else { return nil }
        let key = base + "\u{1F}" + record.name + "\u{1F}" + (data["url"] as? String ?? "")
            + "\u{1F}" + (data["subUserinfo"] as? String ?? "")
        if !refresh, let value = values[key], Date().timeIntervalSince(value.0) < 90 { return value.1 }
        if let task = inFlight[key] { return await task.value }
        while active >= 3 {
            do { try await Task.sleep(nanoseconds: 80_000_000) } catch { return nil }
            if let task = inFlight[key] { return await task.value }
            if let value = values[key], !refresh, Date().timeIntervalSince(value.0) < 90 { return value.1 }
        }
        active += 1
        defer { active -= 1; inFlight[key] = nil }
        let task = Task {
            let value = try? await NativeAPI.json(base: base, "/api/sub/flow/\(NativeAPI.segment(record.name))")
            return StoreFlowData(result: value)
        }
        inFlight[key] = task
        let result = await task.value
        values[key] = (Date(), result)
        if values.count > 300 { values = values.filter { Date().timeIntervalSince($0.value.0) < 90 } }
        return result
    }

    func clear() { values.removeAll() }
}

struct StoreFlowBadge: View {
    let record: StoreRecord
    let base: String
    let revision: Int
    @State private var flow: StoreFlowData?
    @State private var loading = false
    @AppStorage("store.list.flowStyle") private var progressStyle = "background"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if loading { StoreLoadingView("正在查询流量") }
            if let flow {
                if let status = flow.status { Text(status) }
                if let total = flow.total, let used = flow.used {
                    Text("已用 \(StoreFlowData.bytes(used)) · 剩余 \(StoreFlowData.bytes(total - used))")
                }
                if progressStyle != "hidden", let progress = flow.progress { ProgressView(value: progress) }
                if let plan = flow.plan, !plan.isEmpty { Text(plan) }
                if let expires = flow.expires { Text("到期 " + StoreDateText.string(expires)) }
                if let days = flow.remainingDays { Text("重置剩余 \(days) 天") }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .task(id: "\(base)|\(record.id)|\(revision)") {
            loading = flow == nil && record.data["noFlow"] as? Bool != true
            let value = await StoreFlowCache.shared.read(base: base, record: record, refresh: flow != nil)
            guard !Task.isCancelled else { return }
            flow = value
            loading = false
        }
    }
}
