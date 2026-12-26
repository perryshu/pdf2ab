import AppKit
import SwiftUI

// MARK: - Adding Readings

struct LibraryHelp: View {
    var body: some View {
        HelpPage(
            topic: .library,
            summary: "The Library is the first screen. It lists every reading you have added, newest first, and is where you add new PDFs."
        ) {
            HelpSection(title: "Adding PDFs") {
                HelpPoint("plus.circle", "Click **Add PDFs…** and choose one or more PDF files. Hold ⌘ while clicking to choose several at once.")
                HelpPoint("arrow.down.doc", "Or drag PDFs from the Finder onto the window. The dashed box lights up when you can let go.")
                HelpPoint("hourglass", "While a PDF is read, the app shows its name and “Page 3 of 20”. Pages that are scans, pictures of paper rather than real text, are read with the Mac’s own text recognition. That takes a little longer.")
                HelpPoint("xmark.circle", "**Cancel** stops reading the PDF. With several PDFs it says **Cancel All** and stops the ones still waiting too.")
                HelpText("When one PDF is done, it opens straight away so you can check its text. When you add several, they stay in the list so you can see them all.")
            }
            HelpSection(title: "Adding the same PDF twice") {
                HelpText("If a PDF is the same file as a reading you already have, or has the same name, the app asks what to do:")
                HelpPoint("arrow.triangle.2.circlepath", "**Replace** reads the PDF again and moves the old reading, with your changes to it, to the Trash.")
                HelpPoint("plus.square.on.square", "**Keep Both** adds the new one with a number after its name, such as “Week 3 Reading 2”.")
                HelpPoint("xmark", "**Don’t Add** leaves your readings as they are.")
            }
            HelpSection(title: "Your readings") {
                HelpText("Each reading shows its name, how many pages it has and the day you added it. Click anywhere on the row to open it.")
                HelpText("An orange note such as “**3 things to check**” means the app found places worth a look, such as a page that was hard to read. It goes away once you have dealt with them.")
                HelpPoint("magnifyingglass", "**Search readings** narrows the list to names containing what you type. Click the small ✕ to show them all again.")
                HelpPoint("ellipsis", "The **•••** button on each row has **Rename…**, **Show PDF in Finder** and **Move to Trash…**. Right-clicking the row shows the same choices.")
                HelpText("**Move to Trash…** removes the reading and your changes to it from this list. Your original PDF file is not affected.")
            }
            HelpSection(title: "Names and Dictionary") {
                HelpPoint("person.wave.2", "**Names…** changes how the voice says names and other words, in every reading.")
                HelpPoint("character.book.closed", "**Dictionary…** lists words you have marked as spelled right, so they are not underlined in red.")
            }
            HelpTip("The search box, **Names…** and **Dictionary…** only appear once you have added your first reading.")
            TryIt(instructions: "This is a practice list. Type “week” or “history” in the search box to narrow it, then click the ✕ to clear it.") {
                PracticeLibrary()
            }
            HStack(spacing: 16) {
                HelpLink(.review)
                HelpLink(.checks)
                HelpLink(.names)
                HelpLink(.dictionary)
            }
        }
    }
}

/// A pretend reading list with a working search box.
private struct PracticeLibrary: View {
    private struct PracticeReading: Identifiable {
        let id = UUID()
        var title: String
        var pages: Int
        var added: Date
        var checks: Int
    }

    private let readings = [
        PracticeReading(title: "Week 3: The Industrial Revolution", pages: 24, added: .now, checks: 0),
        PracticeReading(title: "A Short History of Bread", pages: 12, added: .now.addingTimeInterval(-86_400 * 3), checks: 2),
        PracticeReading(title: "Week 2: Early Cities", pages: 38, added: .now.addingTimeInterval(-86_400 * 9), checks: 0),
    ]
    @State private var searchText = ""

