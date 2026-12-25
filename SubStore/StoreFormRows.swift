import SwiftUI

// 编辑页用的「设置式」行组件：
// 分组标题在卡片外，卡片里一行一项（左标签、右内容），行与行之间有分隔线，
// 说明写在行下方或分组下方，输入框里不放提示字。

// MARK: - 分组与卡片

struct StoreFormSection<Content: View, Accessory: View>: View {
    let title: String
    let footer: String?
    let accessory: Accessory
    let content: Content

    init(_ title: String = "", footer: String? = nil,
         @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty || Accessory.self != EmptyView.self {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    accessory
                        .font(.footnote)
                        .foregroundStyle(StorePalette.accent)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
            StoreFormCard { content }
            if let footer, !footer.isEmpty {
                StoreFieldNote(footer).padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension StoreFormSection where Accessory == EmptyView {
    init(_ title: String = "", footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, accessory: { EmptyView() }, content: content)
    }
}

/// 卡片：自动在相邻两行之间插入分隔线。
struct StoreFormCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        _VariadicView.Tree(StoreDividedRows()) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(StoreFormSurface())
    }
}

private struct StoreDividedRows: _VariadicView_MultiViewRoot {
    @ViewBuilder func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                child
                if child.id != last { Divider().padding(.leading, 16) }
            }
        }
    }
}

/// 卡片：半透明磨砂玻璃，圆角 26（iOS 26 分组卡片风格，连续曲率）。
struct StoreFormSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(StoreGlassSurface(shape: RoundedRectangle(cornerRadius: StorePalette.cardRadius, style: .continuous)))
    }
}

/// 所有系统版本统一的透明蒙板玻璃：超薄材质 + 淡白渐变 + 顶部高光描边。
/// 卡片、弹窗共用这一组透明参数（第 18 条），改这里两边一起变。
/// 性能（第 19 条）：普通卡片不加阴影、不裁切；只有浮起的元素（弹窗）才加阴影，且阴影画在独立形状上。
/// 开启「降低透明度」或「增强对比度」时改为不透明卡片。
struct StoreGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var elevated = false
    /// 悬浮控件（底部导航栏、顶部工具栏、悬浮按钮）：实时模糊 + 原来的透明度和阴影。
    var floating = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        let dark = scheme == .dark
        if opaque || contrast == .increased {
            content
                .background(StorePalette.card, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.30)).allowsHitTesting(false))
        } else {
            content
                .background {
                    ZStack {
                        // 只有浮起的弹窗盖在内容上，才需要实时模糊；卡片下面只有平滑的渐变背景，
                        // 模糊它看起来和不模糊几乎一样，却是滚动时最耗 GPU 的部分，所以卡片改用等效的半透明底（第 19 条）
                        if elevated || floating {
                            shape.fill(.ultraThinMaterial)
                        } else {
                            shape.fill(Color.white.opacity(dark ? StoreGlassTint.darkBase : StoreGlassTint.lightBase))
                        }
                        shape.fill(LinearGradient(colors: [.white.opacity(floating ? (dark ? 0.10 : 0.45) : (dark ? StoreGlassTint.darkTop : StoreGlassTint.lightTop)),
                                                           .white.opacity(floating ? (dark ? 0.03 : 0.18) : (dark ? StoreGlassTint.darkBottom : StoreGlassTint.lightBottom))],
                                                  startPoint: .top, endPoint: .bottom))
                    }
                    .shadow(color: .black.opacity(elevated ? (dark ? 0.40 : 0.18) : floating ? (dark ? 0.22 : 0.10) : 0),
                            radius: elevated ? 24 : floating ? 14 : 0, y: elevated ? 12 : floating ? 8 : 0)
                }
                .overlay {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.30 : 0.85),
                                                               .white.opacity(dark ? 0.06 : 0.30)],
                                                      startPoint: .top, endPoint: .bottom),
                                       lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
        }
    }
}

/// 玻璃上层白色渐变的透明度（第 18 条：比原来更透）。
enum StoreGlassTint {
    static let darkTop = 0.06, darkBottom = 0.02
    static let lightTop = 0.32, lightBottom = 0.12
    /// 卡片不开实时模糊时的底色（代替磨砂材质的那层灰白）。
    static let darkBase = 0.05, lightBase = 0.28
}

/// 小控件（胶囊按钮、分段、取消胶囊）用的轻量玻璃：不单独开实时模糊，只用半透明填充 + 描边（第 19 条）。
struct StoreLightGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let solid = opaque || contrast == .increased
        return content
            .background(shape.fill(solid ? StorePalette.card
                                         : Color.white.opacity(dark ? 0.10 : 0.55)))
            .overlay {
                shape.strokeBorder(solid ? Color.primary.opacity(0.30)
                                         : Color.white.opacity(dark ? 0.22 : 0.80), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }
    }
}

