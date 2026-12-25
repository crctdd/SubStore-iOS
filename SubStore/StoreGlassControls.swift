import SwiftUI

struct StoreSearchResult: Identifiable {
    let record: StoreRecord
    let kind: StoreKind
    let isShare: Bool

    var id: String { (isShare ? "share" : kind.rawValue) + record.id }
}

struct StoreSearchOverlay: View {
    @ObservedObject var model: NativeSubStore
    let maskList: Bool
    let dismiss: () -> Void
    let open: (StoreSearchResult) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private var results: [StoreSearchResult] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let items = [StoreKind.sub, .collection, .file].flatMap { kind in
            (model.records[kind] ?? []).map { StoreSearchResult(record: $0, kind: kind, isShare: false) }
        } + model.shares.map { StoreSearchResult(record: $0, kind: $0.kind, isShare: true) }
        return items.filter {
            $0.record.title.localizedStandardContains(text)
                || $0.record.name.localizedStandardContains(text)
                || ($0.record.data["remark"] as? String ?? "").localizedStandardContains(text)
                || ($0.record.data["tag"] as? [String] ?? []).contains { $0.localizedStandardContains(text) }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("搜索 SubStore", text: $query)
                        .focused($focused).submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                        }.buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }
                .padding(.leading, 16).padding(.trailing, query.isEmpty ? 12 : 0)
                .frame(minHeight: 50)
                .modifier(StoreGlass(shape: Capsule()))
                Button("取消") { focused = false; dismiss() }
                    .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                    .frame(minWidth: 50, minHeight: 44)
                    .modifier(StoreGlass(shape: Capsule()))
            }
            ScrollView {
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if results.isEmpty {
                        Text("没有匹配结果").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(24)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { result in
                                Button {
                                    focused = false
                                    open(result)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: result.isShare ? StorePage.shares.symbol : result.kind.symbol)
                                            .foregroundStyle(StorePalette.accent)
                                            .frame(width: 36, height: 36)
                                            .background(StorePalette.accentFill, in: Circle())
                                            .accessibilityHidden(true)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(maskList && (result.kind != .file || result.isShare) ? StorePrivacy.mask : result.record.title).font(.body.weight(.semibold))
                                            Text(result.isShare ? "分享" : result.kind.title)
                                                .font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 9)
                                    .frame(minHeight: 53).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                        .modifier(StoreGlass(shape: RoundedRectangle(cornerRadius: StorePalette.cardRadius, style: .continuous)))
                    }
                }
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if opaque {
                StorePalette.background.ignoresSafeArea()
            } else {
                Rectangle().fill(.ultraThickMaterial)
                    .overlay(StorePalette.backdrop.opacity(0.6))
                    .ignoresSafeArea()
            }
        }
        .task {
            await Task.yield()
            focused = true
        }
        .task {
            await withTaskGroup(of: Void.self) { group in
                for page in [StorePage.subscriptions, .shares, .files] where !model.loaded.contains(page) {
                    group.addTask { await model.load(page) }
                }
            }
        }
    }
}

struct StoreGlassForm<Header: View, Content: View>: View {
    let header: Header
    let content: Content

    init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.header = header()
        self.content = content()
    }

    init(@ViewBuilder content: () -> Content) where Header == EmptyView {
        self.init(header: { EmptyView() }, content: content)
    }

    var body: some View {
        _ = StorePalette.applySwitchTint
        return VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) { content }
                    .frame(maxWidth: 650)
                    .padding(18)
                    .frame(maxWidth: .infinity)
            }
        }
        .background(StoreBackdrop())
        .tint(StorePalette.accent)
    }
}

struct StoreGlassSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StorePanelSurface())
    }
}

struct StoreOutlineField: View {
    let title: String
    let hint: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var masked = false
    /// 写在输入框下面的简短说明；输入框里不放提示字。
    var note: String? = nil
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Group {
                if masked {
                    Text(StorePrivacy.mask).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField(hint, text: $text)
                        .focused($focused)
                        .keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
                .padding(.horizontal, 12)
                .frame(minHeight: 46)
                .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
                        focused ? StorePalette.accent : Color.primary.opacity(0.19), lineWidth: focused ? 1.5 : 1
                    ).allowsHitTesting(false)
                }
                .accessibilityLabel(title)
            if let note, !note.isEmpty { StoreFieldNote(note) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StoreCapsulePicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ options: [Option], selection: Binding<Option>, label: @escaping (Option) -> String) {
        self.options = options
        _selection = selection
        self.label = label
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.17)) { selection = option }
                } label: {
                    Text(label(option)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(selection == option ? StorePalette.accent : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selection == option ? StorePalette.accentFill : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(4)
        .modifier(StoreLightGlass(shape: Capsule()))
    }
}

struct StoreTextArea: View {
    let title: String
    @Binding var text: String
    var minHeight: CGFloat = 110
    var monospaced = false

    init(_ title: String, text: Binding<String>, minHeight: CGFloat = 110, monospaced: Bool = false) {
        self.title = title
        _text = text
        self.minHeight = minHeight
        self.monospaced = monospaced
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Group {
                if #available(iOS 16, *) {
                    editor.scrollContentBackground(.hidden)
                } else {
                    editor
                }
            }
            .frame(minHeight: minHeight)
            .padding(4)
            .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.15)).allowsHitTesting(false))
        }
    }

    private var editor: some View {
        TextEditor(text: $text)
            .font(monospaced ? .system(.body, design: .monospaced) : .body)
            .autocorrectionDisabled(monospaced)
            .textInputAutocapitalization(monospaced ? .never : .sentences)
            .accessibilityLabel(title)
    }
}

