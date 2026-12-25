import SwiftUI

struct StoreIconFields: View {
    @Binding var url: String
    @Binding var color: Bool
    @Binding var fit: String
    @State private var showLibrary = false

    var body: some View {
        HStack(spacing: 10) {
            StoreIconThumbnail(address: url)
                .frame(width: 42, height: 42)
                .padding(.top, 19)
            StoreOutlineField(title: "图标 URL", hint: "", text: $url, keyboard: .URL)
        }
        Button { showLibrary = true } label: {
            Label("从图标库选择", systemImage: "square.grid.2x2")
                .frame(minHeight: 44)
        }
        Toggle("保留图标颜色", isOn: $color)
        StoreIconFitPicker(selection: $fit)
            .sheet(isPresented: $showLibrary) {
                StoreIconLibrary { url = $0 }
            }
    }
}

private struct StoreIconThumbnail: View {
    let address: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(StorePalette.accentFill)
            if let url = URL(string: address), ["http", "https"].contains(url.scheme ?? "") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() }
                    else { fallback }
                }.padding(4)
            } else { fallback }
        }.accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(systemName: "photo").font(.footnote).foregroundStyle(.secondary)
    }
}

struct StoreIconLibrary: View {
    struct Entry: Identifiable {
        let id: Int
        let name: String
        let address: String
    }

    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("store.icons.catalog") private var catalog = ""
    @AppStorage("store.icons.customURL") private var custom = ""
    @AppStorage("store.icons.listKey") private var customListKey = "icons"
    @AppStorage("store.icons.urlKey") private var customAddressKey = "url"
    @State private var icons: [Entry] = []
    @State private var title = ""
    @State private var search = ""
    @State private var requestID = UUID()
    @State private var loading = false
    @State private var failure: String?

    private var options: [(String, String)] {
        Self.catalogs.map { ($0.1, $0.0) } + [("custom", "自定义图标库")]
    }