    private var shown: [PracticeReading] {
        let search = searchText.trimmingCharacters(in: .whitespaces)
        return search.isEmpty ? readings : readings.filter { $0.title.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your readings")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search readings", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") { searchText = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(width: 220)
                .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary))
            }
            if shown.isEmpty {
                Text("No readings match “\(searchText)”.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                VStack(spacing: 0) {
                    ForEach(shown) { reading in
                        row(reading)
                        if reading.id != shown.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 10).fill(.background))
            }
        }
    }

    private func row(_ reading: PracticeReading) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(reading.title)
                    .font(.headline)
                HStack(spacing: 0) {
                    Text("\(reading.pages) pages · added \(reading.added.formatted(date: .abbreviated, time: .omitted))")
                        .foregroundStyle(.secondary)
                    if reading.checks > 0 {
                        Text(" · ")
                            .foregroundStyle(.secondary)
                        Text("\(reading.checks) things to check")
                            .foregroundStyle(.orange)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Reviewing the Text

struct ReviewHelp: View {
    var body: some View {
        HelpPage(
            topic: .review,
            summary: "Review shows the PDF beside the words that will be read aloud, so you can check that nothing is missing and nothing extra is read."
        ) {
            HelpSection(title: "The two sides") {
                HelpText("The PDF is on the left. On the right is the text that will be read, page by page, in the order it will be read.")
                HelpText("Click a paragraph on either side and the other side follows: clicking the PDF selects that paragraph in the text, and clicking the text outlines it on the PDF.")
                HelpText("Below the PDF you can go up or down a page, type a page number and press Return, zoom out and in, or click **Fit** to fit the page to the width. **Show PDF** in the toolbar hides or shows the PDF.")
            }
            HelpSection(title: "Left out, shown in grey") {
                HelpText("The app leaves out things that should not be read aloud. They stay in the list in grey, with the reason, such as “Left out: Page number”. Reasons include a repeated page header or footer, a page number, a footnote, a table, a figure caption, the table of contents, an index, or a stray mark with nothing to read.")
                HelpPoint("arrow.uturn.backward", "**Restore** puts a grey paragraph back, so it is read aloud.")
                HelpPoint("minus.circle", "**Remove** leaves a paragraph out. It shows “Left out: Removed by you”.")
                HelpPoint("textformat", "The small word above each paragraph, such as **Paragraph**, is a menu. Change it to **Title**, **Heading**, **Paragraph**, **List item** or **Quote**. Headings get a longer pause before them and can start chapters.")
            }
            HelpSection(title: "Changing the text") {
                HelpText("Click a paragraph to select it. Buttons appear below it:")
                HelpPoint("play.fill", "**Listen** reads that paragraph aloud in the audiobook’s voice. Click **Stop** to end it.")
                HelpPoint("pencil", "**Edit Text** lets you retype the paragraph. Double-clicking the paragraph does the same. Press Return or click **Done** to finish, or click **Cancel** (or press Escape) to leave it as it was.")
                HelpPoint("arrow.uturn.backward.circle", "**Undo Edit** appears on a paragraph you have edited and puts back the text from the PDF.")
                HelpPoint("text.badge.plus", "**Add Text Below** adds a new paragraph under this one, for text the app missed. It is marked “Added by you, not in the PDF”.")
                HelpPoint("bookmark", "**Start Chapter Here** makes a new chapter of the audiobook begin with this paragraph.")
                HelpText("At the bottom, **Skip citations such as (Smith, 2020) and [12]** leaves those out of what is read. Other words in brackets are still read. It is off unless you turn it on.")
            }
            HelpSection(title: "Undo and coming back") {
                HStack(spacing: 8) {
                    KeyCap("⌘Z")
                    Text("undoes your last change, and")
                    KeyCap("⇧⌘Z")
                    Text("redoes it. Edit in the menu bar has them too.")
                }
                HelpText("With a paragraph selected, the up and down arrow keys move to the next one, Delete removes or restores it, and Return starts editing it.")
                HelpText("Changes are saved as you go. When you open a reading again, it goes back to the paragraph and PDF page where you left off.")
            }
            HelpTip("A grey paragraph is not lost, only skipped. If the app left out something that should be read, such as a footnote you want, click **Restore**.")
            TryIt(instructions: "Click a paragraph to select it. Restore the grey page number and it would be read aloud; remove it again to leave it out. Select a paragraph that is read and click Listen to hear it.") {
                PracticeReview()
            }
            HStack(spacing: 16) {
                HelpLink(.checks)
                HelpLink(.fixingWords)
                HelpLink(.chapters)
            }
        }
    }
}

/// A few pretend paragraphs that can be selected, removed and restored.
private struct PracticeReview: View {
    private struct PracticeBlock: Identifiable {
        let id: Int
        var kind: String
        var text: String
        /// Why the app left it out, if it did.
        var reason: String?
        var isRemoved: Bool
    }

    private static let start = [
        PracticeBlock(id: 0, kind: "Heading", text: "The Bakers of Ancient Egypt", reason: nil, isRemoved: false),
        PracticeBlock(
            id: 1, kind: "Paragraph",
            text: "Bread was part of every meal. Bakers worked through the night so the loaves were ready by morning.",
            reason: nil, isRemoved: false),
        PracticeBlock(id: 2, kind: "Paragraph", text: "12", reason: "Page number", isRemoved: true),
        PracticeBlock(
            id: 3, kind: "Paragraph", text: "Some loaves were shaped like animals and given as gifts.", reason: nil,
            isRemoved: false),
    ]

    @State private var blocks = start
    @State private var selection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Page 12")
                .font(.subheadline.bold())
                .padding(.vertical, 4)
            ForEach($blocks) { $block in
                row($block)
            }
            Button("Start Over") {
                blocks = Self.start
                selection = nil
            }
            .controlSize(.small)
            .padding(.top, 6)
        }
    }

    private func row(_ block: Binding<PracticeBlock>) -> some View {
        let item = block.wrappedValue
        let isSelected = selection == item.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.isRemoved ? "Left out: \(item.reason ?? "Removed by you")" : item.kind)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(item.isRemoved ? "Restore" : "Remove") {
                    block.wrappedValue.isRemoved.toggle()
                    selection = item.id
                }
                .controlSize(.small)
            }
            Text(item.text)
                .font(item.kind == "Heading" ? .title3.bold() : .body)
                .foregroundStyle(item.isRemoved ? .tertiary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if isSelected && !item.isRemoved {
                HelpListenButton(text: item.text, key: "help-review-\(item.id)")
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { selection = item.id }
    }
}