/// 左边标题、右边「当前值 + 上下箭头」的选择行。
/// 自己画 Menu，不用系统 .menu Picker（它有时不画箭头、也弹不出选项），保证每一行样式和选项一致。
/// 左边标题、右边「当前值 + 上下箭头」的选择行，点开是玻璃菜单（第 8、16 条）。
struct StoreChoicePicker: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            StoreMenuPicker(options: options, selection: $selection,
                            placeholder: selection.isEmpty ? (options.first?.1 ?? "") : selection)
                .accessibilityLabel(title)
        }
        .frame(minHeight: 44)
    }
}

struct StoreIconFitPicker: View {
    @Binding var selection: String

    var body: some View {
        StoreChoicePicker(title: "图标适配", options: [
            ("", "跟随设置"), ("contain", "完整显示"), ("cover", "裁切填满"),
            ("fill", "拉伸填满"), ("none", "原始尺寸"), ("scale-down", "只缩小")
        ], selection: $selection)
    }
}

struct StorePanelSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(StoreGlassSurface(shape: RoundedRectangle(cornerRadius: StorePalette.cardRadius, style: .continuous)))
    }
}

struct StoreAgeHelper: View {
    let base: String
    let usePublicKey: (String) -> Void
    let applySecretKey: ((String) -> Void)?

    init(base: String, applySecretKey: ((String) -> Void)? = nil, usePublicKey: @escaping (String) -> Void) {
        self.base = base
        self.usePublicKey = usePublicKey
        self.applySecretKey = applySecretKey
    }

    @Environment(\.dismiss) private var dismiss
    @State private var type = "x25519"
    @State private var identity = ""
    @State private var recipient = ""
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection("密钥对") {
                    StoreChoicePicker(title: "类型", options: [("x25519", "X25519"),
                                                                 ("mlkem768-x25519", "ML-KEM 768 + X25519")],
                                      selection: $type)
                    Button("生成密钥对") { run("/api/utils/age/key-pair", ["type": type]) }.buttonStyle(StoreGlassCapsuleButtonStyle()).disabled(busy)
                    SecureField("AGE 私钥", text: $identity)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !identity.isEmpty {
                        Button("复制私钥") { StoreClipboard.copy(identity) }.buttonStyle(StoreGlassCapsuleButtonStyle())
                        if let applySecretKey {
                            Button("使用私钥") { applySecretKey(identity); dismiss() }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                        }
                    }
                    Button("从私钥导出公钥") {
                        run("/api/utils/age/public-key", ["age-secret-key": identity])
                    }.buttonStyle(StoreGlassCapsuleButtonStyle()).disabled(identity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                    StoreOutlineField(title: "AGE 公钥", hint: "生成或粘贴公钥", text: $recipient)
                    if !recipient.isEmpty {
                        Button("复制公钥") { StoreClipboard.copy(recipient) }.buttonStyle(StoreGlassCapsuleButtonStyle())
                        Button("使用公钥") { usePublicKey(recipient); dismiss() }.buttonStyle(StoreGlassCapsuleButtonStyle(prominent: true))
                    }
                    if let issue { Text(issue).foregroundStyle(.red) }
                }
            }
            .navigationTitle("AGE 密钥工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { dismiss() } }
        }.navigationViewStyle(.stack)
    }

    private func run(_ path: String, _ body: [String: Any]) {
        guard !busy else { return }
        busy = true
        issue = nil
        Task {
            defer { busy = false }
            do {
                let result = try await NativeAPI.json(base: base, path, method: "POST", body: body)
                guard let data = result as? [String: Any], let key = data["age-public-key"] as? String else {
                    throw StoreFailure("后端没有返回公钥。")
                }
                recipient = key
                if let secret = data["age-secret-key"] as? String { identity = secret }
            } catch { issue = error.localizedDescription }
        }
    }
}


struct StoreLoadingView: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        VStack(alignment: .center, spacing: 9) {
            ProgressView().accessibilityHidden(true)
            Text(title).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

enum StoreEditorGrouping: String, CaseIterable {
    case editing = "仅编辑时分组", always = "始终分组", disabled = "关闭分组"
    static let key = "store.editor.grouping"

    func usesTabs(editing: Bool) -> Bool { self == .always || (self == .editing && editing) }
}

struct StoreEditorGroupingMenu: View {
    @AppStorage(StoreEditorGrouping.key) private var grouping = StoreEditorGrouping.editing
    var showsCurrent = false

