import JavaScriptCore
import SwiftUI
import UniformTypeIdentifiers

enum StoreCodeLanguage {
    static let options = [("auto", "自动"), ("javascript", "JavaScript"), ("json", "JSON"), ("json5", "JSON5"),
                          ("yaml", "YAML"), ("ini", "INI"), ("plaintext", "纯文本")]

    static let formatters: Set<String> = ["javascript", "json", "json5", "yaml", "auto"]

    static func run(_ operation: String, language: String, code: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard let url = Bundle.main.url(forResource: "native-editor-tools", withExtension: "js", subdirectory: "Web"),
                          let context = JSContext() else {
                        throw StoreFailure("无法加载编辑工具。")
                    }
                    let script = try String(contentsOf: url, encoding: .utf8)
                    context.evaluateScript(script)
                    var output: String?
                    var reason = ""
                    let callback: @convention(block) (JSValue, JSValue) -> Void = { value, detail in
                        if !value.isNull && !value.isUndefined { output = value.toString() }
                        if !detail.isUndefined { reason = detail.toString() }
                    }
                    let arguments: [Any] = operation == "detectStoreEditorLanguage" ? [code, callback] : [language, code, callback]
                    context.objectForKeyedSubscript(operation)?.call(withArguments: arguments)
                    guard let output else {
                        throw StoreFailure(reason == "unsupported" ? "当前语言不支持格式化。" : "无法处理这段内容，请检查语法。")
                    }
                    continuation.resume(returning: output)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

struct StoreCodeEditor: View {
    let title: String
    @Binding var code: String
    @Binding var language: String

    var body: some View {
        StoreCodeWorkspace(title: title, code: $code, language: $language, expanded: false)
    }
}

private struct StoreCodeWorkspace: View {
    let title: String
    @Binding var code: String
    @Binding var language: String
    let expanded: Bool

    @Environment(\.dismiss) private var dismiss
    @StateObject private var buffer = StoreCodeBuffer()
    @State private var fullScreen = false
    @State private var showControls = true
    @State private var importer = false
    @State private var showFind = false
    @State private var clear = false
    @State private var working = false
    @State private var issue: String?
    @State private var actualLanguage = "plaintext"
    @State private var query = ""
    @State private var replacement = ""
    @State private var matchCase = false
    @State private var regex = false
    @State private var showLines = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if showFind { findControls }
            StoreCodeTextView(code: $code, buffer: buffer,
                              syntax: language == "auto" || language.isEmpty ? actualLanguage : language,
                              showLines: showLines)
                .frame(minHeight: expanded ? 240 : 170, maxHeight: expanded ? .infinity : 260)
                .background(StorePalette.inputFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.10)).allowsHitTesting(false))
                .accessibilityLabel(title)
            if working { StoreLoadingView("正在处理内容") }
            if let issue { Text(issue).font(.footnote).foregroundStyle(.secondary) }
        }
        .fullScreenCover(isPresented: $fullScreen) {
            StoreCodeWorkspace(title: title, code: $code, language: $language, expanded: true)
                .padding(16).background(StoreBackdrop()).tint(StorePalette.accent)
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                replaceAll(with: try String(contentsOf: url, encoding: .utf8))
            } catch { issue = error.localizedDescription }
        }
        .storeGlassDialog("清空内容？", isPresented: $clear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { replaceAll(with: "") }
            Button("取消", role: .cancel) {}
        }
        .task(id: String(code.prefix(4000))) {
            guard language.isEmpty || language == "auto" else { return }
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
                let detected = try await StoreCodeLanguage.run("detectStoreEditorLanguage", language: "auto", code: code)
                if !Task.isCancelled { actualLanguage = detected }
            } catch {}
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 3)
            if showControls {
                Button {
                    if expanded { dismiss() } else { fullScreen = true }
                } label: {
                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(expanded ? "退出全屏" : "全屏编辑")
                StoreGlassMenu {
                    Button { importer = true } label: { Label("导入文件", systemImage: "square.and.arrow.down") }
                    StoreMenuSubmenu(title: "语法语言",
                                     options: [("auto", "自动 · " + (StoreCodeLanguage.options.first { $0.0 == actualLanguage }?.1 ?? "纯文本"))]
                                        + StoreCodeLanguage.options.dropFirst().map { ($0.0, $0.1) },
                                     selection: Binding(
                                        get: { language.isEmpty ? "auto" : language },
                                        set: { language = $0 == "auto" ? "" : $0 }
                                     ))
                    Button("撤销") { buffer.view?.undoManager?.undo() }
                    Button("重做") { buffer.view?.undoManager?.redo() }
                    let selected = language.isEmpty || language == "auto" ? actualLanguage : language
                    if StoreCodeLanguage.formatters.contains(selected) {
                        Button("格式化") { format() }.disabled(working)
                    }
                    Button("查找与替换") { showFind.toggle() }
                    StoreMenuToggle(title: "显示行号与折叠", isOn: $showLines)
                    Button("展开全部代码") { buffer.expandAll?() }
                    Button("复制全部") { StoreClipboard.copy(code) }
                    Button("清空", role: .destructive) { clear = true }.disabled(code.isEmpty)
                    Button("粘贴") {
                        if let paste = UIPasteboard.general.string {
                            if let view = buffer.view { view.insertText(paste); code = view.text }
                            else { replaceAll(with: code + paste) }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("编辑工具")
            }
            Button { showControls.toggle() } label: {
                Image(systemName: showControls ? "chevron.up" : "chevron.down").frame(width: 44, height: 44)
            }.accessibilityLabel(showControls ? "收起工具栏" : "显示工具栏")
        }.buttonStyle(.plain)
    }

    private var findControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            StoreOutlineField(title: "查找", hint: "关键字或表达式", text: $query)
            StoreOutlineField(title: "替换为", hint: "可以留空", text: $replacement)
            HStack {
                Toggle("区分大小写", isOn: $matchCase)
                Toggle("正则", isOn: $regex)
            }.toggleStyle(.button)
            StoreGlassMenu("查找与替换") {
                Button("查找上一处") { find(backward: true) }
                Button("查找下一处") { find(backward: false) }
                Button("替换当前匹配") { replaceMatching(all: false) }
                Button("替换全部") { replaceMatching(all: true) }
            }.disabled(query.isEmpty)
        }
    }

    private func matches() throws -> (NSRegularExpression, [NSTextCheckingResult]) {
        let pattern = regex ? query : NSRegularExpression.escapedPattern(for: query)
        let regexp = try NSRegularExpression(pattern: pattern, options: matchCase ? [] : .caseInsensitive)
        return (regexp, regexp.matches(in: code, range: NSRange(code.startIndex..., in: code)))
    }

    private func find(backward: Bool) {
        guard let view = buffer.view, !query.isEmpty else { return }
        do {
            let results = try matches().1
            guard let first = results.first, let last = results.last else { issue = "没有匹配内容。"; return }
            let cursor = view.selectedRange
            let result = backward
                ? results.last(where: { $0.range.location < cursor.location }) ?? last
                : results.first(where: { $0.range.location >= NSMaxRange(cursor) }) ?? first
            view.selectedRange = result.range
            view.scrollRangeToVisible(result.range)
            issue = nil
        } catch { issue = "正则表达式无效。" }
    }

    private func replaceMatching(all: Bool) {
        guard !query.isEmpty else { return }
        do {
            let (regexp, results) = try matches()
            guard !results.isEmpty else { issue = "没有匹配内容。"; return }
            let template = regex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
            if all {
                replaceAll(with: regexp.stringByReplacingMatches(in: code, range: NSRange(code.startIndex..., in: code),
                                                                  withTemplate: template))
            } else {
                let selected = buffer.view?.selectedRange
                let result = results.first { $0.range == selected } ?? results[0]
                let updated = regexp.replacementString(for: result, in: code, offset: 0, template: template)
                replaceAll(with: (code as NSString).replacingCharacters(in: result.range, with: updated))
            }
        } catch { issue = "正则表达式无效。" }
    }

    private func replaceAll(with updated: String) {
        if let view = buffer.view, let range = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument) {
            view.replace(range, withText: updated)
        }
        code = updated
        issue = nil
    }

    private func format() {
        guard !working else { return }
        let original = code
        working = true
        Task {
            defer { working = false }
            do {
                let result = try await StoreCodeLanguage.run("formatStoreEditorCode", language: language.isEmpty ? "auto" : language,
                                                              code: original)
                guard original == code else { return }
                replaceAll(with: result)
            } catch { issue = error.localizedDescription }
        }
    }
}