// MARK: - Things to Check

struct ChecksHelp: View {
    var body: some View {
        HelpPage(
            topic: .checks,
            summary: "Things to check is a short list at the top of the text in Review. It points out places where the app may have got something wrong, so you only need to look there."
        ) {
            HelpSection(title: "What it lists") {
                HelpText("The orange heading says how many there are, such as “4 things to check”. Click it to fold the list away or open it again. When nothing is left it says “Nothing to check”.")
                HelpPoint("doc.questionmark", "**Pages that might be missing text:** printed text on a page that could not be read, pages with many words that are not real words, or a PDF whose text is badly damaged.")
                HelpPoint("doc.viewfinder", "**Scanned pages:** a note that some words were read from pictures of the pages and may be wrong, and lines that were hard to read.")
                HelpPoint("textformat.abc", "**Words that may be misread** on scanned pages, such as “carth” instead of “earth”. Each word is listed once, with how many times it appears.")
                HelpPoint("questionmark.square", "**Paragraphs the app was unsure about,** such as one near the edge of the page that might be a header, or one that is mostly numbers and might be part of a table. The paragraph itself also has a **Looks Fine** button.")
            }
            HelpSection(title: "The buttons") {
                HelpPoint("eye", "**Show Me** goes to the place: it selects the paragraph and outlines it, or the word, on the PDF.")
                HelpPoint("character.cursor.ibeam", "**Change to “earth”** appears when the app has a good guess. It changes that word everywhere on the scanned pages.")
                HelpPoint("checkmark", "**Spelled Right** means the word is correct. It is added to your dictionary and not listed again.")
                HelpPoint("eye.slash", "**Ignore** takes something off the list without changing anything. **Ignore All** does that for everything on the list.")
                HelpPoint("arrow.counterclockwise", "**Show Ignored** brings back what you ignored, each with **Check Again**. **Check All Again** puts all of them back on the list. **Hide Ignored** hides them again.")
                HelpText("After you deal with one, the next one is shown straight away with a coloured border, so you can work down the list.")
            }
            HelpSection(title: "Fixing the text itself") {
                HelpText("Many things go away on their own once you fix them. If a line was hard to read, retype it with **Edit Text** or click **Remove**. If text is missing, type it in with **Add Text Below**.")
                HelpText("The Library shows the same count, such as “3 things to check”, so you can see which readings still need a look.")
            }
            HelpTip("You don’t have to clear the list. If something sounds fine to you, **Ignore** it. The audiobook can be made at any time.")
            TryIt(instructions: "This sentence was read from a pretend scan. Work down the list: change the misread words, and mark “tehom” as Spelled Right, since it is a real Hebrew word.") {
                PracticeChecks()
            }
            HStack(spacing: 16) {
                HelpLink(.fixingWords)
                HelpLink(.dictionary)
                HelpLink(.review)
            }
        }
    }
}

