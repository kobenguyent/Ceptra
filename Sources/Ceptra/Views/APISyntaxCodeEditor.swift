import AppKit
import CeptraCore
import SwiftUI

/// Syntax-highlighted, template-aware (`{{variable}}`) AppKit code editor for API Studio payloads,
/// scripts, response bodies, and code snippets. Adapts dynamically to Obsidian Dark and Paper Light.
struct APISyntaxCodeEditor: View {
    @Binding var text: String
    let language: APICodeLanguage
    var isEditable: Bool = true
    var placeholder: String = ""
    var fontSize: CGFloat = 12
    var highlightTemplates: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            APISyntaxTextViewRepresentable(
                text: $text,
                language: language,
                isEditable: isEditable,
                fontSize: fontSize,
                highlightTemplates: highlightTemplates,
                isDark: colorScheme == .dark
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if text.isEmpty && !placeholder.isEmpty {
                Text(placeholder)
                    .font(.system(size: fontSize, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textMuted.opacity(0.7))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .allowsHitTesting(false)
            }
        }
        .background(CeptraTheme.panelBG)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(CeptraTheme.border, lineWidth: 1)
        )
    }
}

private final class APISyntaxNSTextView: NSTextView {
    var tabWidth: Int = 2

    private static let blockedFileDragTypes: Set<NSPasteboard.PasteboardType> = [
        .fileURL,
        .URL,
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        NSPasteboard.PasteboardType("public.file-url"),
        NSPasteboard.PasteboardType("public.url"),
        NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x6675726C")
    ]

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        guard isEditable else { return [] }
        return [.string]
    }

    override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {
        guard isEditable else {
            super.unregisterDraggedTypes()
            return
        }
        let filtered = newTypes.filter { !Self.blockedFileDragTypes.contains($0) }
        super.registerForDraggedTypes(filtered)
    }

    func syncDraggedTypesForEditability() {
        if isEditable {
            super.registerForDraggedTypes([.string])
        } else {
            super.unregisterDraggedTypes()
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if Self.containsFileURL(in: sender.draggingPasteboard) {
            return []
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if Self.containsFileURL(in: sender.draggingPasteboard) {
            return []
        }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if Self.containsFileURL(in: sender.draggingPasteboard) {
            return false
        }
        return super.performDragOperation(sender)
    }

    private static func containsFileURL(in pasteboard: NSPasteboard) -> Bool {
        guard let types = pasteboard.types else { return false }
        return types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType"))
    }

    override func insertTab(_ sender: Any?) {
        insertText(String(repeating: " ", count: max(2, tabWidth)), replacementRange: selectedRange())
    }
}

private final class APISyntaxScrollView: NSScrollView {
    var onLayoutBoundsChanged: (() -> Void)?
    private var lastClipSize: NSSize = .zero

    override func layout() {
        super.layout()
        let clipSize = contentView.bounds.size
        if abs(clipSize.width - lastClipSize.width) > 0.5 || abs(clipSize.height - lastClipSize.height) > 0.5 {
            lastClipSize = clipSize
            onLayoutBoundsChanged?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onLayoutBoundsChanged?()
        }
    }
}

private struct APISyntaxTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    let language: APICodeLanguage
    let isEditable: Bool
    let fontSize: CGFloat
    let highlightTemplates: Bool
    let isDark: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = APISyntaxScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let textView = APISyntaxNSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), textContainer: textContainer)
        textView.delegate = context.coordinator
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.tabWidth = (language == .python) ? 4 : 2
        textView.syncDraggedTypesForEditability()

        scrollView.documentView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView

        let coordinator = context.coordinator
        scrollView.onLayoutBoundsChanged = { [weak coordinator] in
            coordinator?.relayoutDocument()
        }

        context.coordinator.applyTextAndHighlight(
            text,
            language: language,
            fontSize: fontSize,
            highlightTemplates: highlightTemplates,
            isDark: isDark,
            force: true
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
            textView.syncDraggedTypesForEditability()
        }
        textView.tabWidth = (language == .python) ? 4 : 2
        textView.insertionPointColor = isDark
            ? NSColor(srgbRed: 0.36, green: 0.72, blue: 1.0, alpha: 1.0)
            : NSColor(srgbRed: 0.14, green: 0.44, blue: 0.88, alpha: 1.0)

        let needsTextSync = textView.string != text
        let styleChanged = context.coordinator.lastLanguage != language
            || context.coordinator.lastIsDark != isDark
            || context.coordinator.lastFontSize != fontSize
            || context.coordinator.lastHighlightTemplates != highlightTemplates

        if needsTextSync || styleChanged {
            context.coordinator.applyTextAndHighlight(
                text,
                language: language,
                fontSize: fontSize,
                highlightTemplates: highlightTemplates,
                isDark: isDark,
                force: styleChanged
            )
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: APISyntaxTextViewRepresentable
        weak var scrollView: NSScrollView?
        weak var textView: APISyntaxNSTextView?
        private var isUpdating = false
        var lastLanguage: APICodeLanguage?
        var lastIsDark: Bool?
        var lastFontSize: CGFloat?
        var lastHighlightTemplates: Bool?

        private static let templateRegex = try! NSRegularExpression(
            pattern: #"\{\{\s*(?:_\.)?([a-zA-Z0-9_.\-$]+)\s*\}\}"#
        )

        init(parent: APISyntaxTextViewRepresentable) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView else { return }
            let current = textView.string
            if parent.text != current {
                parent.text = current
            }
            applyHighlightingOnly(
                to: textView,
                language: parent.language,
                fontSize: parent.fontSize,
                highlightTemplates: parent.highlightTemplates,
                isDark: parent.isDark
            )
            relayoutDocument()
        }

        func relayoutDocument() {
            guard let scrollView,
                  let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }

            let clipSize = scrollView.contentView.bounds.size
            guard clipSize.width > 1 else { return }

            let insets = textView.textContainerInset
            let containerWidth = max(40, clipSize.width - insets.width * 2)
            if abs(textContainer.containerSize.width - containerWidth) > 0.5 ||
                textContainer.containerSize.height < CGFloat.greatestFiniteMagnitude / 2 {
                textContainer.containerSize = NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
            }

            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let extraRect = layoutManager.extraLineFragmentRect
            let contentHeight = max(usedRect.maxY, extraRect.maxY)
            let targetHeight = max(clipSize.height, ceil(contentHeight + insets.height * 2 + 12))

            textView.minSize = NSSize(width: clipSize.width, height: clipSize.height)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

            if abs(textView.frame.width - clipSize.width) > 0.5 || abs(textView.frame.height - targetHeight) > 0.5 {
                textView.setFrameSize(NSSize(width: clipSize.width, height: targetHeight))
            }
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        func applyTextAndHighlight(
            _ newText: String,
            language: APICodeLanguage,
            fontSize: CGFloat,
            highlightTemplates: Bool,
            isDark: Bool,
            force: Bool
        ) {
            guard let textView else { return }
            isUpdating = true
            defer { isUpdating = false }

            let didReplaceText = textView.string != newText
            let wasFocused = textView.window?.firstResponder === textView
            let savedSelection = textView.selectedRanges
            if didReplaceText {
                textView.string = newText
            }
            applyHighlightingOnly(
                to: textView,
                language: language,
                fontSize: fontSize,
                highlightTemplates: highlightTemplates,
                isDark: isDark
            )
            relayoutDocument()

            if !force && wasFocused {
                let maxLen = (textView.string as NSString).length
                let clamped = savedSelection.map { val -> NSValue in
                    let r = val.rangeValue
                    let loc = min(r.location, maxLen)
                    let len = min(r.length, max(0, maxLen - loc))
                    return NSValue(range: NSRange(location: loc, length: len))
                }
                if !clamped.isEmpty {
                    textView.selectedRanges = clamped
                }
            } else if didReplaceText && !wasFocused, let scrollView {
                scrollView.contentView.scroll(to: .zero)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }

            lastLanguage = language
            lastIsDark = isDark
            lastFontSize = fontSize
            lastHighlightTemplates = highlightTemplates
        }

        private func applyHighlightingOnly(
            to textView: NSTextView,
            language: APICodeLanguage,
            fontSize: CGFloat,
            highlightTemplates: Bool,
            isDark: Bool
        ) {
            guard let storage = textView.textStorage else { return }
            let code = textView.string
            let nsLen = (code as NSString).length
            let fullRange = NSRange(location: 0, length: nsLen)

            let regularFont = NSFont(name: "SFMono-Regular", size: fontSize)
                ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            let boldFont = NSFont(name: "SFMono-Semibold", size: fontSize)
                ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
            let palette = SyntaxPalette(isDark: isDark)

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3

            textView.typingAttributes = [
                .font: regularFont,
                .foregroundColor: palette.plain,
                .paragraphStyle: paragraph
            ]

            guard nsLen > 0 else { return }

            storage.beginEditing()
            storage.setAttributes(
                [
                    .font: regularFont,
                    .foregroundColor: palette.plain,
                    .paragraphStyle: paragraph
                ],
                range: fullRange
            )

            // Guard performance for huge multi-hundred-KB responses
            if nsLen <= 250_000 {
                let spans = CodeSnapshotEngine.tokenize(code: code, language: language.tokenizerLanguage)
                for span in spans {
                    guard span.range.location >= 0,
                          NSMaxRange(span.range) <= nsLen else { continue }
                    storage.addAttribute(.foregroundColor, value: palette.color(for: span.kind), range: span.range)
                    if span.isBold {
                        storage.addAttribute(.font, value: boldFont, range: span.range)
                    }
                }

                // Highlight `{{variable}}` and `{{$dynamic}}` placeholders distinctly on top
                if highlightTemplates && code.contains("{{") {
                    let matches = Self.templateRegex.matches(in: code, range: fullRange)
                    for m in matches where m.range.length > 0 && NSMaxRange(m.range) <= nsLen {
                        let key = m.numberOfRanges >= 2 ? (code as NSString).substring(with: m.range(at: 1)) : ""
                        let isDynamic = key.hasPrefix("$")
                        let fg = isDynamic ? palette.dynamicVarFG : palette.templateVarFG
                        let bg = isDynamic ? palette.dynamicVarBG : palette.templateVarBG
                        storage.addAttributes(
                            [
                                .foregroundColor: fg,
                                .backgroundColor: bg,
                                .font: boldFont
                            ],
                            range: m.range
                        )
                    }
                }
            }
            storage.endEditing()
        }
    }

    private struct SyntaxPalette {
        let plain: NSColor
        let keyword: NSColor
        let dsl: NSColor
        let actor: NSColor
        let typeName: NSColor
        let property: NSColor
        let string: NSColor
        let number: NSColor
        let tag: NSColor
        let comment: NSColor
        let templateVarFG: NSColor
        let templateVarBG: NSColor
        let dynamicVarFG: NSColor
        let dynamicVarBG: NSColor

        init(isDark: Bool) {
            if isDark {
                plain = NSColor(srgbRed: 0.90, green: 0.93, blue: 0.98, alpha: 1.0)
                keyword = NSColor(srgbRed: 0.78, green: 0.57, blue: 0.98, alpha: 1.0)
                dsl = NSColor(srgbRed: 0.44, green: 0.68, blue: 1.00, alpha: 1.0)
                actor = NSColor(srgbRed: 0.28, green: 0.86, blue: 0.92, alpha: 1.0)
                typeName = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.42, alpha: 1.0)
                property = NSColor(srgbRed: 0.56, green: 0.82, blue: 1.00, alpha: 1.0)
                string = NSColor(srgbRed: 0.56, green: 0.87, blue: 0.55, alpha: 1.0)
                number = NSColor(srgbRed: 0.98, green: 0.68, blue: 0.42, alpha: 1.0)
                tag = NSColor(srgbRed: 0.98, green: 0.52, blue: 0.72, alpha: 1.0)
                comment = NSColor(srgbRed: 0.49, green: 0.55, blue: 0.66, alpha: 1.0)
                templateVarFG = NSColor(srgbRed: 0.30, green: 0.92, blue: 0.96, alpha: 1.0)
                templateVarBG = NSColor(srgbRed: 0.22, green: 0.76, blue: 0.86, alpha: 0.16)
                dynamicVarFG = NSColor(srgbRed: 0.99, green: 0.76, blue: 0.36, alpha: 1.0)
                dynamicVarBG = NSColor(srgbRed: 0.96, green: 0.68, blue: 0.20, alpha: 0.16)
            } else {
                plain = NSColor(srgbRed: 0.11, green: 0.14, blue: 0.20, alpha: 1.0)
                keyword = NSColor(srgbRed: 0.55, green: 0.18, blue: 0.74, alpha: 1.0)
                dsl = NSColor(srgbRed: 0.10, green: 0.38, blue: 0.82, alpha: 1.0)
                actor = NSColor(srgbRed: 0.04, green: 0.48, blue: 0.58, alpha: 1.0)
                typeName = NSColor(srgbRed: 0.66, green: 0.40, blue: 0.04, alpha: 1.0)
                property = NSColor(srgbRed: 0.12, green: 0.44, blue: 0.74, alpha: 1.0)
                string = NSColor(srgbRed: 0.14, green: 0.50, blue: 0.22, alpha: 1.0)
                number = NSColor(srgbRed: 0.76, green: 0.34, blue: 0.06, alpha: 1.0)
                tag = NSColor(srgbRed: 0.78, green: 0.16, blue: 0.44, alpha: 1.0)
                comment = NSColor(srgbRed: 0.44, green: 0.49, blue: 0.58, alpha: 1.0)
                templateVarFG = NSColor(srgbRed: 0.04, green: 0.45, blue: 0.58, alpha: 1.0)
                templateVarBG = NSColor(srgbRed: 0.04, green: 0.56, blue: 0.70, alpha: 0.13)
                dynamicVarFG = NSColor(srgbRed: 0.68, green: 0.38, blue: 0.02, alpha: 1.0)
                dynamicVarBG = NSColor(srgbRed: 0.88, green: 0.55, blue: 0.08, alpha: 0.14)
            }
        }

        func color(for kind: CodeTokenKind) -> NSColor {
            switch kind {
            case .plain: return plain
            case .keyword: return keyword
            case .dsl: return dsl
            case .actor: return actor
            case .typeName: return typeName
            case .property: return property
            case .string: return string
            case .number: return number
            case .tag: return tag
            case .comment: return comment
            }
        }
    }
}
