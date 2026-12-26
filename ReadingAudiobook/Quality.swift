import AppKit

/// Spots PDFs whose text is too damaged to read aloud well: badly scanned pages, broken text
/// layers that split words ("atte ndance"), and scans with almost no readable text.
enum Quality {
    /// A problem with the PDF itself that cleanup cannot fix, written for the person using the app.
    struct Issue: Codable, Hashable, Identifiable, Sendable {
        enum Kind: Codable, Hashable, Sendable {
            case unreadablePages(readable: Int, total: Int)
            case damagedDocument(oneWordIn: Int)
            case damagedPages
            case unreadText
            case scanned(wholeDocument: Bool)
            case doubtfulLine(text: String)

            var isWholeDocument: Bool {
                if case .damagedDocument = self { return true }
                return false
            }
        }

        enum Status: String, Codable, Sendable {
            case open, ignored, fixed
        }

        var id = UUID()
        var kind: Kind
        /// Page indexes the issue is about; empty when it is about the whole document.
        var pages: [Int]
        var status = Status.open
        /// Areas of the pages to outline. Optional so readings saved before it still open.
        var regions: [Block.Region]?

        var message: String {
            switch kind {
            case .unreadablePages(let readable, let total):
                return "Only \(readable) of \(total) pages have words that could be read. "
                    + "The scan may be too faint, or the pages may be pictures of text. "
                    + "If you can, get a clearer copy of this PDF."
            case .damagedDocument(let oneIn):
                return "About 1 word in \(oneIn) in this PDF is not a real word, so much of it "
                    + "will sound wrong. Its text is damaged or badly scanned. If you can, get a "
                    + "cleaner copy, such as the original file instead of a printout or scan."
            case .damagedPages:
                return "\(pageList(pages)) \(pages.count == 1 ? "has" : "have") many words that are not real "
                    + "words, probably from a poor scan. Check \(pages.count == 1 ? "it" : "them") and fix "
                    + "or remove anything that would sound wrong. Unknown words are underlined in red."
            case .unreadText:
                return "\(pageList(pages)) \(pages.count == 1 ? "has" : "have") printed text that could not be "
                    + "read, so it would be missing from the audiobook. Show Me outlines it. Type anything "
                    + "missing with Add Text Below, or ignore this if it is only a picture or a mark."
            case .scanned(let wholeDocument):
                let what = wholeDocument
                    ? "This PDF is a scan"
                    : "\(pageList(pages)) \(pages.count == 1 ? "is a scan" : "are scans")"
                return "\(what), so the words were read from pictures of the pages and a few may be "
                    + "wrong. Skim the text and fix or remove anything that would sound wrong."
            case .doubtfulLine(let text):
                let words = text.split(separator: " ")
                let quote = words.prefix(8).joined(separator: " ") + (words.count > 8 ? "…" : "")
                return "\(pageList(pages)): this line was hard to read and is probably wrong: “\(quote)”. "
                    + "Show Me outlines it on the page. Fix it with Edit Text, or remove it if it is not needed."
            }
        }
    }

    struct PageCount: Equatable, Sendable {
        var words = 0
        var unknown = 0
    }

    static let minimumPageWords = 40
    static let pageUnknownShare = 0.08
    static let minimumDocumentWords = 200
    static let documentUnknownShare = 0.05

