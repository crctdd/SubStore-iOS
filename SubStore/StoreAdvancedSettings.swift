import SwiftUI
import UniformTypeIdentifiers

struct StoreAdvancedSettings: View {
    private enum Panel: String, CaseIterable { case backup = "备份", server = "后端", client = "前端", profiles = "后端列表" }
    private enum Confirmation: String, Identifiable {
        case upload = "上传云端备份", download = "从云端恢复", restore = "导入本地备份"
        case serverReset = "清空后端数据", clientReset = "重置前端设置", cache = "刷新后端缓存"
        var id: Self { self }
    }
    private struct Setting: Identifiable {
        let id: String
        let title: String
        var hint = "留空使用默认值"
        var keyboard: UIKeyboardType = .default
    }

    @ObservedObject var model: NativeSubStore
    @Environment(\.dismiss) private var dismiss
    @State private var panel = Panel.backup
    @State private var settings: [String: Any] = [:]
    @State private var saved: [String: Any] = [:]
    @State private var environment: [String: Any] = [:]
    @State private var status: String?
    @State private var issue: String?
    @State private var busy = false
    @State private var loaded = false
    @State private var confirmation: Confirmation?
    @State private var importPresented = false
    @State private var pendingBackup: String?
    @State private var exporting = false
    @State private var exportDocument: StoreDocument?
    @State private var downloadTokenStrategy = "keep"
    @State private var rememberStrategy = false
    @State private var age = false

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreCapsulePicker(Panel.allCases, selection: $panel) { $0.rawValue }
                if let status { StoreGlassSection { Text(status).foregroundStyle(.secondary) } }
                if let issue { StoreGlassSection { Text(issue).foregroundStyle(.red) } }
                if busy { StoreLoadingView("正在处理设置") }
                switch panel {
                case .backup: backup
                case .server: server
                case .client: client
                case .profiles: StoreHostProfiles(model: model).disabled(busy)
                }
            }
            .navigationTitle("高级设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .primaryAction) {
                    Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新设置").disabled(busy)
                }
            }
            .task(id: model.backend) { await load() }
            .refreshable { await load() }
            .fileImporter(isPresented: $importPresented, allowedContentTypes: [.json, .plainText, .data]) { result in
                do {
                    let contents = try StoreDocument.read(result.get())
                    guard let text = String(data: contents, encoding: .utf8),
                          let data = try JSONSerialization.jsonObject(with: contents) as? [String: Any],
                          data["settings"] is [String: Any] else { throw StoreFailure("请选择完整的 Sub-Store JSON 备份。") }
                    pendingBackup = text
                    confirmation = .restore
                } catch { issue = error.localizedDescription }
            }
            .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json,
                          defaultFilename: "sub-store-backup.json") {
                if case .failure(let error) = $0 { issue = error.localizedDescription }
            }
            .sheet(isPresented: $age) {
                StoreAgeHelper(base: model.backend, applySecretKey: { settings["age-secret-key"] = $0 }) { _ in }
            }
            .storeGlassDialog(confirmation?.rawValue ?? "", isPresented: Binding(
                get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
            ), titleVisibility: .visible) {
                if let action = confirmation {
                    Button(action.rawValue, role: action == .upload || action == .cache ? nil : .destructive) {
                        execute(action)
                    }
                }
                Button("取消", role: .cancel) { pendingBackup = nil }
            } message: {
                if confirmation == .serverReset {
                    Text("会清空当前后端的订阅、组合、文件、分享和设置。请先导出备份。")
                } else if confirmation == .restore || confirmation == .download {
                    Text("会用备份更新当前后端的数据。")
                } else if confirmation == .upload {
                    Text("使用已保存的令牌和编码方式上传当前后端数据。")
                } else if confirmation == .clientReset {
                    Text("清除这台设备保存的外观、网络与本机偏好。")
                }
            }
        }.navigationViewStyle(.stack).interactiveDismissDisabled(busy)
    }

    private var backup: some View {
        Group {
            StoreGlassSection("手动备份") {
                Button("导出完整备份") { perform {
                    let data = try await NativeAPI.request(base: model.backend, "/api/storage")
                    guard (try JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                        throw StoreFailure("后端没有返回有效的备份。")
                    }
                    exportDocument = StoreDocument(data)
                    exporting = true
                } }
                Button("导入备份") { importPresented = true }
            }.disabled(busy || model.backend.isEmpty)
            StoreGlassSection("GitHub Gist / GitLab Snippet") {
                StoreChoicePicker(title: "同步平台", options: [("", "GitHub Gist"), ("gitlab", "GitLab Snippet")],
                                  selection: binding("syncPlatform"))
                StoreOutlineField(title: "用户名", hint: "GitHub 或 GitLab 用户名", text: binding("githubUser"))
                secret("访问令牌", key: "gistToken")
                StoreChoicePicker(title: "上传编码", options: [("base64", "Base64"), ("plaintext", "明文"), ("age", "AGE 加密")],
                                  selection: binding("gistUpload", "base64"))
                StoreChoicePicker(title: "恢复时的令牌", options: [("ask", "每次询问"), ("overwrite", "使用备份中的令牌"), ("keep", "保留当前令牌")],
                                  selection: binding("gistDownloadTokenStrategy", "ask"))
                if binding("gistUpload", "base64").wrappedValue == "age" || !(settings["age-secret-key"] as? String ?? "").isEmpty {
                    secret("AGE 私钥", key: "age-secret-key")
                    Button("AGE 密钥工具") { age = true }.buttonStyle(StoreGlassCapsuleButtonStyle())
                }
                ForEach(Self.cloudFields) { input($0) }
                Button("保存云端配置") {
                    let ageMode = binding("gistUpload", "base64").wrappedValue == "age"
                    save(Self.cloudKeys.filter { ageMode || $0 != "age-secret-key" })
                }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                if let updated = StoreDataCompatibility.number(saved["syncTime"]), updated > 0 {
                    Text("上次备份 " + StoreDateText.string(Date(timeIntervalSince1970: updated > 1e12 ? updated / 1000 : updated))).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("上传备份") { prepareCloud(.upload) }
                    Button("从云端恢复") { prepareCloud(.download) }
                }.buttonStyle(StoreGlassCapsuleButtonStyle())
                if binding("gistDownloadTokenStrategy", "ask").wrappedValue == "ask" {
                    StoreChoicePicker(title: "本次恢复", options: [("keep", "保留当前令牌"), ("overwrite", "使用备份中的令牌")],
                                      selection: $downloadTokenStrategy)
                    Toggle("记住此选择", isOn: $rememberStrategy)
                }
            }.disabled(busy || !loaded)
        }
    }

    private var server: some View {
        Group {
            StoreGlassSection("服务信息") {
                Text([environment["backend"], environment["version"]].compactMap { $0 as? String }.joined(separator: " · "))
                StoreFieldHelp(title: "Sub-Store", detail: "后端版本从当前连接读取。",
                               link: URL(string: "https://github.com/sub-store-org/Sub-Store"))
            }
            StoreGlassSection("请求设置") {
                ForEach(Self.requestFields) { input($0) }
                Button("保存请求设置") { save(Self.requestFields.map(\.id)) }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
            }.disabled(busy || !loaded)
            StoreGlassSection("缓存与日志") {
                ForEach(Self.cacheFields) { input($0) }
                Button("保存缓存设置") { save(Self.cacheFields.map(\.id)) }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                Button("刷新后端缓存") { confirmation = .cache }
            }.disabled(busy || !loaded)
            StoreGlassSection("服务策略") {
                StoreChoicePicker(title: "新建条目插入位置", options: [("top", "顶部"), ("bottom", "底部")],
                                  selection: appearanceText("createItemPosition", "bottom"))
                Toggle("无效分享返回占位节点", isOn: appearanceFlag("invalidShareFakeNode"))
                Button("保存服务策略") { saveAppearance() }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                Button("清空后端数据", role: .destructive) { confirmation = .serverReset }
            }.disabled(busy || !loaded)
        }
    }

    private var client: some View {
        Group {
            StoreClientPreferences()
            StoreGlassSection("外观同步") {
                Button("从后端载入外观") {
                    StoreClientPreferences.apply(saved["appearanceSetting"] as? [String: Any] ?? [:])
                    status = "已载入后端外观。"
                }
                Button("将当前外观保存到后端") {
                    saveAppearance(extra: StoreClientPreferences.snapshot())
                }
            }.disabled(!loaded || busy)
            StoreGlassSection("本机维护") {
                Button("重置前端设置", role: .destructive) { confirmation = .clientReset }
                Link("官方文档与更新", destination: URL(string: "https://github.com/sub-store-org/Sub-Store-Front-End")!)
            }
        }
    }

    private func input(_ field: Setting) -> some View {
        StoreOutlineField(title: field.title, hint: field.hint, text: binding(field.id), keyboard: field.keyboard)
    }

    private func secret(_ title: String, key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            SecureField("选填", text: binding(key)).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(12).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func binding(_ key: String, _ fallback: String = "") -> Binding<String> {
        Binding(get: { StoreDataCompatibility.text(settings[key]) ?? fallback }, set: { settings[key] = $0 })
    }

    private func setAppearance(_ key: String, _ value: Any) {
        var appearance = settings["appearanceSetting"] as? [String: Any] ?? [:]
        appearance[key] = value
        settings["appearanceSetting"] = appearance
    }

    private func appearanceFlag(_ key: String) -> Binding<Bool> {
        Binding(get: { (settings["appearanceSetting"] as? [String: Any])?[key] as? Bool ?? false },
                set: { setAppearance(key, $0) })
    }

    private func appearanceText(_ key: String, _ fallback: String) -> Binding<String> {
        Binding(get: { (settings["appearanceSetting"] as? [String: Any])?[key] as? String ?? fallback },
                set: { setAppearance(key, $0) })
    }

    private func cloudDefault(_ key: String) -> String {
        key == "gistUpload" ? "base64" : key == "gistDownloadTokenStrategy" ? "ask" : ""
    }

    private func prepareCloud(_ action: Confirmation) {
        let changed = Self.cloudKeys.contains {
            binding($0, cloudDefault($0)).wrappedValue != (StoreDataCompatibility.text(saved[$0]) ?? cloudDefault($0))
        }
        guard !changed else { issue = "请先保存云端配置。"; return }
        confirmation = action
    }

    private func load() async {
        guard !busy else { return }
        let base = model.backend
        guard !base.isEmpty else {
            settings = [:]
            saved = [:]
            environment = [:]
            loaded = false
            return
        }
        busy = true
        defer { busy = false }
        do {
            async let info = try? NativeAPI.json(base: base, "/api/utils/env") as? [String: Any]
            let result = try await NativeAPI.json(base: base, "/api/settings")
            guard let values = result as? [String: Any] else { throw StoreFailure("后端没有返回设置。") }
            let env = await info
            guard base == model.backend else { return }
            settings = values
            saved = values
            environment = env ?? [:]
            issue = nil
            loaded = true
        } catch { if base == model.backend { issue = error.localizedDescription; loaded = false } }
    }

    private func save(_ keys: [String]) {
        let payload = Dictionary(uniqueKeysWithValues: keys.map { ($0, binding($0, cloudDefault($0)).wrappedValue) })
        perform {
            _ = try await NativeAPI.json(base: model.backend, "/api/settings", method: "PATCH", body: payload)
            for (key, value) in payload { saved[key] = value }
            status = "设置已保存。"
        }
    }

    private func saveAppearance(extra: [String: Any] = [:]) {
        let previous = saved["appearanceSetting"] as? [String: Any] ?? [:]
        var appearance = previous.merging(extra) { _, new in new }
        let values = settings["appearanceSetting"] as? [String: Any] ?? [:]
        for key in ["createItemPosition", "invalidShareFakeNode"] {
            if let value = values[key] { appearance[key] = value }
        }
        perform {
            _ = try await NativeAPI.json(base: model.backend, "/api/settings", method: "PATCH", body: ["appearanceSetting": appearance])
            saved["appearanceSetting"] = appearance
            settings["appearanceSetting"] = appearance
            status = "服务策略已保存。"
        }
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        issue = nil
        status = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch { issue = error.localizedDescription }
        }
    }

    private func execute(_ action: Confirmation) {
        let base = model.backend
        let backup = pendingBackup
        pendingBackup = nil
        perform {
            switch action {
            case .upload:
                _ = try await NativeAPI.json(base: base, "/api/utils/backup", query: [
                    .init(name: "action", value: "upload"), .init(name: "encode", value: saved["gistUpload"] as? String ?? "base64")
                ])
                status = "已上传备份。"
            case .download:
                let savedStrategy = saved["gistDownloadTokenStrategy"] as? String ?? "ask"
                let selected = savedStrategy == "ask" ? downloadTokenStrategy : savedStrategy
                let strategy = selected == "overwrite" ? selected : "keep"
                if rememberStrategy && savedStrategy == "ask" {
                    _ = try await NativeAPI.json(base: base, "/api/settings", method: "PATCH",
                                                 body: ["gistDownloadTokenStrategy": strategy])
                }
                let keys = strategy == "keep" ? "settings.gistDownloadTokenStrategy,settings.gistToken" : "settings.gistDownloadTokenStrategy"
                _ = try await NativeAPI.json(base: base, "/api/utils/backup", query: [
                    .init(name: "action", value: "download"), .init(name: "tokenStrategy", value: strategy), .init(name: "keep", value: keys)
                ])
                await restored()
            case .restore:
                guard let backup else { throw StoreFailure("未选择有效备份。") }
                _ = try await NativeAPI.json(base: base, "/api/storage", method: "POST", body: ["content": backup])
                await restored()
            case .serverReset:
                _ = try await NativeAPI.json(base: base, "/api/storage", method: "POST",
                                             body: ["content": #"{"settings":{"istabBar2":false,"istabBar3":false}}"#])
                await restored(message: "后端数据已清空。")
            case .clientReset:
                StoreClientPreferences.reset()
                await StoreFlowCache.shared.clear()
                status = "前端偏好已重置。"
            case .cache:
                _ = try await NativeAPI.json(base: base, "/api/utils/refresh")
                await StoreFlowCache.shared.clear()
                status = "后端缓存已刷新。"
            }
        }
    }

    private func restored(message: String = "已恢复备份。") async {
        await StoreFlowCache.shared.clear()
        await model.reloadRecords()
        if let result = (try? await NativeAPI.json(base: model.backend, "/api/settings")) as? [String: Any] {
            settings = result
            saved = result
        }
        status = message
    }

    private static let cloudFields: [Setting] = [
        .init(id: "githubApiUrl", title: "GitHub API 地址", hint: "https://api.github.com", keyboard: .URL),
        .init(id: "githubApiTimeout", title: "GitHub API 超时"), .init(id: "artifactSyncBatchSize", title: "同步任务批大小"),
        .init(id: "githubProxy", title: "GitHub 加速代理", keyboard: .URL), .init(id: "githubProxyRegex", title: "GitHub 代理匹配正则")
    ]
    private static let cloudKeys = ["syncPlatform", "githubUser", "gistToken", "gistUpload", "gistDownloadTokenStrategy", "age-secret-key"]
        + cloudFields.map(\.id)
    private static let requestFields: [Setting] = [
        .init(id: "defaultProxy", title: "默认代理"), .init(id: "defaultUserAgent", title: "默认 User-Agent"),
        .init(id: "defaultFlowUserAgent", title: "流量查询 User-Agent"), .init(id: "defaultTimeout", title: "后端请求超时"),
        .init(id: "githubApiTimeout", title: "GitHub API 超时"), .init(id: "backendRequestConcurrency", title: "后端请求并发"),
        .init(id: "backendRequestConcurrencyWaitTime", title: "后端并发等待时间")
    ]
    private static let cacheFields: [Setting] = [
        .init(id: "cacheThreshold", title: "缓存阈值"), .init(id: "resourceCacheTtl", title: "资源缓存时长"),
        .init(id: "headersCacheTtl", title: "响应头缓存时长"), .init(id: "scriptCacheTtl", title: "脚本缓存时长"),
        .init(id: "logsMaxCount", title: "最大日志条数", keyboard: .numberPad)
    ]
}
