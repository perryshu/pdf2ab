import CoreGraphics
import Foundation
import Observation

/// A piece of a reading in reading order: a heading, paragraph, list item and so on.
struct Block: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case title, heading, paragraph, listItem, quote

        var label: String {
            switch self {
            case .title: return "Title"
            case .heading: return "Heading"
            case .paragraph: return "Paragraph"
            case .listItem: return "List item"
            case .quote: return "Quote"
            }
        }
    }

    /// Why a block is left out of the audio by default. Every removal can be undone in Review.
    enum Removal: String, Codable, Sendable {
        case header, footer, pageNumber, footnote, table, figure, contents, index, strayMark

        var reason: String {
            switch self {
            case .header: return "Repeated page header"
            case .footer: return "Repeated page footer"
            case .pageNumber: return "Page number"
            case .footnote: return "Footnote"
            case .table: return "Table"
            case .figure: return "Figure caption"
            case .contents: return "Table of contents"
            case .index: return "Index"
            case .strayMark: return "Stray mark, nothing to read"
            }
        }
    }

    var id = UUID()
    /// Zero-based index of the page the block starts on.
    var page: Int
    /// Position on `page`, in PDF points with the origin at the bottom left.
    var bounds: CGRect
    var fontSize: Double
    /// The text as extracted and cleaned. Corrections go in `editedText`.
    var text: String
    var kind: Kind
    /// Set by the cleaner; the person can override it with `removedByUser`.
    var removal: Removal?
    /// Set when the cleaner kept a block it was unsure about, shown in Review.
    var flag: String?
    /// True when the page had no text layer and was read with OCR.
    var fromOCR = false
    /// Where the text goes on after a page or column break. Optional so readings saved
    /// before it existed still load.
    var continuations: [Region]?

    struct Region: Codable, Hashable, Sendable {
        var page: Int
        var bounds: CGRect
    }

    /// Every place on the PDF where the block is printed.
    var regions: [Region] { [Region(page: page, bounds: bounds)] + (continuations ?? []) }

    // The person's choices in Review, kept apart from what the cleaner found so they
    // survive if the cleanup rules change.

    /// Nil follows the cleaner.
    var removedByUser: Bool?
    /// Nil when the text has not been corrected.
    var editedText: String?
    var flagDismissed = false
    /// Text the person typed in because extraction missed it.
    var addedByUser = false
    /// Nil follows the kind: titles and headings start chapters. Optional, like the
    /// other choices below, so readings saved before them still open.
    var chapterStart: Bool?
    /// A chapter name other than the text read aloud.
    var chapterTitle: String?

    var startsChapter: Bool { chapterStart ?? (kind == .title || kind == .heading) }

    var isRemoved: Bool { removedByUser ?? (removal != nil) }

    /// The text as it will be read.
    var currentText: String { editedText ?? text }

    var removalReason: String? {
        guard isRemoved else { return nil }
        return removal?.reason ?? "Removed by you"
    }
}

/// One PDF and everything decided about it in Review. Saved as JSON.
struct Reading: Codable, Equatable, Identifiable, Sendable {
    /// Raise when the saved format changes, and keep decoding older versions.
    static let currentFormatVersion = 1

    var formatVersion = Reading.currentFormatVersion
    var id = UUID()
    var title: String
    var added = Date()
    var pageCount: Int
    var scannedPages: [Int]
    var blocks: [Block]
    var issues: [Quality.Issue]
    var removesCitations = false
    /// Where the PDF was added from, for Show in Finder. Optional so readings saved before
    /// it still open.
    var originalPath: String?
    /// The last audiobook made, and the plan signature it was made from, to tell whether
    /// later changes are missing from it.
    var audiobookFileName: String?
    var audiobookSignature: String?
    /// The last audiobook made from only some chapters. Kept apart so making one never
    /// replaces the audiobook of the whole reading.
    var partAudiobookFileName: String?
    var partAudiobookSignature: String?
    /// Chapters, by the id of the block that starts them, to leave out of the audiobook.
    var excludedChapters: Set<UUID>?
    /// Possibly misread words the person chose to leave as they are in this reading.
    var ignoredWords: Set<String>?

    var spokenText: String { Cleaner.spokenText(of: blocks, removingCitations: removesCitations) }