extension StorePalette {
    /// 卡片圆角（iOS 26 / 27 分组卡片风格）。
    static let cardRadius: CGFloat = 26
    /// 设置页底部「Sub-Store」：深色模式白色；浅色模式白字看不清，用正文黑色。
    static let aboutTitle = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : .label
    })
    /// 卡片里的输入区底色：比玻璃略暗。
    static let inputFill = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0, alpha: 0.22) : UIColor(white: 0, alpha: 0.05)
    })
    /// 开关等控件的主题蓝（深色 #88BFFF，浅色 #0755AF），给 UIKit 用。
    static let accentUIColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x88 / 255, green: 0xBF / 255, blue: 0xFF / 255, alpha: 1)
            : UIColor(red: 0x07 / 255, green: 0x55 / 255, blue: 0xAF / 255, alpha: 1)
    }
    /// 让 App 里所有开关（包括不在 SwiftUI tint 范围内的）打开时都是主题蓝。只执行一次。
    static let applySwitchTint: Void = {
        UISwitch.appearance().onTintColor = accentUIColor
    }()
}

/// 玻璃分段选择：选中项是一块浮起的玻璃胶囊。
struct StoreGlassSegment<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.0 == selection
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { selection = option.0 }
                } label: {
                    Text(option.1)
                        .font(.subheadline.weight(on ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if on {
                                Capsule()
                                    .fill(Color.white.opacity(scheme == .dark ? 0.18 : 0.85))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(scheme == .dark ? 0.25 : 0.9), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(StorePalette.inputFill, in: Capsule())
    }
}

/// 编辑页最下方的「分组设置」：三项各带开关，同一时间只能开一个，默认「仅编辑时分组」。
struct StoreGroupingSection: View {
    @AppStorage(StoreEditorGrouping.key) private var grouping = StoreEditorGrouping.editing

    var body: some View {
        StoreFormSection("分组设置") {
            ForEach(StoreEditorGrouping.allCases, id: \.self) { option in
                StoreFormToggleRow(title: option.rawValue, isOn: Binding(
                    get: { grouping == option },
                    // 只响应「打开」：打开一项即切换过去；关掉当前项不生效，保证始终有一项开着
                    set: { on in if on { grouping = option } }
                ))
            }
        }
    }
}

// MARK: - 行

/// 行的统一内边距和最小高度。
struct StoreFormRow<Content: View>: View {
    var note: String? = nil
    let content: Content

    init(note: String? = nil, @ViewBuilder content: () -> Content) {
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            content.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            if let note, !note.isEmpty {
                StoreFieldNote(note).padding(.bottom, 10).padding(.top, -6)
            }
        }
        .padding(.horizontal, 16)
    }
}

/// 左标签、右输入。输入框里不放提示字，点整行即可输入。
struct StoreFormTextRow: View {
    let title: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var note: String? = nil
    var monospaced = false
    @FocusState private var focused: Bool

    var body: some View {
        StoreFormRow(note: note) {
            HStack(spacing: 12) {
                Text(title).layoutPriority(1)
                TextField("", text: $text)
                    .focused($focused)
                    .multilineTextAlignment(.trailing)
                    .font(monospaced ? .system(.body, design: .monospaced) : .body)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel(title)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
        }
    }
}

struct StoreFormToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var note: String? = nil

    var body: some View {
        StoreFormRow(note: note) {
            Toggle(title, isOn: $isOn)
        }
    }
}

struct StoreFormPickerRow: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: String
    var note: String? = nil

    var body: some View {
        StoreFormRow(note: note) {
            StoreChoicePicker(title: title, options: options, selection: $selection)
        }
    }
}

/// 分段选择（来源、文件类型等）。
struct StoreFormSegmentRow: View {
    let options: [(String, String)]
    @Binding var selection: String

    var body: some View {
        StoreGlassSegment(options: options, selection: $selection)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
    }
}

/// 多行内容（订阅地址、备注）：标题在上，自动增高的输入区在下。
struct StoreFormAreaRow: View {
    let title: String
    @Binding var text: String
    var monospaced = false
    var minHeight: CGFloat = 44
    var countLines = false
    var note: String? = nil

    private var lineCount: Int {
        text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                if countLines && lineCount > 0 {
                    Text("\(lineCount) 个地址").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Group {
                if #available(iOS 16, *) {
                    editor.scrollContentBackground(.hidden)
                } else {
                    editor
                }
            }
            .frame(minHeight: minHeight)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let note, !note.isEmpty { StoreFieldNote(note) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var editor: some View {
        TextEditor(text: $text)
            .font(monospaced ? .system(.subheadline, design: .monospaced) : .body)
            .autocorrectionDisabled(monospaced)
            .textInputAutocapitalization(monospaced ? .never : .sentences)
            .accessibilityLabel(title)
    }
}

/// 左标题、右当前值、带箭头，点开下一步。
struct StoreFormNavRow: View {
    let title: String
    let value: String
    var symbol: String? = nil
    var showsChevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .foregroundStyle(StorePalette.accent)
                        .frame(width: 30, height: 30)
                        .background(StorePalette.accentFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Text(title)
                Spacer(minLength: 8)
                Text(value).foregroundStyle(.secondary).lineLimit(1)
                if showsChevron {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!showsChevron)
    }
}

/// 卡片底部一排等宽按钮（添加规则 | 从剪贴板导入、复制 | 二维码 | 发送）。
struct StoreFormButtonBar<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        _VariadicView.Tree(StoreButtonBarLayout()) { content }
            .font(.subheadline)
            .foregroundStyle(StorePalette.accent)
            .buttonStyle(.plain)
    }
}