private final class StoreCodeBuffer: ObservableObject {
    weak var view: UITextView?
    var expandAll: (() -> Void)?
}

private struct StoreCodeTextView: UIViewRepresentable {
    @Binding var code: String
    let buffer: StoreCodeBuffer
    let syntax: String
    let showLines: Bool

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIView(context: Context) -> StoreCodeSurface {
        let surface = StoreCodeSurface()
        let view = surface.editor
        view.backgroundColor = .clear
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.textColor = .label
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.spellCheckingType = .no
        view.keyboardDismissMode = .interactive
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let editor = context.coordinator
        view.delegate = editor
        view.layoutManager.delegate = editor
        editor.surface = surface
        surface.gutter.onTap = { [weak editor] line in editor?.toggleFold(at: line) }
        buffer.view = view
        buffer.expandAll = { [weak editor] in editor?.expandAll() }
        return surface
    }

    func updateUIView(_ surface: StoreCodeSurface, context: Context) {
        let editor = context.coordinator
        editor.owner = self
        let view = surface.editor
        // 编辑页任何一处状态变化都会走到这里：只在真的有变化时才碰文本和行号栏（第 19 条）
        if surface.showLines != showLines {
            surface.showLines = showLines
            surface.gutter.setNeedsDisplay()
        }
        let codeChanged = code != editor.lastCode && view.text != code
        if codeChanged || editor.lastSyntax != syntax {
            if codeChanged {
                editor.expandAll()
                view.text = code
                surface.gutter.textChanged()
            }
            editor.highlight(view)
        }
        editor.lastCode = code
    }