    /// The blocks that will be read, with the text as it will be read.
    var spokenBlocks: [(block: Block, text: String)] {
        blocks.filter { !$0.isRemoved }.compactMap { block in
            var text = block.currentText
            if removesCitations { text = Cleaner.removingCitations(from: text) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (block, text)
        }
    }

    struct ChapterMark: Equatable, Sendable {
        /// The block the chapter starts with; also the chapter's id.
        var blockID: UUID
        var title: String
        /// True when made every few pages because nothing marks where chapters start.
        var fromPages: Bool
    }

    /// A heading names its chapter; a paragraph marked as a chapter start lends its first words.
    private static func chapterName(_ text: String, of block: Block) -> String {
        guard block.kind != .title, block.kind != .heading else { return text }
        let words = text.split(whereSeparator: \.isWhitespace)
        return words.count <= 8 ? text : words.prefix(8).joined(separator: " ") + "…"
    }

    /// Without marked chapters, one starts every this many pages, so a player can still skip around.
    static let pagesPerChapter = 5

    /// Where chapters start, in reading order. Headings and blocks the person marked start
    /// chapters, and anything before the first one is a chapter named after the reading.
    var chapterMarks: [ChapterMark] {
        let spoken = spokenBlocks
        guard let first = spoken.first?.block else { return [] }
        let starts = Set(spoken.indices.filter { spoken[$0].block.startsChapter })
        // Headings straight after another chapter start, such as an author line under the
        // title or "Chapter 1" under "Part One", join that chapter. Chapters the person
        // marked always count.
        let marked = spoken.enumerated().filter { item in
            starts.contains(item.offset)
                && (item.element.block.chapterStart == true || !starts.contains(item.offset - 1))
        }
        if marked.contains(where: { $0.offset > 0 }) {
            var marks = marked.map { item in
                ChapterMark(
                    blockID: item.element.block.id,
                    title: item.element.block.chapterTitle ?? Self.chapterName(item.element.text, of: item.element.block),
                    fromPages: false)
            }
            if marked.first?.offset != 0 {
                marks.insert(ChapterMark(blockID: first.id, title: first.chapterTitle ?? title, fromPages: false), at: 0)
            }
            return marks
        }
        if pageCount <= Self.pagesPerChapter {
            return [ChapterMark(blockID: first.id, title: first.chapterTitle ?? title, fromPages: true)]
        }
        var marks: [ChapterMark] = []
        var group = -1
        for (index, item) in spoken.enumerated() where item.block.page / Self.pagesPerChapter != group {
            group = item.block.page / Self.pagesPerChapter
            // A break the person removed joins these pages to the chapter before.
            guard index == 0 || item.block.chapterStart != false else { continue }
            let firstPage = group * Self.pagesPerChapter + 1
            let lastPage = min(firstPage + Self.pagesPerChapter - 1, pageCount)
            let pages = firstPage == lastPage ? "Page \(firstPage)" : "Pages \(firstPage)–\(lastPage)"
            marks.append(ChapterMark(blockID: item.block.id, title: item.block.chapterTitle ?? pages, fromPages: true))
        }
        return marks
    }

    static func decode(from data: Data) throws -> Reading {
        struct Version: Decodable { var formatVersion: Int }
        let version = try JSONDecoder().decode(Version.self, from: data).formatVersion
        guard version <= currentFormatVersion else { throw LibraryError.newerVersion }
        return try JSONDecoder().decode(Reading.self, from: data)
    }

    /// Readings downloaded from course sites often have web-encoded names such as
    /// "Clowney%2C+The+Glory+of+the+Coming+Lord".
    static func title(fromFileName name: String) -> String {
        var title = name
        if title.contains("%"), let decoded = title.removingPercentEncoding { title = decoded }
        if !title.contains(" "), title.contains("+") { title = title.replacingOccurrences(of: "+", with: " ") }
        return title.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Editing

    func index(of block: UUID) -> Int? { blocks.firstIndex { $0.id == block } }

    mutating func setRemoved(_ removed: Bool, block id: UUID) {
        guard let index = index(of: id) else { return }
        blocks[index].removedByUser = removed == (blocks[index].removal != nil) ? nil : removed
    }

    mutating func setText(_ text: String, block id: UUID) {
        guard let index = index(of: id) else { return }
        if blocks[index].addedByUser {
            blocks[index].text = text
        } else {
            blocks[index].editedText = text == blocks[index].text ? nil : text
        }
    }

    mutating func revertText(block id: UUID) {
        guard let index = index(of: id) else { return }
        blocks[index].editedText = nil
    }

    mutating func setKind(_ kind: Block.Kind, block id: UUID) {
        guard let index = index(of: id) else { return }
        blocks[index].kind = kind
    }

    mutating func setChapterStart(_ starts: Bool, block id: UUID) {
        guard let index = index(of: id) else { return }
        blocks[index].chapterStart = starts
    }

    /// A blank name goes back to the default: the heading's text, or the reading's title.
    mutating func renameChapter(_ title: String, block id: UUID) {
        guard let index = index(of: id) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        blocks[index].chapterTitle = trimmed.isEmpty ? nil : trimmed
    }

    mutating func setChapter(_ id: UUID, included: Bool) {
        var excluded = excludedChapters ?? []
        if included { excluded.remove(id) } else { excluded.insert(id) }
        excludedChapters = excluded.isEmpty ? nil : excluded
    }

    /// Adds an empty block after `id` for text that extraction missed, and returns its id.
    @discardableResult
    mutating func addBlock(after id: UUID) -> UUID? {
        guard let index = index(of: id) else { return nil }
        let previous = blocks[index]
        let block = Block(
            page: previous.page, bounds: previous.bounds, fontSize: previous.fontSize, text: "", kind: .paragraph,
            addedByUser: true)
        blocks.insert(block, at: index + 1)
        return block.id
    }

    /// Only text the person added can be deleted; anything extracted is removed instead,
    /// so it can always be restored.
    mutating func deleteAddedBlock(_ id: UUID) {
        guard let index = index(of: id), blocks[index].addedByUser else { return }
        blocks.remove(at: index)
    }

    // MARK: - Things to check

    struct CheckItem: Identifiable, Hashable {
        enum Source: Hashable {
            case issue(UUID)
            case flag(UUID)
            case word(String)
        }

        var id: Source
        var message: String
        /// Where "Show me" goes: an area to outline, a block, or else the first page.
        var region: Block.Region?
        var blockID: UUID?
        var page: Int?
        var isIgnored: Bool
        /// For a possibly misread word: the word, and what it probably should be.
        var word: String?
        var suggestion: String?
        /// The general note that a PDF is a scan, which the word list makes unneeded.
        var isScanNote = false

        /// The item to show after one is dealt with: the one now in its place, or the last
        /// if it was at the end. Several can go at once, such as a word fixed everywhere.
        static func next(after acted: Source, in before: [Source], now open: [CheckItem]) -> CheckItem? {
            guard let index = before.firstIndex(of: acted), !open.isEmpty else { return nil }
            return open[min(index, open.count - 1)]
        }
    }

    /// Document and page problems first, then blocks the cleaner was unsure about.
    var checkItems: [CheckItem] {
        let problems = issues.filter { $0.status != .fixed }.map {
            var item = CheckItem(
                id: .issue($0.id), message: $0.message, region: $0.regions?.first, blockID: nil, page: $0.pages.first,
                isIgnored: $0.status == .ignored)
            if case .scanned = $0.kind { item.isScanNote = true }
            return item
        }
        let flags = blocks.filter { $0.flag != nil && !$0.isRemoved }.map { block in
            let words = block.currentText.split(separator: " ").prefix(8).joined(separator: " ")
            return CheckItem(
                id: .flag(block.id), message: "Page \(block.page + 1): \(block.flag ?? "") “\(words)…”",
                region: nil, blockID: block.id, page: block.page, isIgnored: block.flagDismissed)
        }
        return problems + flags
    }

    func checkItems(for words: [Quality.WordCheck]) -> [CheckItem] {
        let ignored = ignoredWords ?? []
        return words.map { check in
            let times = check.count > 1 ? " (\(check.count) times)" : ""
            let message =
                if let suggestion = check.suggestion {
                    "Page \(check.page + 1): “\(check.word)”\(times) may be misread. Did you mean “\(suggestion)”?"
                } else {
                    "Page \(check.page + 1): “\(check.word)”\(times) is not a word the Mac knows and may be misread. "
                        + "Fix it if it is wrong, or choose Spelled Right."
                }
            return CheckItem(
                id: .word(check.word), message: message, region: nil, blockID: check.blockID, page: check.page,
                isIgnored: ignored.contains(check.word), word: check.word, suggestion: check.suggestion)
        }
    }

    /// Everything in Review's list of things to check: the reading's problems, then words on
    /// scanned pages that may be misread. Once there are words to check, the general note that
    /// the PDF is a scan says nothing more.
    @MainActor func allCheckItems(known: Set<String>) -> [CheckItem] {
        let words = checkItems(
            for: Quality.wordChecks(in: blocks, scannedPages: Set(scannedPages), known: known))
        var items = checkItems
        if words.contains(where: { !$0.isIgnored }) { items.removeAll(where: \.isScanNote) }
        return items + words
    }

    /// Changes a misread word everywhere it is read from a scanned page, as a whole word or
    /// with an ending such as "’s". Returns the pages changed.
    mutating func replaceScannedWord(_ word: String, with replacement: String) -> Set<Int> {
        let pattern = "(?<![\\p{L}'’])" + NSRegularExpression.escapedPattern(for: word) + "(?!\\p{L})"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let scanned = Set(scannedPages)
        let template = NSRegularExpression.escapedTemplate(for: replacement)
        var pages = Set<Int>()
        for block in blocks where !block.isRemoved && scanned.contains(block.page) {
            let text = block.currentText
            let changed = regex.stringByReplacingMatches(
                in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
            guard changed != text else { continue }
            setText(changed, block: block.id)
            pages.insert(block.page)
        }
        return pages
    }

    mutating func setIgnored(_ ignored: Bool, check: CheckItem.Source) {
        switch check {
        case .issue(let id):
            guard let index = issues.firstIndex(where: { $0.id == id }) else { return }
            issues[index].status = ignored ? .ignored : .open
        case .flag(let id):
            guard let index = index(of: id) else { return }
            blocks[index].flagDismissed = ignored
        case .word(let word):
            var words = ignoredWords ?? []
            if ignored { words.insert(word) } else { words.remove(word) }
            ignoredWords = words
        }
    }

    /// After an edit, a page that no longer looks damaged leaves its issue; an issue with no
    /// pages left is fixed.
    mutating func recheck(page: Int, count: Quality.PageCount) {
        // A doubtful line is dealt with once its words are no longer read aloud: edited or
        // removed, and back if they are restored. Its last word is left out because joining
        // lines can change it.
        let spoken = blocks.filter { $0.page == page && !$0.isRemoved }.map(\.currentText).joined(separator: " ")
        for index in issues.indices where issues[index].status != .ignored && issues[index].pages == [page] {
            guard case .doubtfulLine(let text) = issues[index].kind else { continue }
            let start = text.split(whereSeparator: \.isWhitespace).dropLast().joined(separator: " ")
            issues[index].status = spoken.contains(start.isEmpty ? text : start) ? .open : .fixed
        }
        guard !Quality.isDamaged(count) else { return }
        for index in issues.indices
        where issues[index].kind == .damagedPages && issues[index].status != .fixed && issues[index].pages.contains(page) {
            issues[index].pages.removeAll { $0 == page }
            if issues[index].pages.isEmpty { issues[index].status = .fixed }
        }
    }

    /// Pages where words the spell checker does not know are underlined, so the person can
    /// see what a warning is about.
    /// Scanned pages too, where a misread word is the usual cause.
    var underlinedPages: Set<Int> {
        let open = issues.filter { $0.status == .open }
        if open.contains(where: { $0.kind.isWholeDocument }) { return Set(blocks.map(\.page)) }
        return Set(open.filter { $0.kind == .damagedPages }.flatMap(\.pages)).union(scannedPages)
    }
}

enum LibraryError: LocalizedError {
    case newerVersion
    case cannotSave
    case cannotTrash

    var errorDescription: String? {
        switch self {
        case .newerVersion:
            return "This reading was saved by a newer version of the app. Update the app to open it."
        case .cannotSave:
            return "Your changes could not be saved. Check that your Mac has free space, then try again."
        case .cannotTrash:
            return "This reading could not be moved to the Trash. Quit the app, open it again, and try once more."
        }
    }
}

/// Where Review was left for a reading, so reopening it returns there. Kept in user defaults
/// rather than the reading's file so moving around never rewrites the reading or becomes an
/// undo step, and losing it only means starting at the top.
struct ReviewPosition: Codable, Equatable {
    var blockID: UUID?
    var pdfPage: Int
    /// Nil when the PDF fits the width.
    var pdfScale: Double?

    private static func key(_ readingID: UUID) -> String { "reviewPosition.\(readingID.uuidString)" }

    static func load(for readingID: UUID, from defaults: UserDefaults = .standard) -> ReviewPosition? {
        guard let data = defaults.data(forKey: key(readingID)) else { return nil }
        return try? JSONDecoder().decode(ReviewPosition.self, from: data)
    }

    func save(for readingID: UUID, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(readingID))
    }

    static func forget(_ readingID: UUID, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(readingID))
    }
}

/// How to say a word everywhere it is read aloud, in every reading.
struct Pronunciation: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    /// As typed, such as "Siobhan".
    var word: String
    /// A spelling of how it sounds, such as "shiv awn".
    var soundsLike: String
    /// What the voice reads instead, made from `soundsLike` by the voice's own rules.
    var phonemes: String

