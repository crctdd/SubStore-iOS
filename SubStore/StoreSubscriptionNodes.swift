import Network
import Security
import SwiftUI

struct StoreSubscriptionNodes: View {
    struct Route: Identifiable {
        let item: StoreRecord
        let kind: StoreKind
        let backend: String
        let masked: Bool

        var id: String { kind.rawValue + item.id }
    }

    let route: Route
    @Environment(\.dismiss) private var dismiss
    @State private var nodes: [StoreDraftPreview.Node]?
    @State private var selected: StoreDraftPreview.Node?
    @State private var issue: String?
    @State private var query = ""
    @State private var reload = UUID()

    var body: some View {
        NavigationView {
            StoreGlassForm {
                if let nodes {
                    if nodes.isEmpty {
                        StoreGlassSection { Text("此条目没有节点。").foregroundStyle(.secondary) }
                    } else {
                        StoreGlassSection {
                            StoreOutlineField(title: "搜索节点", hint: "节点名称、协议或地址", text: $query)
                        }
                        let visible = nodes.filter {
                            query.isEmpty || $0.name.localizedStandardContains(query)
                                || $0.type.localizedStandardContains(query) || $0.address.localizedStandardContains(query)
                        }
                        if visible.isEmpty {
                            StoreGlassSection { Text("没有匹配的节点。").foregroundStyle(.secondary) }
                        }
                        ForEach(visible) { node in
                            StoreSubscriptionNodeRow(node: node) { selected = node }
                        }
                    }
                } else if let issue {
                    StoreGlassSection {
                        Text(issue).foregroundStyle(.secondary)
                        Button("重试") { reload = UUID() }
                    }
                } else {
                    StoreGlassSection { StoreLoadingView("正在加载节点") }
                }
            }
            .navigationTitle(route.masked ? "节点列表" : route.item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { reload = UUID() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("重新加载节点").disabled(nodes == nil)
                }
            }
            .sheet(item: $selected) {
                StoreNodeDetails(title: $0.name, record: $0.raw, backend: route.backend)
            }
            .task(id: reload) { await load() }
        }
        .navigationViewStyle(.stack)
    }

    private func load() async {
        nodes = nil
        issue = nil
        do {
            let bytes = try await NativeAPI.request(base: route.backend, route.kind.downloadPath(route.item.name),
                                                    query: [.init(name: "target", value: "JSON")])
            try Task.checkCancellation()
            let value = try JSONSerialization.jsonObject(with: bytes)
            guard let rows = value as? [[String: Any]] else {
                throw StoreFailure("后端没有返回 JSON 节点列表。")
            }
            nodes = StoreDraftPreview.nodes(rows)
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}

private struct StoreSubscriptionNodeRow: View {
    let node: StoreDraftPreview.Node
    let showDetails: () -> Void
    @State private var testing = false
    @State private var result: StoreNodeProbe.Result?

    var body: some View {
        StoreGlassSection {
            Button(action: showDetails) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(node.name).fontWeight(.semibold)
                        Text([node.type, node.address].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack {
                Button("测试连通性") {
                    result = nil
                    testing = true
                }
                .buttonStyle(StoreGlassCapsuleButtonStyle())
                .disabled(testing)
                Spacer()
                if testing {
                    ProgressView().accessibilityLabel("测试中")
                } else if let result {
                    Text(result.label).font(.footnote).foregroundStyle(result.color)
                }
            }
        }
        .task(id: testing) {
            guard testing else { return }
            let measured = await StoreNodeProbe.test(node.raw)
            if !Task.isCancelled { result = measured }
            testing = false
        }
    }
}

enum StoreNodeProbe {
    enum Transport { case tcp, quic, shadowsocks(StoreShadowsocksProbe) }

    enum Result: Equatable {
        case reachable(Int), unavailable, timeout, unsupported

        var label: String {
            switch self {
            case .reachable(let milliseconds): return "可达 · \(milliseconds) ms"
            case .unavailable: return "连接失败"
            case .timeout: return "测试超时"
            case .unsupported: return "此节点暂不支持此测试"
            }
        }

        var color: Color {
            switch self {
            case .reachable: return .green
            case .unavailable, .timeout: return .red
            case .unsupported: return .secondary
            }
        }
    }

    static func transport(for node: [String: Any]) -> Transport? {
        let type = (node["type"] as? String ?? "").lowercased()
        let network = (node["network"] as? String ?? "").lowercased()
        if ["hysteria", "hysteria2", "hy", "hy2", "tuic"].contains(type) || network == "quic" {
            return (node["obfs"] as? String ?? "").isEmpty ? .quic : nil
        }
        if type == "ss", node["udp"] as? Bool == true || network == "udp",
           let probe = StoreShadowsocksProbe(node) {
            return .shadowsocks(probe)
        }
        if ["wireguard", "wg", "masque", "mieru"].contains(type) || network == "udp" {
            return nil
        }
        return .tcp
    }

    static func test(_ node: [String: Any]) async -> Result {
        guard let transport = transport(for: node), let address = node["server"] as? String,
              !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let number = StoreDataCompatibility.text(node["port"]).flatMap(UInt16.init), number > 0,
              let port = NWEndpoint.Port(rawValue: number) else { return .unsupported }
        let host = NWEndpoint.Host(address.trimmingCharacters(in: CharacterSet(charactersIn: "[]")))
        let parameters: NWParameters
        var dns: StoreShadowsocksProbe?
        switch transport {
        case .tcp:
            parameters = .tcp
        case .shadowsocks(let probe):
            dns = probe
            parameters = .udp
        case .quic:
            let alpn = node["alpn"] as? [String] ?? (node["alpn"] as? String).map { [$0] } ?? []
            let options = NWProtocolQUIC.Options(alpn: alpn.isEmpty ? ["h3"] : alpn)
            let sni = node["sni"] as? String ?? node["servername"] as? String
            if let sni, !sni.isEmpty {
                sec_protocol_options_set_tls_server_name(options.securityProtocolOptions, sni)
            }
            if node["skip-cert-verify"] as? Bool == true {
                sec_protocol_options_set_verify_block(options.securityProtocolOptions, { _, _, done in
                    done(true)
                }, .global())
            }
            parameters = NWParameters(quic: options)
        }
        let connection = NWConnection(host: host, port: port, using: parameters)
        let (events, continuation) = AsyncStream<Result>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let start = DispatchTime.now().uptimeNanoseconds
        let udpRequest = dns
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let udpRequest {
                    udpRequest.send(on: connection) { success in
                        continuation.yield(success ? elapsedSince(start) : .unavailable)
                    }
                } else {
                    continuation.yield(elapsedSince(start))
                }
            case .failed: continuation.yield(.unavailable)
            case .waiting(let error):
                if case .posix(.ECONNREFUSED) = error { continuation.yield(.unavailable) }
            default: break
            }
        }
        let deadline = Task {
            do { try await Task.sleep(nanoseconds: UInt64(StoreRequestPolicy.timeout(probe: true) * 1_000_000_000)) }
            catch { return }
            continuation.yield(.timeout)
        }
        defer {
            deadline.cancel()
            continuation.finish()
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        connection.start(queue: .global(qos: .userInitiated))
        for await result in events { return result }
        return .unavailable
    }

    private static func elapsedSince(_ start: UInt64) -> Result {
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return .reachable(Int(elapsed.rounded()))
    }
}
