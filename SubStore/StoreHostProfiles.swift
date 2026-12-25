import SwiftUI

struct StoreHostProfiles: View {
    @ObservedObject var model: NativeSubStore
    @AppStorage(StorePrivacy.settingsKey) private var redact = false
    @State private var profiles = AppSettings.backendURLs
    @State private var original: String?
    @State private var url = ""
    @State private var label = ""
    @State private var shareBase = ""
    @State private var issue: String?
    @State private var testing = false

    var body: some View {
        Group {
            StoreGlassSection("保存的后端") {
                if profiles.isEmpty { Text("暂无保存的后端").foregroundStyle(.secondary) }
                ForEach(profiles, id: \.self) { profile in
                    HStack {
                        VStack(alignment: .leading) {
                            let name = AppSettings.backendLabel(for: profile)
                            Text(redact || name.isEmpty ? "后端连接" : name)
                            Text(redact ? StorePrivacy.mask : profile)
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        if model.backend == profile {
                            Image(systemName: "checkmark.circle.fill").accessibilityLabel("使用中")
                        }
                        StoreGlassMenu {
                            Button("切换") { activate(profile) }
                            Button("编辑") { edit(profile) }
                            Button("复制地址") { StoreClipboard.copy(profile) }
                            Button("测试连接") { test(profile) }.disabled(testing)
                            Button("移除", role: .destructive) {
                                AppSettings.backendURLs = profiles.filter { $0 != profile }
                                profiles = AppSettings.backendURLs
                            }
                        } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                    }
                }
            }
            StoreGlassSection(original == nil ? "添加后端" : "编辑后端") {
                StoreOutlineField(title: "名称", hint: "选填", text: $label, masked: redact)
                StoreOutlineField(title: "后端地址", hint: "https://", text: $url, keyboard: .URL, masked: redact)
                StoreOutlineField(title: "公网分享地址", hint: "https://", text: $shareBase, keyboard: .URL, masked: redact)
                HStack {
                    Button("保存", action: save).buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                    Button("测试连接") { test(AppSettings.normalizeBackendURL(url)) }.buttonStyle(StoreGlassCapsuleButtonStyle()).disabled(testing)
                    if original != nil { Button("取消") { clear() }.buttonStyle(StoreGlassCapsuleButtonStyle()) }
                }
                if testing { StoreLoadingView("正在测试连接") }
                if let issue { Text(issue).foregroundStyle(.secondary) }
            }
        }
        .onChange(of: model.backend) { _ in profiles = AppSettings.backendURLs }
    }

    private func edit(_ profile: String) {
        original = profile
        url = profile
        label = AppSettings.backendLabel(for: profile)
        shareBase = AppSettings.publicShareURL(for: profile)
        issue = nil
    }

    private func clear() {
        original = nil
        url = ""
        label = ""
        shareBase = ""
        issue = nil
    }

    private func activate(_ profile: String) {
        let share = AppSettings.publicShareURL(for: profile)
        AppSettings.activateBackendURL(profile)
        AppSettings.setPublicShareURL(share, for: profile)
        model.activateSavedBackend()
        issue = "已切换后端。"
    }

    private func save() {
        let normalized = AppSettings.normalizeBackendURL(url)
        let share = AppSettings.normalizeBackendURL(shareBase)
        guard AppSettings.isValidBackendURL(normalized), share.isEmpty || AppSettings.isValidBackendURL(share) else {
            issue = "请填写有效的后端和公网地址。"
            return
        }
        if let original, original != normalized {
            AppSettings.backendURLs = profiles.map { $0 == original ? normalized : $0 }
        } else { AppSettings.rememberBackendURL(normalized) }
        AppSettings.setBackendLabel(label.trimmingCharacters(in: .whitespacesAndNewlines), for: normalized)
        AppSettings.setPublicShareURL(share, for: normalized)
        if original == model.backend || model.backend.isEmpty { activate(normalized) }
        profiles = AppSettings.backendURLs
        clear()
        issue = "已保存后端。"
    }

    private func test(_ profile: String) {
        guard AppSettings.isValidBackendURL(profile) else { issue = "请输入有效的后端地址。"; return }
        testing = true
        issue = nil
        Task {
            defer { testing = false }
            do {
                let info = try await NativeAPI.json(base: profile, "/api/utils/env", timeout: StoreRequestPolicy.timeout(probe: true)) as? [String: Any]
                issue = ["连接成功", info?["version"] as? String].compactMap { $0 }.joined(separator: " · ")
            } catch { issue = redact ? "连接测试失败。" : error.localizedDescription }
        }
    }
}

