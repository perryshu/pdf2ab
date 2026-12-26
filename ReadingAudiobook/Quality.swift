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
    /// knows, in UTF-16 offsets.
    @MainActor static func unknownWordRanges(in text: String, known: Set<String> = []) -> [NSRange] {
        let string = text as NSString
        let english: [NSSpellChecker.OptionKey: Any] = [
            .orthography: NSOrthography.defaultOrthography(forLanguage: "en")
        ]
        return NSSpellChecker.shared.check(
            text, range: NSRange(location: 0, length: string.length),
            types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: english,
            inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil
        )
        .map(\.range)
        .filter { range in
            let word = string.substring(with: range)
            return isCheckable(word) && !known.contains(word.lowercased())
        }
    }

    static func isDamaged(_ count: PageCount) -> Bool {
        count.words >= minimumPageWords && Double(count.unknown) >= Double(count.words) * pageUnknownShare
    }

    private static func isCheckable(_ word: String) -> Bool {
        word.count >= 2 && word.first?.isLowercase == true && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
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
