import AppKit

/// Spots PDFs whose text is too damaged to read aloud well: badly scanned pages, broken text
/// layers that split words ("atte ndance"), and scans with almost no readable text.
enum Quality {
    /// A problem with the PDF itself that cleanup cannot fix, written for the person using the app.
    struct Issue: Codable, Hashable, Sendable {
        /// Page indexes the issue is about; empty when it is about the whole document.
        var pages: [Int]
        var message: String
    }

    struct PageCount: Equatable {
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
    @MainActor static func wordCounts(of blocks: [Block]) -> [Int: PageCount] {
        let checker = NSSpellChecker.shared
        let english: [NSSpellChecker.OptionKey: Any] = [
            .orthography: NSOrthography.defaultOrthography(forLanguage: "en")
        ]
        var counts: [Int: PageCount] = [:]
        for (page, pageBlocks) in Dictionary(grouping: blocks.filter { !$0.isRemoved }, by: \.page) {
            let text = pageBlocks.map(\.text).joined(separator: "\n") as NSString
            var count = PageCount()
            text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byWords) {
                word, _, _, _ in
                if let word, isCheckable(word) { count.words += 1 }
            }
            let results = checker.check(
                text as String, range: NSRange(location: 0, length: text.length),
                types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: english,
                inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil)
            count.unknown = results.count { isCheckable(text.substring(with: $0.range)) }
            counts[page] = count
        }
        return counts
    }

    private static func isCheckable(_ word: String) -> Bool {
        word.count >= 2 && word.first?.isLowercase == true && word.allSatisfy { $0.isLetter || $0 == "'" || $0 == "’" }
    }

    /// The issues worth telling the person about, most serious first.
    static func issues(pages: [ExtractedPage], wordCounts: [Int: PageCount]) -> [Issue] {
        var issues: [Issue] = []

        let readable = pages.filter { !$0.lines.isEmpty }
        if pages.count >= 2, readable.count * 2 < pages.count {
            issues.append(
                Issue(
                    pages: pages.filter(\.lines.isEmpty).map(\.index),
                    message: "Only \(readable.count) of \(pages.count) pages have words that could be read. "
                        + "The scan may be too faint, or the pages may be pictures of text. "
                        + "If you can, get a clearer copy of this PDF."))
        }

        let checked = wordCounts.filter { $0.value.words >= minimumPageWords }
        let badPages = checked.filter {
            Double($0.value.unknown) >= Double($0.value.words) * pageUnknownShare
        }.keys.sorted()
        let words = wordCounts.values.reduce(0) { $0 + $1.words }
        let unknown = wordCounts.values.reduce(0) { $0 + $1.unknown }
        // Only when the damage is spread out; a few very bad pages are named instead.
        if words >= minimumDocumentWords, Double(unknown) >= Double(words) * documentUnknownShare,
            badPages.count * 2 >= checked.count
        {
            let oneIn = max(2, Int((Double(words) / Double(unknown)).rounded()))
            issues.append(
                Issue(
                    pages: [],
                    message: "About 1 word in \(oneIn) in this PDF is not a real word, so much of it "
                        + "will sound wrong. Its text is damaged or badly scanned. If you can, get a "
                        + "cleaner copy, such as the original file instead of a printout or scan."))
            return issues
        }

        if !badPages.isEmpty {
            let list = pageList(badPages)
            let has = badPages.count == 1 ? "has" : "have"
            issues.append(
                Issue(
                    pages: badPages,
                    message: "\(list) \(has) many words that are not real words, probably from a poor scan. "
                        + "Check \(badPages.count == 1 ? "it" : "them") in Review and fix or remove "
                        + "anything that would sound wrong."))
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