/// A pretend list of misread words over a sentence, working like the real list.
private struct PracticeChecks: View {
    private struct Check: Identifiable, Equatable {
        var id: String { word }
        var word: String
        var suggestion: String?

        var message: String {
            if let suggestion {
                return "Page 1: “\(word)” may be misread. Did you mean “\(suggestion)”?"
            }
            return "Page 1: “\(word)” is not a word the Mac knows and may be misread. "
                + "Fix it if it is wrong, or choose Spelled Right."
        }
    }

    private static let startSentence =
        "In the beginning the carth was without form, and vold; and darkness was upon the face of the dccp, the tehom."
    private let checks = [
        Check(word: "carth", suggestion: "earth"),
        Check(word: "vold", suggestion: "void"),
        Check(word: "dccp", suggestion: "deep"),
        Check(word: "tehom", suggestion: nil),
    ]

    @State private var sentence = startSentence
    /// Words changed or marked as spelled right, so no longer listed.
    @State private var done: Set<String> = []
    @State private var ignored: Set<String> = []
    @State private var current: String?
    @State private var shown: String?
    @State private var showsIgnored = false

    private var open: [Check] { checks.filter { !done.contains($0.word) && !ignored.contains($0.word) } }
    private var ignoredChecks: [Check] { checks.filter { !done.contains($0.word) && ignored.contains($0.word) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(highlighted)
                .font(.title3)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            panel
            Button("Start Over") {
                sentence = Self.startSentence
                done = []
                ignored = []
                current = nil
                shown = nil
                showsIgnored = false
            }
            .controlSize(.small)
        }
    }