    /// The form the voice looks words up by: lowercased letters, digits and apostrophes.
    static func key(_ word: String) -> String {
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: "'"))
        let scalars = word.lowercased().replacingOccurrences(of: "’", with: "'").unicodeScalars.filter(allowed.contains)
        return String(String.UnicodeScalarView(scalars))
    }

    /// One word of letters, with apostrophes only inside, like "O’Brien". The voice
    /// reads word by word, so a phrase could never match.
    static func isWord(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let first = text.first, let last = text.last, first.isLetter, last.isLetter else { return false }
        return text.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
    }

    /// The saved pronunciations a text uses, one line each, so speech saved for the text is
    /// made again only when one of these changes. A word with "’s" counts as the word.
    static func used(in text: String, from lexicon: [String: String]) -> String {
        guard !lexicon.isEmpty else { return "" }
        var words = Set<String>()
        for token in text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }) {
            let word = key(String(token))
            words.insert(word)
            if word.hasSuffix("'s") { words.insert(String(word.dropLast(2))) }
        }
        return lexicon.keys.filter(words.contains).sorted().map { "\($0)=\(lexicon[$0] ?? "")" }
            .joined(separator: "\n")
    }
}

/// The readings saved in Application Support, one folder each with the PDF and its JSON.
@MainActor @Observable final class Library {
    private(set) var readings: [Reading] = []
    /// Words the person told the app are spelled right, lowercased. Shared by all readings.
    private(set) var dictionary: Set<String> = []
    /// How to say names and other words, shared by all readings, sorted by word.
    private(set) var pronunciations: [Pronunciation] = []
    /// Plain-English notes about saved readings that could not be opened.
    private(set) var loadProblems: [String] = []
    var saveError: String?
    /// The reading whose audiobook is being made, so its saved speech is not deleted meanwhile.
    var creatingAudiobook: UUID?
    /// Goes up each time saved speech is deleted, so screens that count it look again.
    private(set) var savedSpeechChanges = 0