    private var selected: Binding<String> {
        Binding(get: { catalog.isEmpty ? Self.catalogs[0].1 : catalog }, set: { catalog = $0; fetch() })
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection("来源") {
                    StoreChoicePicker(title: "图标库", options: options, selection: selected)
                    if selected.wrappedValue == "custom" {
                        StoreOutlineField(title: "图标库 JSON 地址", hint: "https://", text: $custom, keyboard: .URL)
                        DisclosureGroup("自定义 JSON 字段") {
                            StoreOutlineField(title: "图标列表字段", hint: "icons", text: $customListKey)
                            StoreOutlineField(title: "图片链接字段", hint: "url", text: $customAddressKey)
                        }
                    }
                    HStack {
                        Button("载入", action: fetch)
                        if selected.wrappedValue != Self.catalogs[0].1 {
                            Button("恢复默认") { catalog = ""; fetch() }
                        }
                    }
                    .buttonStyle(StoreGlassCapsuleButtonStyle())
                    if loading { StoreLoadingView("正在载入图标") }
                    if let failure { Text(failure).foregroundStyle(.secondary) }
                }
                if !icons.isEmpty {
                    StoreGlassSection(title.isEmpty ? "图标" : title) {
                        StoreOutlineField(title: "搜索图标", hint: "名称", text: $search)
                    }
                    iconGrid
                }
            }
            .navigationTitle("图标库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
            .task { if selected.wrappedValue != "custom" || !custom.isEmpty { fetch() } }
        }.navigationViewStyle(.stack)
    }

    private var iconGrid: some View {
        let visible = icons.filter { search.isEmpty || $0.name.localizedStandardContains(search) }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 12) {
            ForEach(visible) { icon in
                Button {
                    apply(icon.address)
                    dismiss()
                } label: {
                    VStack(spacing: 4) {
                        StoreIconThumbnail(address: icon.address).frame(width: 42, height: 42)
                        Text(icon.name).font(.caption).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func fetch() {
        let selection = selected.wrappedValue
        let customSource = selection == "custom"
        let address = customSource ? custom.trimmingCharacters(in: .whitespacesAndNewlines) : selection
        let listKey = customSource && !customListKey.isEmpty ? customListKey : "icons"
        let addressKey = customSource && !customAddressKey.isEmpty ? customAddressKey : "url"
        let id = UUID()
        requestID = id
        icons = []
        failure = nil
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else {
            loading = false
            failure = "请输入有效的图标库地址。"
            return
        }
        loading = true
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let catalog = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let items = catalog[listKey] as? [[String: Any]] else {
                    throw StoreFailure("无法读取图标库，请检查 JSON 字段。")
                }
                guard id == requestID else { return }
                title = catalog["name"] as? String ?? ""
                icons = items.enumerated().compactMap { index, item in
                    guard let name = item["name"] as? String, let url = item[addressKey] as? String,
                          !url.isEmpty else { return nil }
                    return Entry(id: index, name: name, address: url)
                }
                if icons.isEmpty { failure = "图标库为空。" }
            } catch {
                guard id == requestID else { return }
                failure = error.localizedDescription
            }
            if id == requestID { loading = false }
        }
    }

    private static let catalogs: [(String, String)] = [
        ("Koolson/QureColor", "https://raw.githubusercontent.com/Koolson/Qure/master/Other/QureColor.json"),
        ("xream/Qure Additions", "https://raw.githubusercontent.com/xream/Qure/refs/heads/master/xream/iconset.json"),
        ("Orz-3/mini", "https://raw.githubusercontent.com/Orz-3/mini/master/mini.json"),
        ("Orz-3/mini+", "https://raw.githubusercontent.com/Orz-3/mini/master/mini%2B.json"),
        ("Orz-3/miniColor", "https://raw.githubusercontent.com/Orz-3/mini/master/miniColor.json"),
        ("Orz-3/Color+", "https://raw.githubusercontent.com/Orz-3/mini/master/Color%2B.json"),
        ("Twoandz9/TheMagic-Icons", "https://raw.githubusercontent.com/Twoandz9/TheMagic-Icons/main/TheRaw.json"),
        ("cc63/ICON", "https://raw.githubusercontent.com/cc63/ICON/main/icons.json"),
        ("lige47/QuanX-icon-rule", "https://raw.githubusercontent.com/lige47/QuanX-icon-rule/main/ligeicon.json"),
        ("fmz200/wool_scripts", "https://raw.githubusercontent.com/fmz200/wool_scripts/main/icons/icons-all.json"),
        ("luestr/IconResource", "https://raw.githubusercontent.com/luestr/IconResource/main/KeLee_icon.json"),
        ("shindgew/WHATSINStash", "https://raw.githubusercontent.com/shindgew/WHATSINStash/refs/heads/main/icon/iconset.json"),
        ("xream/Unofficial theSVG(default)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/default.json"),
        ("xream/Unofficial theSVG(dark)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/dark.json"),
        ("xream/Unofficial theSVG(light)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/light.json"),
        ("xream/Unofficial theSVG(color)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/color.json"),
        ("xream/Unofficial theSVG(azure)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/azure.json"),
        ("xream/Unofficial theSVG(gcp)", "https://raw.githubusercontent.com/xream/unofficial-thesvg-iconset/refs/heads/release/gcp.json"),
    ]
}

struct StoreRecordIcon: View {
    let item: StoreRecord
    let kind: StoreKind
    let fallbackOnly: Bool
    @AppStorage("store.list.iconFit") private var globalFit = "contain"

    var body: some View {
        GeometryReader { geometry in
            if !fallbackOnly, let address = item.data["icon"] as? String, let url = URL(string: address),
               ["https", "http"].contains(url.scheme ?? "") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        let fit = item.data["iconFit"] as? String ?? globalFit
                        Group {
                            if fit == "none" { image }
                            else if fit == "fill" { image.resizable() }
                            else if fit == "cover" { image.resizable().scaledToFill() }
                            else { image.resizable().scaledToFit() }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .saturation(item.data["isIconColor"] as? Bool == false ? 0 : 1)
                    } else { fallback }
                }
            } else { fallback }
        }.clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(systemName: kind.symbol).font(.body.weight(.semibold)).foregroundStyle(StorePalette.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StorePalette.accentFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