    var body: some View {
        StoreGlassMenu {
            StoreMenuChoice(options: StoreEditorGrouping.allCases.map { ($0, $0.rawValue) }, selection: $grouping)
        } label: {
            if showsCurrent {
                HStack(alignment: .center, spacing: 6) {
                    Text(grouping.rawValue)
                    Image(systemName: "chevron.up.chevron.down")
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            } else {
                Image(systemName: "questionmark.circle").frame(width: 44, height: 44)
            }
        }
        .buttonStyle(.plain)
        .font(.body)
        .foregroundStyle(StorePalette.accent)
        .accessibilityLabel("编辑页分组")
        .accessibilityValue(grouping.rawValue)
    }
}

struct StoreEditorAction: View {
    let title: String
    let symbol: String
    let enabled: Bool
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(prominent ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(enabled ? StorePalette.accent : Color.secondary)
                .modifier(StoreLightGlass(shape: Capsule()))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct StoreTagField: View {
    let title: String
    let suggestions: [String]
    @Binding var value: String
    var iconLeading = false
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                if iconLeading { tagButton }
                StoreOutlineField(title: title, hint: "", text: $value)
                if !iconLeading { tagButton }
            }
            StoreFieldNote("多个标签用逗号隔开")
        }
        .sheet(isPresented: $open) {
            StoreTagPicker(title: title, suggestions: suggestions, initial: StoreRecordDraft.labels(value)) {
                value = $0.joined(separator: ", ")
            }
        }
    }

    private var tagButton: some View {
        Button { open = true } label: {
            Image(systemName: "tag").frame(width: 44, height: 46)
                .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.accessibilityLabel("选择\(title)")
    }
}

private struct StoreTagPicker: View {
    let title: String
    let save: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String]
    @State private var labels: [String]
    @State private var query = ""
    @State private var newTag = ""

    init(title: String, suggestions: [String], initial: [String], save: @escaping ([String]) -> Void) {
        self.title = title
        self.save = save
        _selected = State(initialValue: initial)
        _labels = State(initialValue: StoreRecordDraft.labels(initial + suggestions))
    }

    var body: some View {
        NavigationView {
            StoreGlassForm {
                StoreGlassSection {
                    StoreOutlineField(title: "搜索标签", hint: "名称", text: $query)
                    HStack(alignment: .bottom) {
                        StoreOutlineField(title: "新标签", hint: "输入名称", text: $newTag)
                        Button("添加", action: add).frame(minHeight: 46).disabled(StoreRecordDraft.labels(newTag).isEmpty)
                    }
                }
                StoreGlassSection("已选标签") {
                    if selected.isEmpty { Text("尚未选择标签").foregroundStyle(.secondary) }
                    ForEach(selected, id: \.self) { tag in
                        HStack {
                            Text(tag)
                            Spacer()
                            StoreGlassMenu {
                                Button("上移") { move(tag, by: -1) }.disabled(tag == selected.first)
                                Button("下移") { move(tag, by: 1) }.disabled(tag == selected.last)
                                Button("移除", role: .destructive) { selected.removeAll { $0 == tag } }
                            } label: { Image(systemName: "line.3.horizontal").frame(minWidth: 44, minHeight: 44) }
                        }
                    }
                }
                StoreGlassSection("所有标签") {
                    ForEach(labels.filter { query.isEmpty || $0.localizedStandardContains(query) }, id: \.self) { tag in
                        Toggle(tag, isOn: Binding(get: { selected.contains(tag) }, set: { choose in
                            if choose { selected.append(tag) } else { selected.removeAll { $0 == tag } }
                        }))
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { save(selected); dismiss() } }
            }
        }.navigationViewStyle(.stack)
    }

    private func add() {
        let additions = StoreRecordDraft.labels(newTag)
        labels = StoreRecordDraft.labels(labels + additions)
        selected = StoreRecordDraft.labels(selected + additions)
        newTag = ""
    }

    private func move(_ tag: String, by offset: Int) {
        guard let index = selected.firstIndex(of: tag), selected.indices.contains(index + offset) else { return }
        selected.swapAt(index, index + offset)
    }
}

/// 以前是「xx说明」按钮 + 弹窗；现在直接把说明写在字段下面。
struct StoreFieldHelp: View {
    let title: String
    let detail: String
    var link: URL? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            StoreFieldNote(detail)
            if let link { Link("查看文档", destination: link).font(.footnote).frame(minHeight: 32) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 字段下方的一行灰色小字。
struct StoreFieldNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 编辑页顶部：「取消」胶囊 + 标题，下面一排胶囊按钮。
/// 直接放在页面背景上，不加底色，放在 StoreGlassForm 的 header 里，所以固定在顶部、不随内容滚动。
struct StoreEditorHeader<Actions: View>: View {
    let title: String
    var cancelTitle = "取消"
    var cancelEnabled = true
    let cancel: () -> Void
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 100)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button(action: cancel) {
                        Text(cancelTitle)
                            .font(.body.weight(.medium))
                            .foregroundStyle(cancelEnabled ? StorePalette.accent : Color.secondary)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 36)
                            .modifier(StoreLightGlass(shape: Capsule()))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!cancelEnabled)
                    Spacer()
                }
            }
            HStack(spacing: 12) { actions() }
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}



