import AppKit
import SwiftUI

/// A block's text as shown in Review. A Mac text view rather than SwiftUI text, because
/// SwiftUI cannot tell which word was clicked: a click on an underlined word edits just
/// that word, a right-click offers spelling suggestions, and a double-click edits the block.
struct BlockText: NSViewRepresentable {
    let text: String
    let font: NSFont
    let color: NSColor
    /// Words to underline in red, in UTF-16 offsets.
    let underlined: [NSRange]
    /// Matches from the find bar, shaded, and the one being shown, shaded more strongly.
    var found: [NSRange] = []
    var currentFound: NSRange?
    /// The word clicked on the PDF, shaded so it can be found in the text.
    var markedWord: NSRange? = nil
    let knownWords: Set<String>
    var onClick: () -> Void
    var onDoubleClick: () -> Void
    /// A word to change, and where it sits in this view (top-left origin).
    var onEditWord: (NSRange, CGRect) -> Void
    var onReplaceWord: (NSRange, String) -> Void
    var onAddToDictionary: (String) -> Void
    /// A word whose pronunciation to change.
    var onPronounce: (String) -> Void = { _ in }

    func makeNSView(context: Context) -> ClickableTextView {
        let view = ClickableTextView()
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        // SwiftUI sets the size; a text view that also resizes itself to fit can make the
        // list measure rows forever while scrolling fast.
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        return view
    }

    func updateNSView(_ view: ClickableTextView, context: Context) {
        let attributed = NSMutableAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: color])
        for range in underlined where NSMaxRange(range) <= attributed.length {
            attributed.addAttributes(
                [.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.systemRed], range: range)
        }
        if let markedWord, NSMaxRange(markedWord) <= attributed.length {
            attributed.addAttribute(
                .backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.3), range: markedWord)
        }
        for range in found where NSMaxRange(range) <= attributed.length {
            attributed.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.3), range: range)
        }
        if let range = currentFound, NSMaxRange(range) <= attributed.length {
            // Black stays readable on the bright yellow in dark mode too.
            attributed.addAttributes([.backgroundColor: NSColor.findHighlightColor, .foregroundColor: NSColor.black], range: range)
        }
        if view.attributedString() != attributed {
            view.textStorage?.setAttributedString(attributed)
        }
        view.underlined = underlined
        view.knownWords = knownWords
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.onEditWord = onEditWord
        view.onReplaceWord = onReplaceWord
        view.onAddToDictionary = onAddToDictionary
        view.onPronounce = onPronounce
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ClickableTextView, context: Context) -> CGSize? {
        let width = measuringWidth(proposal)
        return CGSize(width: width, height: TextMeasure.height(of: view.attributedString(), width: width))
    }
}

final class ClickableTextView: NSTextView {
    var underlined: [NSRange] = []
    var knownWords: Set<String> = []
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onEditWord: (NSRange, CGRect) -> Void = { _, _ in }
    var onReplaceWord: (NSRange, String) -> Void = { _, _ in }
    var onAddToDictionary: (String) -> Void = { _ in }
    var onPronounce: (String) -> Void = { _ in }

    // A text view that cannot be selected passes clicks through; this one handles them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDoubleClick()
            return
        }
        onClick()
        let point = convert(event.locationInWindow, from: nil)
        if let index = characterIndex(at: point), let range = underlined.first(where: { NSLocationInRange(index, $0) }) {
            onEditWord(range, rect(for: range))
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = characterIndex(at: point) else { return nil }
        let range = selectionRange(forProposedRange: NSRange(location: index, length: 0), granularity: .selectByWord)
        let string = self.string as NSString
        guard range.length > 0, NSMaxRange(range) <= string.length else { return nil }
        let word = string.substring(with: range)
        guard word.contains(where: \.isLetter) else { return nil }

        let menu = NSMenu()
        let checker = NSSpellChecker.shared
        let misspelled = !knownWords.contains(word.lowercased())
            && checker.checkSpelling(of: word, startingAt: 0).location != NSNotFound
        if misspelled {
            let guesses = checker.guesses(
                forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: "en",
                inSpellDocumentWithTag: 0) ?? []
            if guesses.isEmpty {
                menu.addItem(withTitle: "No Suggestions", action: nil, keyEquivalent: "")
            }
            for guess in guesses.prefix(6) {
                menu.addItem(ClosureMenuItem(title: guess) { [weak self] in self?.onReplaceWord(range, guess) })
            }
            menu.addItem(.separator())
        }
        menu.addItem(ClosureMenuItem(title: "Edit Word…") { [weak self] in
            guard let self else { return }
            self.onEditWord(range, self.rect(for: range))
        })
        menu.addItem(ClosureMenuItem(title: "Change How “\(word)” Is Said…") { [weak self] in
            self?.onPronounce(word)
        })
        if misspelled {
            menu.addItem(ClosureMenuItem(title: "Add “\(word)” to Dictionary") { [weak self] in
                self?.onAddToDictionary(word)
            })
        }
        onClick()
        return menu
    }

    /// The character under a point, or nil between or beyond the words.
    private func characterIndex(at point: CGPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer, !string.isEmpty else { return nil }
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: local, in: container)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local)
        else { return nil }
        return layout.characterIndexForGlyph(at: glyph)
    }

    private func rect(for range: NSRange) -> CGRect {
        guard let layout = layoutManager, let container = textContainer else { return .zero }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}