private struct StoreButtonBarLayout: _VariadicView_MultiViewRoot {
    @ViewBuilder func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        HStack(spacing: 0) {
            ForEach(children) { child in
                child.frame(maxWidth: .infinity, minHeight: 48)
                if child.id != last { Divider().frame(height: 48) }
            }
        }
    }
}

// MARK: - 顶部：图标 + 名称

struct StoreFormHero: View {
    @Binding var icon: String
    @Binding var name: String
    @Binding var displayName: String
    var nameLocked = false
    @State private var showLibrary = false

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Button { showLibrary = true } label: {
                ZStack(alignment: .bottomTrailing) {
                    StoreFormIconThumb(address: icon)
                        .frame(width: 60, height: 60)
                    Image(systemName: "pencil")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                        .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 2))
                        .offset(x: 4, y: 4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("从图标库选择图标")

            // 按设计稿：提示写在输入框里，名称大号粗体，显示名称小号；输入后提示消失
            VStack(alignment: .leading, spacing: 4) {
                TextField("名称（必填）", text: $name)
                    .font(.title2.weight(.bold))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(nameLocked)
                    .accessibilityLabel("名称，必填")
                TextField("显示名称（选填）", text: $displayName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("显示名称，选填")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .sheet(isPresented: $showLibrary) {
            StoreIconLibrary { icon = $0 }
        }
    }
}

struct StoreFormIconThumb: View {
    let address: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(StorePalette.accentFill)
            if let url = URL(string: address), ["http", "https"].contains(url.scheme ?? "") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFit() } else { placeholder }
                }.padding(6)
            } else { placeholder }
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        Image(systemName: "photo").font(.title2).foregroundStyle(StorePalette.accent)
    }
}

// MARK: - 图标分组（图标 URL / 保留颜色 / 适配）

struct StoreFormIconSection: View {
    @Binding var url: String
    @Binding var color: Bool
    @Binding var fit: String
    @State private var showLibrary = false

    var body: some View {
        StoreFormSection("图标", accessory: {
            Button("从图标库选择") { showLibrary = true }
        }) {
            StoreFormTextRow(title: "图标 URL", text: $url, keyboard: .URL)
            StoreFormToggleRow(title: "保留图标颜色", isOn: $color)
            StoreFormPickerRow(title: "图标适配", options: [
                ("", "跟随设置"), ("contain", "完整显示"), ("cover", "裁切填满"),
                ("fill", "拉伸填满"), ("none", "原始尺寸"), ("scale-down", "只缩小")
            ], selection: $fit)
        }
        .sheet(isPresented: $showLibrary) {
            StoreIconLibrary { url = $0 }
        }
    }
}

// MARK: - 标签：胶囊 + 输入 + 已有标签

struct StoreFormTagRow: View {
    let title: String
    let suggestions: [String]
    /// 逗号分隔的标签文本，与原数据格式一致。
    @Binding var value: String
    @State private var input = ""
    @FocusState private var focused: Bool

    private var tags: [String] { StoreRecordDraft.labels(value) }
    private var unused: [String] { StoreRecordDraft.labels(suggestions).filter { !tags.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 4) {
                                Text(tag)
                                Button { remove(tag) } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除 \(tag)")
                            }
                            .font(.subheadline)
                            .foregroundStyle(StorePalette.accent)
                            .padding(.leading, 10).padding(.trailing, 6)
                            .frame(height: 28)
                            .background(StorePalette.accentFill, in: Capsule())
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                TextField("", text: $input)
                    .focused($focused)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { add(input) }
                    .onChange(of: input) { text in
                        if text.hasSuffix(",") || text.hasSuffix("，") { add(String(text.dropLast())) }
                    }
                    .accessibilityLabel("添加\(title)")
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !unused.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(unused, id: \.self) { tag in
                            Button { add(tag) } label: {
                                Text("+ \(tag)").font(.footnote).foregroundStyle(.secondary)
                                    .padding(.horizontal, 10).frame(height: 26)
                                    .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                                        .foregroundStyle(.tertiary))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            StoreFieldNote("输入后按完成或逗号添加，点下面的标签也能添加")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func add(_ raw: String) {
        let new = StoreRecordDraft.labels(raw)
        input = ""
        guard !new.isEmpty else { return }
        value = StoreRecordDraft.labels(tags + new).joined(separator: ", ")
    }

    private func remove(_ tag: String) {
        value = tags.filter { $0 != tag }.joined(separator: ", ")
    }
}