    /// The sentence, with words still to check underlined and the one shown marked.
    private var highlighted: AttributedString {
        var text = AttributedString(sentence)
        for check in open {
            if let range = text.range(of: check.word) {
                text[range].underlineStyle = Text.LineStyle(pattern: .solid, color: .red)
            }
        }
        if let shown, let range = text.range(of: shown) {
            text[range].backgroundColor = Color.accentColor.opacity(0.3)
        }
        return text
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if open.isEmpty {
                    Label("Nothing to check", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Label(
                        open.count == 1 ? "1 thing to check" : "\(open.count) things to check",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.headline)
                    .foregroundStyle(.orange)
                }
                Spacer()
                if open.count > 1 {
                    Button("Ignore All") {
                        ignored.formUnion(open.map(\.word))
                        current = nil
                        shown = nil
                    }
                }
                if showsIgnored && !ignoredChecks.isEmpty {
                    Button("Check All Again") { ignored = [] }
                }
                if !ignoredChecks.isEmpty {
                    Button(showsIgnored ? "Hide Ignored" : "Show Ignored (\(ignoredChecks.count))") {
                        showsIgnored.toggle()
                    }
                    .buttonStyle(.link)
                }
            }
            ForEach(open + (showsIgnored ? ignoredChecks : [])) { check in
                row(check)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background))
    }

    private func row(_ check: Check) -> some View {
        let isIgnored = ignored.contains(check.word)
        return VStack(alignment: .leading, spacing: 6) {
            Text(check.message)
                .foregroundStyle(isIgnored ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                if !isIgnored {
                    if let suggestion = check.suggestion {
                        Button("Change to “\(suggestion)”") {
                            act(on: check) {
                                sentence = sentence.replacingOccurrences(of: check.word, with: suggestion)
                                done.insert(check.word)
                            }
                        }
                    }
                    Button("Spelled Right") { act(on: check) { done.insert(check.word) } }
                }
                Button("Show Me") {
                    current = check.word
                    shown = check.word
                }
                Button(isIgnored ? "Check Again" : "Ignore") {
                    if isIgnored {
                        ignored.remove(check.word)
                    } else {
                        act(on: check) { ignored.insert(check.word) }
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if check.word == current && !isIgnored {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.15))
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6))
            }
        }
    }

    /// Deals with one item, then shows the one now in its place, as Review does.
    private func act(on check: Check, _ change: () -> Void) {
        let before = open.map(\.word)
        change()
        let now = open
        guard let index = before.firstIndex(of: check.word), !now.isEmpty else {
            current = nil
            shown = nil
            return
        }
        current = now[min(index, now.count - 1)].word
        shown = current
    }
}

// MARK: - Fixing Words

struct FixingWordsHelp: View {
    var body: some View {
        HelpPage(
            topic: .fixingWords,
            summary: "Fix a single word with a click, or retype a whole paragraph, so the audiobook reads what the page really says."
        ) {
            HelpSection(title: "Red underlines") {
                HelpText("On scanned pages, and on pages with many words that are not real words, the app underlines in red every word the Mac doesn’t know. Most are misread words. Some are names or special terms that are spelled right.")
                HelpText("Words you have added to your dictionary are never underlined.")
            }
            HelpSection(title: "Changing one word") {
                HelpPoint("cursorarrow.click", "**Click an underlined word.** A small box opens with the word ready to retype and the Mac’s suggestions below. Click a suggestion, or type the right word and click **Change**. **Add to Dictionary** keeps the word as it is and stops underlining it.")
                HelpPoint("cursorarrow.click.2", "**Right-click any word,** underlined or not. For a misspelled word you see the Mac’s guesses at the top; click one to use it. You also get **Edit Word…** to retype it, **Change How “word” Is Said…** to fix how the voice says it, and, for an underlined word, **Add “word” to Dictionary**.")
                HelpText("These change only the one word you clicked. On scanned pages, **Change to “word”** in Things to check changes that word everywhere it appears.")
            }
            HelpSection(title: "Changing a whole paragraph") {
                HelpText("Double-click a paragraph, or select it and click **Edit Text**, to retype any of it. Spelling is checked while you type, and you can right-click a misspelled word for suggestions or **Add “word” to Dictionary**.")
                HelpText("Press Return or click **Done** to finish. Press Escape or click **Cancel** to leave it as it was. An edited paragraph is marked “Edited”, and **Undo Edit** puts back the text from the PDF.")
                HelpText("When a selected paragraph has underlined words, an **Add to Dictionary** menu below it lets you mark them as spelled right one at a time or all together.")
            }
            HelpTip("Spelling only changes what is read. If a name is spelled right but the voice says it wrong, use **Change How “word” Is Said…** instead of changing the word.")
            TryIt(instructions: "Click an underlined word to fix it, or right-click a word for more choices. “Okonkwo” is a name and spelled right: right-click it and add it to the dictionary. Double-click the sentence to retype all of it.") {
                PracticeWords()
            }
            HStack(spacing: 16) {
                HelpLink(.dictionary)
                HelpLink(.names)
                HelpLink(.checks)
            }
        }
    }
}