    let folder: URL

    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "ReadingAudiobook/Readings", directoryHint: .isDirectory)
    }

    init(folder: URL = Library.defaultFolder) {
        self.folder = folder
        load()
        loadDictionary()
        loadPronunciations()
    }

    // MARK: - Dictionary

    private struct SavedDictionary: Codable {
        var version = 1
        var words: [String]
    }

    private var dictionaryURL: URL { folder.appending(path: "Dictionary.json") }

    /// Words worth adding from any text, such as a pasted list or a file: runs of letters and
    /// apostrophes, two letters or longer, lowercased.
    static func dictionaryWords(in text: String) -> [String] {
        text.split { !($0.isLetter || $0 == "'" || $0 == "’") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'’")).lowercased() }
            .filter { $0.count >= 2 }
    }

    /// Adds words and returns how many were new.
    @discardableResult
    func addToDictionary(_ words: [String]) -> Int {
        let new = Set(words.flatMap(Library.dictionaryWords(in:))).subtracting(dictionary)
        guard !new.isEmpty else { return 0 }
        dictionary.formUnion(new)
        saveDictionary()
        return new.count
    }

    func removeFromDictionary(_ words: Set<String>) {
        dictionary.subtract(words)
        saveDictionary()
    }

    private func saveDictionary() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(SavedDictionary(words: dictionary.sorted()))
            try data.write(to: dictionaryURL, options: .atomic)
        } catch {
            saveError = LibraryError.cannotSave.localizedDescription
        }
    }

    private func loadDictionary() {
        guard let data = try? Data(contentsOf: dictionaryURL) else { return }
        do {
            dictionary = Set(try JSONDecoder().decode(SavedDictionary.self, from: data).words)
        } catch {
            loadProblems.append("Your dictionary of words could not be opened because its file is damaged.")
        }
    }

    // MARK: - Pronunciations

    private struct SavedPronunciations: Codable {
        var version = 1
        var pronunciations: [Pronunciation]
    }

    private var pronunciationsURL: URL { folder.appending(path: "Pronunciations.json") }

    /// What the voice uses: each word's lookup form and what to say for it.
    var lexicon: [String: String] {
        Dictionary(pronunciations.map { (Pronunciation.key($0.word), $0.phonemes) }, uniquingKeysWith: { _, last in last })
    }

    /// The saved pronunciation for a word, ignoring case.
    func pronunciation(for word: String) -> Pronunciation? {
        let key = Pronunciation.key(word)
        return pronunciations.first { Pronunciation.key($0.word) == key }
    }

    /// Adds a pronunciation, or replaces the one for the same word.
    func setPronunciation(_ pronunciation: Pronunciation) {
        let key = Pronunciation.key(pronunciation.word)
        pronunciations.removeAll { $0.id == pronunciation.id || Pronunciation.key($0.word) == key }
        pronunciations.append(pronunciation)
        pronunciations.sort { $0.word.localizedCaseInsensitiveCompare($1.word) == .orderedAscending }
        savePronunciations()
    }

    func removePronunciation(_ id: UUID) {
        pronunciations.removeAll { $0.id == id }
        savePronunciations()
    }

    private func savePronunciations() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(SavedPronunciations(pronunciations: pronunciations))
            try data.write(to: pronunciationsURL, options: .atomic)
        } catch {
            saveError = LibraryError.cannotSave.localizedDescription
        }
    }

    private func loadPronunciations() {
        guard let data = try? Data(contentsOf: pronunciationsURL) else { return }
        do {
            pronunciations = try JSONDecoder().decode(SavedPronunciations.self, from: data).pronunciations
        } catch {
            loadProblems.append("Your list of names and how to say them could not be opened because its file is damaged.")
        }
    }

    func reading(_ id: UUID) -> Reading? { readings.first { $0.id == id } }

    func pdfURL(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString)/source.pdf") }

    private func jsonURL(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString)/reading.json") }

    /// Changes a reading and saves it straight away.
    @discardableResult
    func update<Result>(_ id: UUID, _ change: (inout Reading) -> Result) -> Result? {
        guard let index = readings.firstIndex(where: { $0.id == id }) else { return nil }
        let result = change(&readings[index])
        do {
            try save(readings[index])
        } catch {
            saveError = error.localizedDescription
        }
        return result
    }

    // MARK: - Undo

    /// A step that can be undone or redone: the reading to go back to, and the words the
    /// step added to the dictionary.
    private struct UndoStep {
        var reading: Reading
        var words: Set<String>
    }

    /// Per reading, newest last. Kept only while the app is open.
    @ObservationIgnored private var undoSteps: [UUID: [UndoStep]] = [:]
    @ObservationIgnored private var redoSteps: [UUID: [UndoStep]] = [:]

    /// Runs `change`, which may make several changes to the reading and the dictionary
    /// through the library, as one step that can be undone, and registers it with
    /// `undoManager` so the Edit menu and ⌘Z undo it. `before` is the reading to go back to
    /// when it was already changed without a step, such as an empty paragraph added to type in.
    @discardableResult
    func undoable<Result>(
        _ id: UUID, _ name: String, with undoManager: UndoManager?, from before: Reading? = nil,
        _ change: () -> Result
    ) -> Result {
        let start = before ?? reading(id)
        let known = dictionary
        let result = change()
        guard let start, let end = reading(id) else { return result }
        let words = dictionary.subtracting(known)
        guard end != start || !words.isEmpty else { return result }
        undoSteps[id, default: []].append(UndoStep(reading: start, words: words))
        redoSteps[id] = nil
        if let undoManager { registerUndo(name, for: id, with: undoManager, redoing: false) }
        return result
    }

    /// Goes back one step. Returns false when there is nothing to undo.
    @discardableResult
    func undo(_ id: UUID) -> Bool {
        guard let step = undoSteps[id]?.popLast(), let reverse = restore(step, addingWords: false) else { return false }
        redoSteps[id, default: []].append(reverse)
        return true
    }

    /// Makes an undone step again. Returns false when there is nothing to redo.
    @discardableResult
    func redo(_ id: UUID) -> Bool {
        guard let step = redoSteps[id]?.popLast(), let reverse = restore(step, addingWords: true) else { return false }
        undoSteps[id, default: []].append(reverse)
        return true
    }

    /// Drops a reading's steps, and the undo manager's, so ⌘Z elsewhere cannot change a
    /// reading that is not on screen.
    func forgetUndo(_ id: UUID, in undoManager: UndoManager?) {
        undoSteps[id] = nil
        redoSteps[id] = nil
        undoManager?.removeAllActions(withTarget: self)
    }

    /// Puts a step's reading back and returns the step that reverses it.
    private func restore(_ step: UndoStep, addingWords: Bool) -> UndoStep? {
        guard let current = reading(step.reading.id) else { return nil }
        update(current.id) { reading in
            // Changed outside Review, so not part of any step.
            let kept = reading
            reading = step.reading
            reading.title = kept.title
            reading.audiobookFileName = kept.audiobookFileName
            reading.audiobookSignature = kept.audiobookSignature
            reading.partAudiobookFileName = kept.partAudiobookFileName
            reading.partAudiobookSignature = kept.partAudiobookSignature
        }
        if !step.words.isEmpty {
            if addingWords { addToDictionary(Array(step.words)) } else { removeFromDictionary(step.words) }
        }
        return UndoStep(reading: current, words: step.words)
    }

    private func registerUndo(_ name: String, for id: UUID, with undoManager: UndoManager, redoing: Bool) {
        undoManager.registerUndo(withTarget: self) { [weak undoManager] library in
            guard redoing ? library.redo(id) : library.undo(id), let undoManager else { return }
            // Registered while undoing, this becomes the redo, and the other way round.
            library.registerUndo(name, for: id, with: undoManager, redoing: !redoing)
        }
        undoManager.setActionName(name)
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.title = trimmed }
    }

    /// Moves a reading's folder to the Trash rather than deleting it outright.
    func moveToTrash(_ id: UUID) throws {
        let item = folder.appending(path: id.uuidString, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: item.path(percentEncoded: false)) {
            do {
                try FileManager.default.trashItem(at: item, resultingItemURL: nil)
            } catch {
                throw LibraryError.cannotTrash
            }
        }
        readings.removeAll { $0.id == id }
        ReviewPosition.forget(id)
        undoSteps[id] = nil
        redoSteps[id] = nil
    }

    func audioFolder(for id: UUID) -> URL {
        folder.appending(path: "\(id.uuidString)/Audio", directoryHint: .isDirectory)
    }

    /// Deletes the speech kept for a reading's audiobook. It is spoken again when needed.
    func deleteSavedSpeech(for id: UUID) {
        guard creatingAudiobook != id else { return }
        try? FileManager.default.removeItem(at: audioFolder(for: id))
        savedSpeechChanges += 1
    }

    /// The last audiobook made for a reading, of all of it or of only some chapters, if its
    /// file is still there.
    func audiobookURL(for id: UUID, whole: Bool = true) -> URL? {
        guard let reading = reading(id), let name = whole ? reading.audiobookFileName : reading.partAudiobookFileName
        else { return nil }
        let url = folder.appending(path: "\(id.uuidString)/\(name)")
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Where a new audiobook for the reading goes. Kept beside the reading in Application
    /// Support, which is never synced to iCloud.
    func newAudiobookURL(for id: UUID, named title: String) -> URL {
        let name = String(title.map { "/:\\".contains($0) ? "-" : $0 }.prefix(120)).trimmingCharacters(in: .whitespaces)
        return folder.appending(path: "\(id.uuidString)/\(name.isEmpty ? "Audiobook" : name).m4b")
    }

    /// Remembers a finished audiobook, removing the previous one of the same kind if its
    /// name differed. An audiobook of some chapters never removes the whole one, or the reverse.
    func recordAudiobook(_ id: UUID, at url: URL, signature: String, whole: Bool = true) {
        if let old = audiobookURL(for: id, whole: whole), old.standardizedFileURL != url.standardizedFileURL,
            old.standardizedFileURL != audiobookURL(for: id, whole: !whole)?.standardizedFileURL
        {
            try? FileManager.default.removeItem(at: old)
        }
        update(id) {
            if whole {
                $0.audiobookFileName = url.lastPathComponent
                $0.audiobookSignature = signature
            } else {
                $0.partAudiobookFileName = url.lastPathComponent
                $0.partAudiobookSignature = signature
            }
        }
    }

    /// The PDF where it was added from if it is still there, otherwise the app's own copy.
    func pdfToShow(for id: UUID) -> URL {
        if let path = reading(id)?.originalPath, FileManager.default.fileExists(atPath: path) {
            return URL(filePath: path)
        }
        return pdfURL(for: id)
    }

    /// Recounts unknown words on a page after an edit, which can fix its warning.
    func recheck(_ id: UUID, page: Int) {
        guard let reading = reading(id) else { return }
        let count =
            Quality.wordCounts(of: reading.blocks.filter { $0.page == page }, known: dictionary)[page]
            ?? Quality.PageCount()
        update(id) { $0.recheck(page: page, count: count) }
    }

    /// A reading added from the same file, or with the same title, as a PDF about to be added.
    func existingReading(for url: URL, title: String) -> Reading? {
        let path = url.path(percentEncoded: false)
        return readings.first { $0.originalPath == path }
            ?? readings.first { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }
    }

    /// "Title 2", "Title 3"… so a second copy can be told apart in the list and on the phone.
    func unusedTitle(like title: String) -> String {
        let taken = Set(readings.map { $0.title.lowercased() })
        var number = 2
        while taken.contains("\(title) \(number)".lowercased()) { number += 1 }
        return "\(title) \(number)"
    }

    /// Copies the PDF into the library, extracts and cleans it, and saves the result.
    func importPDF(
        at url: URL, title: String? = nil,
        progress: @escaping @MainActor @Sendable (_ done: Int, _ total: Int) -> Void
    ) async throws -> UUID {
        let id = UUID()
        let pdf = pdfURL(for: id)
        do {
            try FileManager.default.createDirectory(
                at: pdf.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: pdf)

            let pages = try await PDFExtractor.extract(from: pdf, knownWords: dictionary) { done, total in
                Task { @MainActor in progress(done, total) }
            }
            let blocks = await Task.detached { Cleaner.blocks(from: pages) }.value
            try Task.checkCancellation()
            let issues = Quality.issues(
                pages: pages, wordCounts: Quality.wordCounts(of: blocks, known: dictionary), known: dictionary)

            let reading = Reading(
                id: id, title: title ?? Reading.title(fromFileName: url.deletingPathExtension().lastPathComponent),
                pageCount: pages.count, scannedPages: pages.filter(\.isScan).map(\.index), blocks: blocks,
                issues: issues, originalPath: url.path(percentEncoded: false))
            try save(reading)
            readings.insert(reading, at: 0)
            return id
        } catch {
            try? FileManager.default.removeItem(at: pdf.deletingLastPathComponent())
            throw error
        }
    }

    private func save(_ reading: Reading) throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(reading).write(to: jsonURL(for: reading.id), options: .atomic)
        } catch {
            throw LibraryError.cannotSave
        }
    }

    private func load() {
        guard
            let folders = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return }
        for item in folders {
            let json = item.appending(path: "reading.json")
            guard let data = try? Data(contentsOf: json) else { continue }
            do {
                readings.append(try Reading.decode(from: data))
            } catch LibraryError.newerVersion {
                loadProblems.append(LibraryError.newerVersion.localizedDescription)
            } catch {
                loadProblems.append("A saved reading could not be opened because its file is damaged.")
            }
        }
        readings.sort { $0.added > $1.added }
    }
}