/// The editor for a block, with the Mac's own spell checking: misspelled words are
/// underlined and right-clicking one offers suggestions. Words in the app's dictionary are
/// not underlined. Return finishes and Escape cancels.
struct BlockEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let knownWords: Set<String>
    var onCommit: () -> Void
    var onCancel: () -> Void
    var onAddToDictionary: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let view = FocusingTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = font
        view.textColor = .labelColor
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.isContinuousSpellCheckingEnabled = true
        view.isGrammarCheckingEnabled = false
        // Suggestions only when asked for; never change words while typing.
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.string = text
        NSSpellChecker.shared.setIgnoredWords(Array(knownWords), inSpellDocumentWithTag: view.spellCheckerDocumentTag)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        if view.string != text { view.string = text }
        if view.font != font { view.font = font }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        let width = measuringWidth(proposal)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        let height = TextMeasure.height(of: view.attributedString(), width: width)
        return CGSize(width: width, height: max(height, ceil(lineHeight * 2)))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BlockEditor

        /// Typing has its own undo, so ⌘Z while editing undoes only typing, and nothing is
        /// left in the window's undo once the editor is gone.
        private let typingUndo = UndoManager()

        init(_ parent: BlockEditor) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { typingUndo }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onCommit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }

        /// Swaps "Learn Spelling", which changes the whole Mac's dictionary, for the app's own.
        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
            let learn = NSSelectorFromString("learnSpelling:")
            guard let index = menu.items.firstIndex(where: { $0.action == learn }) else { return menu }
            menu.removeItem(at: index)
            let range = view.selectionRange(
                forProposedRange: NSRange(location: charIndex, length: 0), granularity: .selectByWord)
            let string = view.string as NSString
            guard range.length > 0, NSMaxRange(range) <= string.length else { return menu }
            let word = string.substring(with: range)
            let item = ClosureMenuItem(title: "Add “\(word)” to Dictionary") { [weak self, weak view] in
                guard let self, let view else { return }
                self.parent.onAddToDictionary(word)
                NSSpellChecker.shared.setIgnoredWords(
                    Array(self.parent.knownWords) + [word.lowercased(), word],
                    inSpellDocumentWithTag: view.spellCheckerDocumentTag)
                view.checkTextInDocument(nil)
            }
            menu.insertItem(item, at: index)
            return menu
        }
    }
}

/// Takes the keyboard as soon as it is on screen, with the cursor at the end.
private final class FocusingTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // After SwiftUI has finished placing the view, or it takes the focus back.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === window else { return }
            window.makeFirstResponder(self)
            self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
        }
    }
}

/// The width to lay text out at for a size SwiftUI proposes, which may be open-ended.
private func measuringWidth(_ proposal: ProposedViewSize) -> CGFloat {
    guard let width = proposal.width, width.isFinite else { return 400 }
    return max(width, 1)
}

/// Measures text away from the views that show it, so asking for a size never changes a
/// view's layout. Answers are remembered because SwiftUI asks for the same sizes repeatedly.
@MainActor private enum TextMeasure {
    private static let storage = NSTextStorage()
    private static let layout = NSLayoutManager()
    private static let container: NSTextContainer = {
        let container = NSTextContainer()
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return container
    }()
    private struct Key: Hashable {
        var text: NSAttributedString
        var width: CGFloat
    }
    private static var heights: [Key: CGFloat] = [:]

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let key = Key(text: text.copy() as? NSAttributedString ?? text, width: width)
        if let height = heights[key] { return height }
        if heights.count > 2000 { heights.removeAll() }
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        storage.setAttributedString(text)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        heights[key] = height
        return height
    }
}

/// A menu item that runs a closure, for menus built in code.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("Not used from storyboards")
    }

    @objc private func run() { handler() }
}