/// A sentence shown the way Review shows text, with its misspelled words underlined. Words
/// added to the dictionary here are only remembered for this practice.
private struct PracticeWords: View {
    private struct WordEdit: Identifiable {
        let id = UUID()
        var range: NSRange
        var word: String
        var rect: CGRect
    }

    private static let start = "Please bring the libary book back before the end of the semster, and thank Professor Okonkwo."

    @State private var sentence = start
    @State private var accepted: Set<String> = []
    @State private var wordEdit: WordEdit?
    @State private var wordDraft = ""
    @State private var editing = false
    @State private var draft = ""
    @State private var note: String?

    private let font = NSFont.preferredFont(forTextStyle: .body)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if editing {
                    VStack(alignment: .leading, spacing: 8) {
                        BlockEditor(
                            text: $draft, font: font, knownWords: accepted, onCommit: commit,
                            onCancel: { editing = false },
                            onAddToDictionary: { accepted.insert($0.lowercased()) }
                        )
                        .padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor))
                        HStack {
                            Button("Cancel") { editing = false }
                                .keyboardShortcut(.cancelAction)
                            Button("Done", action: commit)
                                .buttonStyle(.borderedProminent)
                            Text("Return to finish")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    BlockText(
                        text: sentence, font: font, color: .labelColor,
                        underlined: Quality.unknownWordRanges(in: sentence, known: accepted, includingCapitalized: true),
                        knownWords: accepted, onClick: {},
                        onDoubleClick: {
                            draft = sentence
                            editing = true
                        },
                        onEditWord: { range, rect in startWordEdit(range, rect) },
                        onReplaceWord: replace,
                        onAddToDictionary: { word in
                            accepted.insert(word.lowercased())
                            note = "“\(word)” is now treated as spelled right in this practice."
                        },
                        onPronounce: { word in
                            note = "In a reading, this opens Names, where you can type how “\(word)” sounds and hear it."
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .popover(
                        item: $wordEdit, attachmentAnchor: .rect(.rect(wordEdit?.rect ?? .zero)), arrowEdge: .bottom
                    ) { edit in
                        wordEditor(edit)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            if let note {
                Label(note, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Start Over") {
                sentence = Self.start
                accepted = []
                editing = false
                wordEdit = nil
                note = nil
            }
            .controlSize(.small)
        }
    }

    private func startWordEdit(_ range: NSRange, _ rect: CGRect) {
        let text = sentence as NSString
        guard NSMaxRange(range) <= text.length else { return }
        let word = text.substring(with: range)
        wordDraft = word
        wordEdit = WordEdit(range: range, word: word, rect: rect)
    }

    private func wordEditor(_ edit: WordEdit) -> some View {
        let guesses =
            NSSpellChecker.shared.guesses(
                forWordRange: NSRange(location: 0, length: (edit.word as NSString).length), in: edit.word,
                language: "en", inSpellDocumentWithTag: 0) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Text("Change “\(edit.word)” to:")
                .font(.headline)
            TextField("Word", text: $wordDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { applyWordEdit(edit) }
            if !guesses.isEmpty {
                Text("Suggestions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(guesses.prefix(5), id: \.self) { guess in
                        Button(guess) {
                            wordDraft = guess
                            applyWordEdit(edit)
                        }
                        .buttonStyle(.link)
                    }
                }
            }
            HStack {
                Button("Add to Dictionary") {
                    accepted.insert(edit.word.lowercased())
                    note = "“\(edit.word)” is now treated as spelled right in this practice."
                    wordEdit = nil
                }
                Spacer()
                Button("Cancel") { wordEdit = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Change") { applyWordEdit(edit) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(wordDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func applyWordEdit(_ edit: WordEdit) {
        let word = wordDraft.trimmingCharacters(in: .whitespaces)
        wordEdit = nil
        guard !word.isEmpty, word != edit.word else { return }
        replace(edit.range, with: word)
    }

    private func replace(_ range: NSRange, with word: String) {
        let text = sentence as NSString
        guard NSMaxRange(range) <= text.length else { return }
        sentence = text.replacingCharacters(in: range, with: word)
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = false
        if !text.isEmpty { sentence = text }
    }
}