    /// Counts lowercase words in the text that will be read, and how many of them the system
    /// spell checker does not know. Capitalized words are skipped because names, places and
    /// headings are often unknown without being wrong. Clean readings measured 0 to 1%
    /// unknown; a damaged text layer measured 12%.
    ///
    /// NSSpellChecker does not document thread safety, so this runs on the main actor.
    /// It takes about 0.3 s for 50 pages.
    @MainActor static func wordCounts(of blocks: [Block], known: Set<String> = []) -> [Int: PageCount] {
        var counts: [Int: PageCount] = [:]
        for (page, pageBlocks) in Dictionary(grouping: blocks.filter { !$0.isRemoved }, by: \.page) {
            let text = pageBlocks.map(\.currentText).joined(separator: "\n") as NSString
            var count = PageCount()
            text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byWords) {
                word, _, _, _ in
                if let word, isCheckable(word) { count.words += 1 }
            }
            count.unknown = unknownWordRanges(in: text as String, known: known).count
            counts[page] = count
        }
        return counts
    }

    /// Ranges of the lowercase words neither the spell checker nor the person's dictionary
    /// knows, in UTF-16 offsets. Capitalized words too when asked, for underlining only:
    /// counted, they would make names look like damage.
    @MainActor static func unknownWordRanges(
        in text: String, known: Set<String> = [], includingCapitalized: Bool = false
    ) -> [NSRange] {
        let string = text as NSString
        return misspelledRanges(in: text).filter { range in
            let word = string.substring(with: range)
            let checkable = includingCapitalized ? isWord(word) : isCheckable(word)
            return checkable && !known.contains(word.lowercased())
        }
    }

    /// Review redraws often and every redraw asks again, so answers are remembered by text.
    @MainActor private static var misspelledCache: [String: [NSRange]] = [:]

    @MainActor private static func misspelledRanges(in text: String) -> [NSRange] {
        if let ranges = misspelledCache[text] { return ranges }
        let english: [NSSpellChecker.OptionKey: Any] = [
            .orthography: NSOrthography.defaultOrthography(forLanguage: "en")
        ]
        let ranges = NSSpellChecker.shared.check(
            text, range: NSRange(location: 0, length: (text as NSString).length),
            types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: english,
            inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil
        )
        .map(\.range)
        if misspelledCache.count > 5000 { misspelledCache.removeAll() }
        misspelledCache[text] = ranges
        return ranges
    }

    /// A word on a scanned page that may have been misread, listed once however often it appears.
    struct WordCheck: Equatable {
        /// Lowercase, as it appears in the text.
        var word: String
        /// Where it first appears.
        var page: Int
        var blockID: UUID
        var count: Int
        var suggestion: String?
    }

    /// Unknown words in the text that will be read from scanned pages, in reading order.
    /// Pages with a real text layer are left out: their words are what the PDF says.
    @MainActor static func wordChecks(in blocks: [Block], scannedPages: Set<Int>, known: Set<String>) -> [WordCheck] {
        var checks: [WordCheck] = []
        var index: [String: Int] = [:]
        for block in blocks where !block.isRemoved && scannedPages.contains(block.page) {
            let text = block.currentText as NSString
            for range in unknownWordRanges(in: block.currentText, known: known) {
                let word = text.substring(with: range)
                if let at = index[word] {
                    checks[at].count += 1
                } else {
                    index[word] = checks.count
                    checks.append(
                        WordCheck(word: word, page: block.page, blockID: block.id, count: 1, suggestion: suggestion(for: word)))
                }
            }
        }
        return checks
    }

    @MainActor private static var suggestionCache: [String: String?] = [:]

    /// The spell checker's first guess that looks like a misreading of the word: one or two
    /// letters read wrong, or one letter added, dropped or swapped. Guesses further off, such
    /// as "chugger" for "choughr", are more likely wrong than right, so none is offered.
    @MainActor static func suggestion(for word: String) -> String? {
        if let cached = suggestionCache[word] { return cached }
        let guesses =
            NSSpellChecker.shared.guesses(
                forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: "en",
                inSpellDocumentWithTag: 0) ?? []
        let best = guesses.first { guess in
            guard guess.allSatisfy(\.isLetter), guess.first?.isLowercase == true else { return false }
            let distance = editDistance(Array(word), Array(guess))
            return distance == 1 || (distance == 2 && guess.count == word.count)
        }
        suggestionCache[word] = best
        return best
    }

    /// Letters to change, add, drop, or swap with the next one, to turn one word into the other.
    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { table[i][0] = i }
        for j in 0...b.count { table[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                table[i][j] = min(table[i - 1][j] + 1, table[i][j - 1] + 1, table[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    table[i][j] = min(table[i][j], table[i - 2][j - 2] + 1)
                }
            }
        }
        return table[a.count][b.count]
    }

    static func isDamaged(_ count: PageCount) -> Bool {
        count.words >= minimumPageWords && Double(count.unknown) >= Double(count.words) * pageUnknownShare
    }

    private static func isCheckable(_ word: String) -> Bool {
        word.first?.isLowercase == true && isWord(word)
    }

    private static func isWord(_ word: String) -> Bool {
        word.count >= 2 && word.first?.isLetter == true && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
    }

    /// A scanned line Vision was unsure of that also reads as nonsense. Confidence alone is low
    /// for most short lines (page numbers, names), and single misread words score as high as
    /// good lines, so both signals are needed. On two scanned books this caught 6 garbled
    /// lines out of 1,217 with one false alarm, a line of Latin.
    @MainActor static func isDoubtful(_ line: ExtractedLine, known: Set<String> = []) -> Bool {
        guard let confidence = line.confidence, confidence < 0.5 else { return false }
        let words = line.text.split(whereSeparator: \.isWhitespace).count
        if confidence < 0.3 && words >= 3 { return true }
        return unknownWordRanges(in: line.text, known: known).count >= 2
    }

    /// The issues worth telling the person about, most serious first.
    @MainActor static func issues(
        pages: [ExtractedPage], wordCounts: [Int: PageCount], known: Set<String> = []
    ) -> [Issue] {
        var issues: [Issue] = []

        let readable = pages.filter { !$0.lines.isEmpty }
        var reported = Set<Int>()
        if pages.count >= 2, readable.count * 2 < pages.count {
            let empty = pages.filter(\.lines.isEmpty).map(\.index)
            reported.formUnion(empty)
            issues.append(Issue(kind: .unreadablePages(readable: readable.count, total: pages.count), pages: empty))
        }
        let unread = pages.filter { !$0.unreadRegions.isEmpty && !reported.contains($0.index) }
        if !unread.isEmpty {
            issues.append(
                Issue(
                    kind: .unreadText, pages: unread.map(\.index),
                    regions: unread.flatMap { page in
                        page.unreadRegions.map { Block.Region(page: page.index, bounds: $0) }
                    }))
        }

        let checked = wordCounts.filter { $0.value.words >= minimumPageWords }
        let damagedPages = checked.filter { isDamaged($0.value) }.keys.sorted()
        let words = wordCounts.values.reduce(0) { $0 + $1.words }
        let unknown = wordCounts.values.reduce(0) { $0 + $1.unknown }
        // Only when the damage is spread out; a few very bad pages are named instead.
        if words >= minimumDocumentWords, Double(unknown) >= Double(words) * documentUnknownShare,
            damagedPages.count * 2 >= checked.count
        {
            let oneIn = max(2, Int((Double(words) / Double(unknown)).rounded()))
            issues.append(Issue(kind: .damagedDocument(oneWordIn: oneIn), pages: []))
        } else if !damagedPages.isEmpty {
            issues.append(Issue(kind: .damagedPages, pages: damagedPages))
        }

        // A gentle note: the problems above already say more about an unreadable scan.
        let scanned = pages.filter { $0.usedOCR && !$0.lines.isEmpty }.map(\.index)
        if !scanned.isEmpty, reported.isEmpty {
            issues.append(Issue(kind: .scanned(wholeDocument: scanned.count == pages.count), pages: scanned))
        }
        for page in pages where !reported.contains(page.index) {
            for line in page.lines.sorted(by: { $0.bounds.midY > $1.bounds.midY }) where isDoubtful(line, known: known) {
                issues.append(
                    Issue(
                        kind: .doubtfulLine(text: line.text), pages: [page.index],
                        regions: [Block.Region(page: page.index, bounds: line.bounds)]))
            }
        }
        return issues
    }

    /// "Page 3", "Pages 3 and 7", "Pages 3, 7 and 12".
    static func pageList(_ indexes: [Int]) -> String {
        let numbers = indexes.map { String($0 + 1) }
        guard let last = numbers.last else { return "" }
        if numbers.count == 1 { return "Page \(last)" }
        return "Pages \(numbers.dropLast().joined(separator: ", ")) and \(last)"
    }
}