    final class Coordinator: NSObject, UITextViewDelegate, NSLayoutManagerDelegate {
        var owner: StoreCodeTextView
        var lastSyntax = ""
        /// 上次同步到文本框的内容（同一个字符串比较很快，避免每次都把整段文本和文本框逐字比较）。
        var lastCode = ""
        weak var surface: StoreCodeSurface?
        private var folds: [Int: NSRange] = [:]
        private var matches: [NSRange] = []
        private var updatingSelection = false

        init(owner: StoreCodeTextView) { self.owner = owner }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            surface?.gutter.setNeedsDisplay()
        }

        func textViewDidChange(_ textView: UITextView) {
            owner.code = textView.text
            lastCode = owner.code
            surface?.gutter.textChanged()
            if textView.markedTextRange == nil { highlight(textView) }
            updateSuggestions()
        }

        func textViewDidEndEditing(_ textView: UITextView) { surface?.setSuggestions([], choose: nil) }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !updatingSelection else { return }
            if textView.markedTextRange == nil { updateBrackets(textView) }
            updateSuggestions()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if !folds.isEmpty { expandAll() }
            let existing = textView.text as NSString
            if range.length == 0, range.location < existing.length, [")", "]", "}", "\"", "'"].contains(text),
               existing.substring(with: NSRange(location: range.location, length: 1)) == text {
                textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                return false
            }
            guard ["javascript", "json", "json5"].contains(owner.syntax), textView.markedTextRange == nil,
                  let closing = ["(":")", "[":"]", "{":"}", "\"":"\"", "'":"'"][text] else { return true }
            let source = textView.text as NSString
            guard range.location >= 0, NSMaxRange(range) <= source.length else { return true }
            let selected = source.substring(with: range)
            if let start = textView.position(from: textView.beginningOfDocument, offset: range.location),
               let end = textView.position(from: start, offset: range.length),
               let target = textView.textRange(from: start, to: end) {
                updatingSelection = true
                textView.replace(target, withText: text + selected + closing)
                textView.selectedRange = NSRange(location: range.location + 1, length: selected.utf16.count)
                updatingSelection = false
                textViewDidChange(textView)
                updateBrackets(textView)
                return false
            }
            return true
        }

        private func updateSuggestions() {
            guard let surface, surface.editor.isFirstResponder, surface.editor.markedTextRange == nil,
                  ["javascript", "json", "json5", "yaml", "ini"].contains(owner.syntax) else {
                surface?.setSuggestions([], choose: nil)
                return
            }
            let source = surface.editor.text as NSString
            let position = surface.editor.selectedRange.location
            guard position > 0, position <= source.length, surface.editor.selectedRange.length == 0 else {
                surface.setSuggestions([], choose: nil)
                return
            }
            var start = position
            while start > max(0, position - 60),
                  let scalar = UnicodeScalar(source.character(at: start - 1)),
                  CharacterSet.alphanumerics.contains(scalar) || scalar == "_" { start -= 1 }
            let range = NSRange(location: start, length: position - start)
            guard range.length >= 2 else { surface.setSuggestions([], choose: nil); return }
            let prefix = source.substring(with: range)
            let base = ["function", "return", "const", "let", "async", "await", "true", "false", "null",
                        "undefined", "proxy", "proxies", "name", "server", "type", "port", "rules", "provider"]
            let nearby = source.substring(to: min(source.length, 16000)).components(separatedBy: CharacterSet.alphanumerics.inverted)
            let suggestions = Array(Set(base + nearby).filter { $0.count > prefix.count && $0.hasPrefix(prefix) }.sorted().prefix(4))
            surface.setSuggestions(suggestions) { [weak self] value in
                guard let self, let view = self.surface?.editor,
                      let from = view.position(from: view.beginningOfDocument, offset: range.location),
                      let to = view.position(from: from, offset: range.length),
                      let replace = view.textRange(from: from, to: to) else { return }
                view.replace(replace, withText: value)
                self.textViewDidChange(view)
            }
        }

        private func updateBrackets(_ view: UITextView) {
            let storage = view.textStorage
            for range in matches {
                if NSMaxRange(range) <= view.textStorage.length { storage.removeAttribute(.backgroundColor, range: range) }
            }
            matches = []
            guard ["javascript", "json", "json5"].contains(owner.syntax) else { return }
            let text = view.text as NSString
            let location = min(view.selectedRange.location, text.length)
            let symbols: [UInt16: UInt16] = [40: 41, 91: 93, 123: 125]
            let candidates = [location - 1, location].filter { $0 >= 0 && $0 < text.length }
            guard let point = candidates.first(where: { symbols[text.character(at: $0)] != nil
                || symbols.values.contains(text.character(at: $0)) }) else { return }
            let symbol = text.character(at: point)
            let forward = symbols[symbol] != nil
            guard let target = symbols[symbol] ?? symbols.first(where: { $0.value == symbol })?.key else { return }
            var depth = 1
            var index = point + (forward ? 1 : -1)
            while index >= 0 && index < text.length && abs(index - point) < 8000 {
                let current = text.character(at: index)
                if current == symbol { depth += 1 }
                if current == target { depth -= 1 }
                if depth == 0 {
                    matches = [NSRange(location: point, length: 1), NSRange(location: index, length: 1)]
                    for range in matches {
                        storage.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.22), range: range)
                    }
                    return
                }
                index += forward ? 1 : -1
            }
        }

        func expandAll() {
            guard let surface, !folds.isEmpty else { return }
            folds.removeAll()
            surface.gutter.folded = []
            surface.editor.layoutManager.invalidateGlyphs(forCharacterRange: NSRange(location: 0, length: surface.editor.textStorage.length),
                                                          changeInLength: 0, actualCharacterRange: nil)
        }

        func toggleFold(at line: Int) {
            guard let surface else { return }
            if let old = folds.removeValue(forKey: line) {
                surface.editor.layoutManager.invalidateGlyphs(forCharacterRange: old, changeInLength: 0, actualCharacterRange: nil)
            } else if let range = surface.gutter.foldRegion(line: line) {
                folds[line] = range
                surface.editor.layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            }
            surface.gutter.folded = Set(folds.keys)
            surface.gutter.setNeedsDisplay()
        }

        func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                           properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
                           font: UIFont, forGlyphRange glyphRange: NSRange) -> Int {
            guard !folds.isEmpty else { return 0 }
            var adjusted = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
            var changed = false
            for index in adjusted.indices where folds.values.contains(where: { NSLocationInRange(characterIndexes[index], $0) }) {
                adjusted[index] = .null
                changed = true
            }
            if !changed { return 0 }
            adjusted.withUnsafeBufferPointer {
                if let base = $0.baseAddress {
                    layoutManager.setGlyphs(glyphs, properties: base, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
                }
            }
            return glyphRange.length
        }

        func highlight(_ view: UITextView) {
            lastSyntax = owner.syntax
            let storage = view.textStorage
            let range = NSRange(location: 0, length: storage.length)
            guard storage.length <= 32_000, range.length > 0 else { return }
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: UIColor.label, range: range)
            if let tokens = Self.patterns[owner.syntax] {
                for (pattern, color) in tokens {
                    guard let regexp = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
                    regexp.enumerateMatches(in: storage.string, range: range) { match, _, _ in
                        if let match { storage.addAttribute(.foregroundColor, value: color, range: match.range) }
                    }
                }
            }
            storage.endEditing()
            if let font = view.font { view.typingAttributes = [.font: font, .foregroundColor: UIColor.label] }
        }

        private static let quoted = #""(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'"#
        private static let literal = #"\b(?:true|false|null|undefined|-?\d+(?:\.\d+)?)\b"#
        private static let patterns: [String: [(String, UIColor)]] = [
            "javascript": [(#"\b(?:const|let|var|function|return|if|else|await|async|new|import|export)\b"#, .systemPurple),
                           (literal, .systemBlue), (quoted, .systemGreen), (#"^\s*//.*"#, .secondaryLabel)],
            "json": [(literal, .systemBlue), (quoted, .systemGreen)],
            "json5": [(literal, .systemBlue), (quoted, .systemGreen), (#"^\s*//.*"#, .secondaryLabel)],
            "yaml": [(#"^\s*(?:-\s*)?[\w.-]+\s*:"#, .systemPurple), (literal, .systemBlue),
                     (quoted, .systemGreen), (#"^\s*#.*"#, .secondaryLabel)],
            "ini": [(#"^\s*\[[^\]]+\]"#, .systemPurple), (#"^\s*[\w.-]+\s*="#, .systemBlue),
                    (#"^\s*[;#].*"#, .secondaryLabel)]
        ]
    }
}

private final class StoreCodeSurface: UIView {
    let editor: UITextView
    let gutter: StoreCodeGutter
    private let suggestions = UIStackView()
    private var suggestionsHeight: NSLayoutConstraint!
    private var gutterWidth: NSLayoutConstraint!
    var choose: ((String) -> Void)?
    private var activeSuggestions: [String] = []
    var showLines = true {
        didSet {
            gutterWidth.constant = showLines ? 45 : 0
            gutter.isHidden = !showLines
        }
    }

    init() {
        let layout = NSLayoutManager()
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: .zero)
        layout.addTextContainer(container)
        editor = UITextView(frame: .zero, textContainer: container)
        gutter = StoreCodeGutter(editor: editor)
        super.init(frame: .zero)
        clipsToBounds = true
        suggestions.axis = .horizontal
        suggestions.spacing = 5
        suggestions.distribution = .fillEqually
        for view in [gutter, editor, suggestions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        suggestionsHeight = suggestions.heightAnchor.constraint(equalToConstant: 0)
        gutterWidth = gutter.widthAnchor.constraint(equalToConstant: 45)
        NSLayoutConstraint.activate([
            suggestions.topAnchor.constraint(equalTo: topAnchor),
            suggestions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            suggestions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            suggestionsHeight, gutterWidth,
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor), gutter.topAnchor.constraint(equalTo: suggestions.bottomAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            editor.leadingAnchor.constraint(equalTo: gutter.trailingAnchor), editor.topAnchor.constraint(equalTo: suggestions.bottomAnchor),
            editor.trailingAnchor.constraint(equalTo: trailingAnchor), editor.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func setSuggestions(_ titles: [String], choose: ((String) -> Void)?) {
        self.choose = choose
        guard titles != activeSuggestions else { return }
        activeSuggestions = titles
        for button in suggestions.arrangedSubviews { button.removeFromSuperview() }
        suggestionsHeight.constant = titles.isEmpty ? 0 : 36
        for title in titles {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.addAction(UIAction { [weak self] _ in self?.choose?(title) }, for: .touchUpInside)
            suggestions.addArrangedSubview(button)
        }
    }
}

private final class StoreCodeGutter: UIView {
    weak var editor: UITextView?
    var onTap: ((Int) -> Void)?
    var folded: Set<Int> = []
    private var starts: [Int] = [0]
    private var positions: [(CGFloat, Int)] = []

    init(editor: UITextView) {
        self.editor = editor
        super.init(frame: .zero)
        // 不再单独铺底色（之前和外层输入区底色叠加，左侧出现一块更亮的竖条），只在右边画一条细分隔线
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = false
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
    }

    required init?(coder: NSCoder) { nil }

    func textChanged() {
        let text = (editor?.text ?? "") as NSString
        starts = [0]
        var offset = 0
        while offset < text.length {
            let range = text.lineRange(for: NSRange(location: offset, length: 0))
            let end = NSMaxRange(range)
            if end >= text.length { break }
            starts.append(end)
            offset = end
        }
        setNeedsDisplay()
    }

    private func line(at offset: Int) -> Int {
        var low = 0
        var high = starts.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid } else { high = mid }
        }
        return low
    }

    override func draw(_ rect: CGRect) {
        UIColor.separator.setFill()
        UIBezierPath(rect: CGRect(x: bounds.width - 0.5, y: 0, width: 0.5, height: bounds.height)).fill()
        guard let editor else { return }
        if editor.textStorage.length == 0 {
            // 空内容时也显示第 1 行行号
            positions = [(0, 0)]
            let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
            let text = "1 " as NSString
            let y = editor.textContainerInset.top - editor.contentOffset.y + 2
            text.draw(at: CGPoint(x: max(2, bounds.width - text.size(withAttributes: attrs).width - 3), y: y),
                      withAttributes: attrs)
            return
        }
        let manager = editor.layoutManager
        let scrollY = editor.contentOffset.y - editor.textContainerInset.top
        let clip = CGRect(x: 0, y: max(0, scrollY), width: editor.bounds.width, height: editor.bounds.height + 30)
        manager.ensureLayout(forBoundingRect: clip, in: editor.textContainer)
        let glyphs = manager.glyphRange(forBoundingRect: clip, in: editor.textContainer)
        var last = -1
        positions = []
        let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, range, _ in
            if range.length == 0 { return }
            let offset = manager.characterIndexForGlyph(at: range.location)
            let number = self.line(at: offset)
            guard number != last else { return }
            last = number
            let y = used.minY - scrollY + 2
            self.positions.append((y, number))
            let marker = self.folded.contains(number) ? "▸" : self.foldRegion(line: number, searchLimit: 120) != nil ? "⌄" : " "
            let text = "\(number + 1)\(marker)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
            text.draw(at: CGPoint(x: max(2, self.bounds.width - text.size(withAttributes: attrs).width - 3), y: y),
                      withAttributes: attrs)
        }
    }

    func foldRegion(line: Int, searchLimit: Int = 4000) -> NSRange? {
        guard let editor, starts.indices.contains(line + 1) else { return nil }
        let text = editor.text as NSString
        func segment(_ index: Int) -> String {
            let start = starts[index]
            let end = index + 1 < starts.count ? starts[index + 1] : text.length
            return text.substring(with: NSRange(location: start, length: end - start))
        }
        let opener = segment(line)
        let value = opener.trimmingCharacters(in: .whitespacesAndNewlines)
        let brace = value.hasSuffix("{") ? "}" : value.hasSuffix("[") ? "]" : nil
        let byIndent = value.hasSuffix(":") || value.hasPrefix("[") && value.hasSuffix("]")
        guard brace != nil || byIndent else { return nil }
        let indent = opener.prefix { $0 == " " || $0 == "\t" }.count
        let start = starts[line + 1]
        for index in (line + 1)..<min(starts.count, line + searchLimit + 1) {
            let candidate = segment(index)
            let cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let nextIndent = candidate.prefix { $0 == " " || $0 == "\t" }.count
            if nextIndent <= indent && (brace == nil || cleaned.hasPrefix(brace ?? "")) {
                return starts[index] > start ? NSRange(location: start, length: starts[index] - start) : nil
            }
        }
        guard byIndent, start < text.length, line + searchLimit >= starts.count - 1 else { return nil }
        return NSRange(location: start, length: text.length - start)
    }

    @objc private func tap(_ recognizer: UITapGestureRecognizer) {
        let y = recognizer.location(in: self).y
        if let hit = positions.last(where: { $0.0 <= y + 3 }) { onTap?(hit.1) }
    }
}


