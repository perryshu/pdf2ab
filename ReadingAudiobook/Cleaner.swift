import CoreGraphics
import Foundation

/// Rule-based cleanup of extracted pages into blocks. Pure functions: no UI, no file access.
/// Never rewrites wording; it only orders, joins and marks blocks as removed.
/// When unsure it keeps the block and flags it, because losing real text is worse
/// than reading a stray header.
enum Cleaner {
    /// Top and bottom share of the page searched for headers, footers and page numbers.
    static let marginFraction = 0.1

    // MARK: - Public entry points

    static func blocks(from pages: [ExtractedPage]) -> [Block] {
        let bodySizes = BodySizes(pages: pages)
        let repeated = repeatedMarginText(in: pages, bodySizes: bodySizes)
        let vocabulary = Vocabulary(pages: pages)

        var drafts: [Draft] = []
        for page in pages {
            drafts += pageDrafts(page, bodySize: bodySizes.size(for: page), repeated: repeated, vocabulary: vocabulary)
        }
        return mergeContinuedParagraphs(drafts, vocabulary: vocabulary).map(\.block)
    }

    /// The text that will be read aloud.
    static func spokenText(of blocks: [Block], removingCitations: Bool = false) -> String {
        blocks.filter { !$0.isRemoved && !$0.currentText.isEmpty }
            .map { removingCitations ? Self.removingCitations(from: $0.currentText) : $0.currentText }
            .joined(separator: "\n\n")
    }

    /// Removes `(Author, 2020)`-style and `[12]`-style citations. Other parentheses are kept.
    static func removingCitations(from text: String) -> String {
        var result = text.replacing(numericCitation, with: "")
        result = result.replacing(parenthetical) { match in
            let content = String(match.output.1)
            let parts = content.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            let isCitation = !parts.isEmpty && parts.allSatisfy { $0.wholeMatch(of: authorYear) != nil }
            return isCitation ? "" : String(match.output.0)
        }
        return result
    }

    nonisolated(unsafe) private static let numericCitation = /\s?\[\d+(?:\s*[-–,]\s*\d+)*\]/
    nonisolated(unsafe) private static let parenthetical = /\s?\(([^()]*)\)/
    nonisolated(unsafe) private static let authorYear =
        /(?:(?:see|see also|e\.g\.,?|cf\.|i\.e\.,?)\s+)?(?:[A-Z][\p{L}'’\-]+(?:(?:,\s*|\s+)(?:and|&)\s+[A-Z][\p{L}'’\-]+|,\s*[A-Z][\p{L}'’\-]+)*(?:\s+et\s+al\.?)?,?\s+)?(?:19|20)\d{2}[a-z]?(?:,\s*(?:19|20)\d{2}[a-z]?)*(?:,\s*pp?\.\s*\d+(?:\s*[-–]\s*\d+)?)?/

    // MARK: - Working types

    private enum Role: Equatable {
        case content, header, footer, pageNumber, footnote, table, contents, index
    }

    private struct Entry {
        var line: ExtractedLine
        var role: Role
        var column: Int  // -1 spanning, 0 left or single, 1 right
        var columnLeft: Double
        var columnRight: Double
        var nearEdge: Bool
        var isHeadingSize = false
    }

    private struct Draft {
        var block: Block
        var column: Int
        var lastLineIsFull: Bool
    }

    /// Body size per page. Scans and OCR text layers vary in scale from page to page, and
    /// their per-line sizes jitter, so each page with enough text is measured on its own by
    /// a character-weighted median. Short pages use the size of the whole document.
    private struct BodySizes {
        private var text: Double
        private var ocr: Double
        private var pages: [Int: Double] = [:]

        init(pages: [ExtractedPage]) {
            let textPages = pages.filter { !$0.usedOCR }, ocrPages = pages.filter(\.usedOCR)
            text = Self.medianSize(of: Self.bodyLines(textPages), in: textPages)
            ocr = Self.medianSize(of: Self.bodyLines(ocrPages), in: ocrPages)
            for page in pages {
                let lines = Self.bodyLines([page])
                if lines.reduce(0, { $0 + $1.text.count }) >= 600 {
                    self.pages[page.index] = Self.medianSize(of: lines)
                }
            }
        }

        func size(for page: ExtractedPage) -> Double {
            pages[page.index] ?? (page.usedOCR ? ocr : text)
        }

        /// Lines outside the top and bottom margins, so small running heads and footers on
        /// short pages cannot outweigh the body.
        private static func bodyLines(_ pages: [ExtractedPage]) -> [ExtractedLine] {
            let inside = pages.flatMap { page in
                let margin = page.bounds.height * marginFraction
                return page.lines.filter {
                    $0.bounds.midY < page.bounds.maxY - margin && $0.bounds.midY > page.bounds.minY + margin
                }
            }
            return inside
        }

        /// With nothing outside the margins, the largest text is taken as the body.
        private static func medianSize(of lines: [ExtractedLine], in pages: [ExtractedPage]) -> Double {
            lines.isEmpty ? pages.flatMap(\.lines).map(\.fontSize).max() ?? 0 : medianSize(of: lines)
        }

        private static func medianSize(of lines: [ExtractedLine]) -> Double {
            let sorted = lines.sorted { $0.fontSize < $1.fontSize }
            let half = sorted.reduce(0) { $0 + $1.text.count } / 2
            var count = 0
            for line in sorted {
                count += line.text.count
                if count > half { return line.fontSize }
            }
            return sorted.last?.fontSize ?? 0
        }
    }

    // MARK: - Headers, footers, page numbers

    private enum Edge { case top, bottom }

    /// Lines that can be headers or footers: the outermost one or two rows of the page,
    /// inside the margin, and set apart from the body by more than normal line spacing.
    /// Body text that merely runs close to the edge stays body text.
    private static func edgeLines(of page: ExtractedPage) -> [Int: Edge] {
        let margin = page.bounds.height * marginFraction
        let rows = sortedRows(page.lines.indices.map { (index: $0, bounds: page.lines[$0].bounds) })
        // A scan can sit low or high on its paper, so the margin is also measured from where
        // the text starts.
        let textTop = page.lines.map(\.bounds.maxY).max() ?? page.bounds.maxY
        let textBottom = page.lines.map(\.bounds.minY).min() ?? page.bounds.minY
        let topLimit = min(page.bounds.maxY - margin, textTop - margin / 2)
        let bottomLimit = max(page.bounds.minY + margin, textBottom + margin / 2)

        func marginRows(_ ordered: [[Int]], edge: Edge) -> [Int: Edge] {
            func inMargin(_ index: Int) -> Bool {
                let midY = page.lines[index].bounds.midY
                return edge == .top ? midY > topLimit : midY < bottomLimit
            }
            // One row first, then two: the first body line can also sit inside the margin.
            for count in 1...2 where count <= ordered.count {
                let taken = ordered.prefix(count)
                guard taken.joined().allSatisfy(inMargin) else { break }
                if count < ordered.count {
                    let outer = rowBounds(taken[count - 1], in: page)
                    let inner = rowBounds(ordered[count], in: page)
                    let gap = edge == .top ? outer.minY - inner.maxY : inner.minY - outer.maxY
                    // The smallest size: scans' text layers can size a page number like a title.
                    let size = taken[count - 1].map { page.lines[$0].fontSize }.min() ?? 0
                    // A page number tucked against its running head leaves a smaller gap to
                    // the body, and scans can merge the first body lines into one tall box.
                    guard gap > size * (count == 1 ? 0.6 : 0.4) else { continue }
                }
                return Dictionary(uniqueKeysWithValues: taken.joined().map { ($0, edge) })
            }
            return [:]
        }

        return marginRows(rows, edge: .top).merging(marginRows(rows.reversed(), edge: .bottom)) { first, _ in first }
    }

    private static func rowBounds(_ row: [Int], in page: ExtractedPage) -> CGRect {
        row.map { page.lines[$0].bounds }.reduce(CGRect.null) { $0.union($1) }
    }

    /// Indices grouped into printed rows, top to bottom.
    private static func sortedRows(_ items: [(index: Int, bounds: CGRect)]) -> [[Int]] {
        let byTop = items.sorted { $0.bounds.midY > $1.bounds.midY }
        var rows: [[(index: Int, bounds: CGRect)]] = []
        for item in byTop {
            if let first = rows.last?.first,
                abs(first.bounds.midY - item.bounds.midY) < min(first.bounds.height, item.bounds.height) * 0.5
            {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.map { $0.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.index) }
    }

    /// Lowercased letters only, without numbers and roman numerals, so "Page 3" matches
    /// "Page 4" and a running head matches itself with a page number or a speck attached.
    private static func marginKey(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .filter { $0.wholeMatch(of: romanNumeral) == nil }
            .map { String($0.filter(\.isLetter)) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The key, or a long repeated key it differs from by a letter or two, as when a scan
    /// misreads one letter of a running head ("KINODOM").
    private static func matchesRepeated(_ key: String, in repeated: Set<String>) -> Bool {
        if repeated.contains(key) { return true }
        guard key.count >= 20 else { return false }
        return repeated.contains { abs($0.count - key.count) <= 2 && editDistance($0, key) <= 2 }
    }

    private static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var previous = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in stride(from: 1, through: b.count, by: 1) {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return a.isEmpty ? b.count : previous[b.count]
    }

    nonisolated(unsafe) private static let romanNumeral =
        /(?=[ivxlcdm])m{0,3}(?:cm|cd|d?c{0,3})(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})/
    // OCR adds specks around page numbers: "'73", "73.".
    nonisolated(unsafe) private static let pageNumber =
        /(?i)['‘’`.,•]?\s*(?:page\s+)?[-–—]?\s*(?:\d{1,4}|(?=[ivxlcdm])m{0,3}(?:cm|cd|d?c{0,3})(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3}))\s*[-–—]?(?:\s+of\s+\d{1,4})?\s*['‘’`.,•]?/

    /// Margin text found on two or more pages, compared with digits normalized.
    /// Comparing text rather than position also catches headers that alternate
    /// between left and right pages.
    private static func repeatedMarginText(in pages: [ExtractedPage], bodySizes: BodySizes) -> Set<String> {
        var pagesByKey: [String: Set<Int>] = [:]
        for page in pages {
            let bodySize = bodySizes.size(for: page)
            for index in edgeLines(of: page).keys
            where looksLikeRunningHead(page.lines[index], on: page, bodySize: bodySize) {
                pagesByKey[marginKey(page.lines[index].text), default: []].insert(page.index)
            }
        }
        return Set(pagesByKey.filter { $0.value.count >= 2 }.keys)
    }

    /// Running heads and footers are short or set smaller than the body, never a full line of body text.
    private static func looksLikeRunningHead(_ line: ExtractedLine, on page: ExtractedPage, bodySize: Double) -> Bool {
        guard line.fontSize <= bodySize * 1.1 else { return false }
        let left = page.lines.map(\.bounds.minX).min() ?? 0
        let right = page.lines.map(\.bounds.maxX).max() ?? 0
        return line.bounds.width < (right - left) * 0.75 || line.fontSize < bodySize * 0.95
    }

    // MARK: - Per page

    private static func pageDrafts(
        _ page: ExtractedPage, bodySize: Double, repeated: Set<String>, vocabulary: Vocabulary
    ) -> [Draft] {
        let edges = edgeLines(of: page)
        var entries = page.lines.indices.map { index -> Entry in
            let line = page.lines[index]
            let lineEdge = edges[index]
            var role = Role.content
            if let lineEdge {
                if line.text.wholeMatch(of: pageNumber) != nil {
                    role = .pageNumber
                } else if matchesRepeated(marginKey(line.text), in: repeated),
                    looksLikeRunningHead(line, on: page, bodySize: bodySize)
                {
                    role = lineEdge == .top ? .header : .footer
                }
            }
            return Entry(
                line: line, role: role, column: 0, columnLeft: 0, columnRight: 0, nearEdge: lineEdge != nil,
                isHeadingSize: line.fontSize >= bodySize * 1.15)
        }
        markFootnotes(&entries, page: page, bodySize: bodySize)
        markTables(&entries)
        markIndexOrContents(&entries)
        assignColumns(&entries)

        let ordered =
            readingOrder(entries.filter { $0.role == .header })
            + readingOrder(entries.filter { [.content, .table, .contents, .index].contains($0.role) })
            + readingOrder(entries.filter { $0.role == .footnote })
            + readingOrder(entries.filter { $0.role == .footer || $0.role == .pageNumber })

        let bodyIsBold = page.lines.filter { abs($0.fontSize - bodySize) < 0.5 }.count(where: \.isBold) * 2
            > page.lines.filter { abs($0.fontSize - bodySize) < 0.5 }.count
        var drafts = group(ordered).map {
            makeDraft(
                $0, page: page, bodySize: bodySize, bodyIsBold: bodyIsBold, vocabulary: vocabulary)
        }
        // A page number outside the margins, or one a scan's text layer sizes like a heading,
        // is still the first or last thing on the page.
        let kept = drafts.indices.filter { drafts[$0].block.removal == nil }
        for index in Set([kept.first, kept.last].compactMap { $0 })
        where drafts[index].block.text.wholeMatch(of: bareNumber) != nil {
            drafts[index].block.removal = .pageNumber
            drafts[index].block.kind = .paragraph
            drafts[index].block.flag = nil
        }
        return drafts
    }

    nonisolated(unsafe) private static let bareNumber = /['‘’`.,•]?\s*[-–—]?\s*\d{1,4}\s*[-–—]?\s*['‘’`.,•]?/

    /// Smaller text with no body-size text below it in the same horizontal span, then any
    /// numbered note under it. OCR measures note lines inconsistently, so a numbered line
    /// does not count as body text below.
    private static func markFootnotes(_ entries: inout [Entry], page: ExtractedPage, bodySize: Double) {
        func overlaps(_ a: ExtractedLine, _ b: ExtractedLine) -> Bool {
            a.bounds.minX < b.bounds.maxX && a.bounds.maxX > b.bounds.minX
        }
        let bodyLines = entries.filter {
            $0.role == .content && $0.line.fontSize >= bodySize * 0.95 && $0.line.text.firstMatch(of: numberedNote) == nil
        }.map(\.line)
        for index in entries.indices where entries[index].role == .content {
            let line = entries[index].line
            guard line.fontSize < bodySize * 0.9, line.bounds.midY < page.bounds.midY else { continue }
            let bodyBelow = bodyLines.contains { $0.bounds.midY < line.bounds.midY && overlaps($0, line) }
            if !bodyBelow { entries[index].role = .footnote }
        }
        let notes = entries.filter { $0.role == .footnote }.map(\.line)
        for index in entries.indices where entries[index].role == .content {
            let line = entries[index].line
            if line.text.firstMatch(of: numberedNote) != nil,
                notes.contains(where: { $0.bounds.midY > line.bounds.midY && overlaps($0, line) })
            {
                entries[index].role = .footnote
            }
        }

        // A numbered note set off by a gap in the lower part of the page, with smaller text
        // on average from there down. Catches notes whose single-line sizes are too noisy.
        let candidates = entries.indices.filter { [.content, .footnote].contains(entries[$0].role) }
        for index in candidates where entries[index].role == .content {
            let line = entries[index].line
            guard line.text.firstMatch(of: numberedNote) != nil,
                line.bounds.midY < page.bounds.minY + page.bounds.height * 0.4
            else { continue }
            let above = candidates.map { entries[$0].line }
                .filter { $0.bounds.midY > line.bounds.midY && overlaps($0, line) }
                .min { $0.bounds.minY < $1.bounds.minY }
            guard let above, above.bounds.minY - line.bounds.maxY > bodySize * 0.6 else { continue }
            let zone = candidates.filter {
                entries[$0].line.bounds.midY <= line.bounds.midY && overlaps(entries[$0].line, line)
            }
            func weightedSize(_ indices: [Int]) -> Double {
                let characters = indices.reduce(0) { $0 + entries[$1].line.text.count }
                return indices.reduce(0.0) {
                    $0 + entries[$1].line.fontSize * Double(entries[$1].line.text.count)
                } / Double(max(characters, 1))
            }
            // Scans can size a page's body larger than the document's, so the text above the
            // gap is a second measure.
            let bodyAbove = candidates.filter {
                entries[$0].line.bounds.midY > line.bounds.midY && overlaps(entries[$0].line, line)
            }
            let noteSize = weightedSize(zone)
            if noteSize < bodySize * 0.95 || (!bodyAbove.isEmpty && noteSize < weightedSize(bodyAbove) * 0.93) {
                for note in zone { entries[note].role = .footnote }
                break
            }
        }
    }

    /// A back-of-book index or a table of contents. Read aloud either is a list of numbers,
    /// so the whole page is left out; it can be restored in Review.
    private static func markIndexOrContents(_ entries: inout [Entry]) {
        let content = entries.indices.filter { entries[$0].role == .content }
        let referenced = content.count { isReferenceLine(entries[$0].line.text, indexStyle: false) }
        let indexed = content.count { isReferenceLine(entries[$0].line.text, indexStyle: true) }
        let hasContentsTitle = content.contains {
            entries[$0].line.text.trimmingCharacters(in: .whitespaces).wholeMatch(of: contentsTitle) != nil
        }
        let role: Role
        if hasContentsTitle && referenced >= 3 {
            role = .contents
        } else if content.count >= 8 && indexed * 10 >= content.count * 6 {
            role = .index
        } else {
            return
        }
        // Small type on these pages is part of the list, not footnotes.
        for index in entries.indices where [.content, .footnote].contains(entries[index].role) {
            entries[index].role = role
        }
    }

    /// Ends in page numbers, after a comma in an index ("Calvin, John, 10, 37") or not in a
    /// table of contents ("Paul's Preaching 44"), or is mostly numbers ("5:17 37, 77").
    private static func isReferenceLine(_ text: String, indexStyle: Bool) -> Bool {
        let visible = text.filter { !$0.isWhitespace }
        let pattern = indexStyle ? indexEntryEnd : endsInPageNumber
        return text.firstMatch(of: pattern) != nil
            || (!visible.isEmpty && visible.count(where: \.isLetter) * 2 < visible.count)
    }

    nonisolated(unsafe) private static let endsInPageNumber = /(?:^|[\s,])\d{1,3}(?:\s*[-–]\s*\d{1,3})?[.,;]?$/
    nonisolated(unsafe) private static let indexEntryEnd = /,\s*\d{1,3}(?:\s*[-–]\s*\d{1,3})?[.,;]?$/
    nonisolated(unsafe) private static let contentsTitle = /(?i)(?:table\s+of\s+)?contents/

    /// Two or more nearby rows that each split into three or more pieces.
    private static func markTables(_ entries: inout [Entry]) {
        let rows = Dictionary(grouping: entries.indices.filter { entries[$0].role == .content }) {
            entries[$0].line.row
        }
        let wide = rows.values.filter { $0.count >= 3 }
            .sorted { entries[$0[0]].line.bounds.midY > entries[$1[0]].line.bounds.midY }
        var run: [[Int]] = []
        func closeRun() {
            if run.count >= 2 { for index in run.joined() { entries[index].role = .table } }
            run = []
        }
        for row in wide {
            if let previous = run.last {
                let gap = entries[previous[0]].line.bounds.midY - entries[row[0]].line.bounds.midY
                if gap > entries[row[0]].line.fontSize * 3 { closeRun() }
            }
            run.append(row)
        }
        closeRun()
    }

    /// Two columns when enough lines sit wholly left or right of the middle of the text area.
    private static func assignColumns(_ entries: inout [Entry]) {
        let indices = entries.indices.filter { entries[$0].role == .content || entries[$0].role == .table }
        guard
            let left = indices.map({ entries[$0].line.bounds.minX }).min(),
            let right = indices.map({ entries[$0].line.bounds.maxX }).max()
        else { return }
        let middle = (left + right) / 2
        let tolerance = (right - left) * 0.02

        var leftIndices: [Int] = []
        var rightIndices: [Int] = []
        var spanning: [Int] = []
        for index in indices {
            let bounds = entries[index].line.bounds
            if bounds.maxX <= middle + tolerance {
                leftIndices.append(index)
            } else if bounds.minX >= middle - tolerance {
                rightIndices.append(index)
            } else {
                spanning.append(index)
            }
        }
        let isTwoColumn = leftIndices.count >= 3 && rightIndices.count >= 3
            && Double(leftIndices.count + rightIndices.count) >= Double(indices.count) * 0.6

        for index in entries.indices {
            entries[index].columnLeft = left
            entries[index].columnRight = right
        }
        guard isTwoColumn else { return }
        let leftRight = leftIndices.map { entries[$0].line.bounds.maxX }.max() ?? middle
        let rightLeft = rightIndices.map { entries[$0].line.bounds.minX }.min() ?? middle
        for index in leftIndices {
            entries[index].column = 0
            entries[index].columnRight = leftRight
        }
        for index in rightIndices {
            entries[index].column = 1
            entries[index].columnLeft = rightLeft
        }
        for index in spanning { entries[index].column = -1 }
    }

    /// Top to bottom; in two columns, each band between full-width lines reads left column first.
    private static func readingOrder(_ entries: [Entry]) -> [Entry] {
        let sorted = sortedByRows(entries)
        guard sorted.contains(where: { $0.column == 1 }) else { return sorted }
        var result: [Entry] = []
        var left: [Entry] = []
        var right: [Entry] = []
        for entry in sorted {
            switch entry.column {
            case 0: left.append(entry)
            case 1: right.append(entry)
            default:
                result += left + right + [entry]
                left = []
                right = []
            }
        }
        return result + left + right
    }

    /// Top to bottom, and left to right within one printed row.
    private static func sortedByRows(_ entries: [Entry]) -> [Entry] {
        sortedRows(entries.indices.map { (index: $0, bounds: entries[$0].line.bounds) }).joined().map { entries[$0] }
    }

    // MARK: - Grouping lines into blocks

    nonisolated(unsafe) private static let listMarker =
        /^(?:[•▪◦‣●○■□–—*-]\s+|\(?\d{1,2}[.)](?:\s+|(?=[A-Z]))|\(?[a-zA-Z][.)]\s+)/
    nonisolated(unsafe) private static let footnoteStart = /^(?:\d{1,3}|[*†‡§])\s*\S/
    nonisolated(unsafe) private static let numberedNote = /^(?:\d{1,3}\.|[*†‡§])\s+\S/
    nonisolated(unsafe) private static let bullet = /^[•▪◦‣●○■□]\s+/
    nonisolated(unsafe) private static let plainNumberMarker = /^\d{1,2}[.)]\s*[A-Z]/
    /// "D. J. A. Clines", "C. H. Dodd": a name, not item "D."
    nonisolated(unsafe) private static let initials = /^[A-Z]\.\s*[A-Z]\./

    static func startsWithListMarker(_ text: String) -> Bool {
        text.firstMatch(of: listMarker) != nil && text.firstMatch(of: initials) == nil
    }

    nonisolated(unsafe) private static let bareListMarker = /(?:\d{1,3}|[a-zA-Z]|[ivxIVX]{1,4})[.)]|[•▪◦‣●○■□–—*-]/

    private static func group(_ entries: [Entry]) -> [[Entry]] {
        var groups: [[Entry]] = []
        for entry in entries {
            guard let previous = groups.last?.last else {
                groups.append([entry])
                continue
            }
            // A list number or bullet printed apart from its text on the same row.
            if let only = groups.last, only.count == 1, only[0].role == entry.role,
                previous.line.text.wholeMatch(of: bareListMarker) != nil,
                entry.line.bounds.minX > previous.line.bounds.maxX,
                entry.line.bounds.minY < previous.line.bounds.maxY, entry.line.bounds.maxY > previous.line.bounds.minY
            {
                groups[groups.count - 1].append(entry)
                continue
            }
            if startsNewBlock(entry, after: previous) {
                groups.append([entry])
            } else {
                groups[groups.count - 1].append(entry)
            }
        }
        return groups
    }

    private static func startsNewBlock(_ entry: Entry, after previous: Entry) -> Bool {
        let line = entry.line
        let prior = previous.line
        if entry.role != previous.role || entry.column != previous.column { return true }
        // Headers, footers and page numbers stay one line per block.
        if [.header, .footer, .pageNumber].contains(entry.role) { return true }
        if entry.role == .footnote { return line.text.firstMatch(of: footnoteStart) != nil }
        if [.table, .contents, .index].contains(entry.role) { return false }

        let size = max(line.fontSize, 1)
        // OCR text layers vary sizes and switch between bold and regular fonts within a
        // paragraph. A sentence running on in lowercase, or after a full line that does not
        // end a sentence, is the same block whatever the font; a heading is a short line.
        let priorRunsOn = !endsWithTerminalPunctuation(prior.text)
            && (line.text.first?.isLowercase == true || prior.bounds.maxX >= entry.columnRight - size * 2)
        if abs(line.fontSize - prior.fontSize) > max(line.fontSize, prior.fontSize) * 0.1, !priorRunsOn {
            return true
        }
        if line.isBold != prior.isBold, !priorRunsOn { return true }
        let gap = prior.bounds.minY - line.bounds.maxY
        // Glyph boxes hug the ink, so two short lines without descenders or ascenders at 1.5
        // line spacing are about 0.8 of the size apart.
        if gap > size * 0.85 || line.bounds.maxY > prior.bounds.maxY + size { return true }
        // Numbers and dashes also begin lines inside running prose ("(5) The church's",
        // "1) to the fall"), so they start an item only after a short line, a colon, another
        // item, or a "2." after a finished sentence.
        if startsWithListMarker(line.text) {
            let priorIsShort = prior.bounds.maxX < entry.columnRight - size * 2
            let numberAfterSentence = endsWithTerminalPunctuation(prior.text)
                && line.text.firstMatch(of: plainNumberMarker) != nil
            if line.text.firstMatch(of: bullet) != nil || priorIsShort || numberAfterSentence
                || startsWithListMarker(prior.text) || prior.text.trimmingCharacters(in: .whitespaces).hasSuffix(":")
            {
                return true
            }
        }
        // A title or heading wrapped over lines stays one block, even after "Part 1:" or an initial.
        if entry.isHeadingSize { return false }

        let endsSentence = endsWithTerminalPunctuation(prior.text)
        // Scanned text layers measure sizes generously, so a first-line indent can be less
        // than one size.
        let indented = line.bounds.minX - prior.bounds.minX > size * 0.6
        let priorIsShort = prior.bounds.maxX < entry.columnRight - size * 2
        if endsSentence && (indented || priorIsShort) { return true }
        // A short line that does not end a sentence, then an indented full line: a heading
        // above the first line of a paragraph. Centred lines are short on both sides.
        if priorIsShort && indented && line.bounds.maxX >= entry.columnRight - size * 2 { return true }
        return false
    }

    private static let minorWords: Set<String> = [
        "a", "an", "and", "as", "at", "but", "by", "for", "from", "in", "into", "of", "on", "or", "the", "to", "with",
    ]

    /// "The People of God's Kingdom": every word capitalized except short joining words.
    static func isTitleCase(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty }
        guard words.count >= 2, words.first?.first?.isUppercase == true else { return false }
        return words.allSatisfy { word in
            word.first?.isUppercase == true || minorWords.contains(word.lowercased())
        }
    }

    static func endsWithTerminalPunctuation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ")]\"'”’"))
        guard let last = trimmed.last else { return false }
        return ".!?:".contains(last)
    }

    // MARK: - Making blocks

    nonisolated(unsafe) private static let caption = /^(?i)(figure|fig\.|table|chart|exhibit)\s+\d+(?:\.\d+)?\s*[.:—–-]/

    private static func makeDraft(
        _ entries: [Entry], page: ExtractedPage, bodySize: Double, bodyIsBold: Bool, vocabulary: Vocabulary
    ) -> Draft {
        let first = entries[0]
        let lines = entries.map(\.line)
        let joinedText = lines.dropFirst().reduce(normalized(lines[0].text)) {
            vocabulary.join($0, normalized($1.text))
        }
        let text = first.role == .content ? removingInlineNoteMarkers(from: joinedText) : joinedText
        let bounds = lines.dropFirst().reduce(lines[0].bounds) { $0.union($1.bounds) }
        let fontSize = lines.map(\.fontSize).sorted()[lines.count / 2]

        var removal: Block.Removal?
        switch first.role {
        case .header: removal = .header
        case .footer: removal = .footer
        case .pageNumber: removal = .pageNumber
        case .footnote: removal = .footnote
        case .table: removal = .table
        case .contents: removal = .contents
        case .index: removal = .index
        case .content: break
        }

        var kind = Block.Kind.paragraph
        let wordCount = text.split(whereSeparator: \.isWhitespace).count
        let allBold = lines.allSatisfy(\.isBold)
        if removal == nil, let match = text.firstMatch(of: caption), wordCount <= 60 || fontSize < bodySize * 0.95 {
            let word = match.output.1.lowercased()
            removal = word == "table" ? .table : .figure
        } else if removal == nil {
            // OCR text layers can size a whole body paragraph larger; headings are short and
            // never start mid-sentence.
            let headingShape = wordCount <= 30 && !(text.first?.isLowercase ?? false)
            // A lone line in title case without a full stop is a heading even when a scan's
            // text layer sizes it like the body, or a little smaller.
            let titleLine = lines.count == 1 && wordCount <= 12 && fontSize >= bodySize * 0.8
                && !endsWithTerminalPunctuation(text) && isTitleCase(text)
            if (fontSize >= bodySize * 1.15 && headingShape) || titleLine
                || (allBold && !bodyIsBold && wordCount <= 15 && lines.count <= 2)
            {
                kind = page.index == 0 && fontSize >= bodySize * 1.4 ? .title : .heading
            } else if startsWithListMarker(text) {
                kind = .listItem
            } else if lines.count >= 2, bounds.minX >= first.columnLeft + bodySize * 2 {
                kind = .quote
            }
        }

        let visible = text.filter { !$0.isWhitespace }
        if removal == nil, !visible.contains(where: { $0.isLetter || $0.isNumber }) {
            removal = .strayMark
        }

        var flag: String?
        if removal == nil {
            let letters = visible.count(where: \.isLetter)
            // Bible references ("Deut. 12:5; 1 Sam. 4:21") are mostly numbers but are real text.
            if !visible.isEmpty, letters * 2 < visible.count, kind != .listItem,
                text.firstMatch(of: verseReference) == nil
            {
                flag = "Mostly numbers or symbols; might be part of a figure or table."
            } else if entries.allSatisfy(\.nearEdge), kind == .paragraph, wordCount <= 12 {
                flag = "Near the edge of the page; might be a header or footer."
            }
        }

        let block = Block(
            page: page.index, bounds: bounds, fontSize: fontSize, text: text, kind: kind,
            removal: removal, flag: flag, fromOCR: page.usedOCR)
        let last = entries[entries.count - 1]
        let lastIsFull = last.line.bounds.maxX >= last.columnRight - max(last.line.fontSize, 1) * 2
        return Draft(block: block, column: first.column, lastLineIsFull: lastIsFull)
    }

    nonisolated(unsafe) private static let verseReference = /\d+:\d+/

    /// Removes note numbers printed at full size after a sentence, as in "the margin).1 Because".
    /// Only digits right after closing punctuation that follows a letter or bracket, and before
    /// a capital or the end, so "verse 3.1" and "in 1990.2" are left alone.
    static func removingInlineNoteMarkers(from text: String) -> String {
        text.replacing(inlineNoteMarker) { String($0.output.1) }
    }

    nonisolated(unsafe) private static let inlineNoteMarker =
        /([\p{L})\]][.!?][)”’"]?)\d{1,3}(?=\s+[A-Z‘“"(]|$)/

    /// Ligatures and odd spaces from PDF fonts, which speech engines read badly.
    static func normalized(_ text: String) -> String {
        var result = text
        for (ligature, letters) in [
            ("ﬀ", "ff"), ("ﬁ", "fi"), ("ﬂ", "fl"), ("ﬃ", "ffi"), ("ﬄ", "ffl"), ("ﬅ", "st"), ("ﬆ", "st"),
        ] {
            result = result.replacingOccurrences(of: ligature, with: letters)
        }
        return result.replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: - Joining across columns and pages

    /// Joins a paragraph that continues in the next column or on the next page,
    /// skipping removed blocks (headers, footnotes) in between.
    private static func mergeContinuedParagraphs(_ drafts: [Draft], vocabulary: Vocabulary) -> [Draft] {
        var result: [Draft] = []
        var openBlock: Int?
        for draft in drafts {
            if draft.block.isRemoved {
                result.append(draft)
                continue
            }
            // A list item or quote that runs onto the next page continues as plain text there.
            let continuable: Set<Block.Kind> = [.paragraph, .listItem, .quote]
            guard continuable.contains(draft.block.kind) else {
                openBlock = nil
                result.append(draft)
                continue
            }
            // Text wrapped beside a picture is indented like a quote; a real quote does not
            // start mid-sentence in lowercase.
            let wrappedText = draft.block.kind == .quote && draft.block.text.first?.isLowercase == true
            if let index = openBlock,
                draft.block.kind == .paragraph || draft.block.kind == result[index].block.kind || wrappedText,
                continues(result[index], with: draft)
            {
                result[index].block.text = vocabulary.join(result[index].block.text, draft.block.text)
                // Remember where the text went on, so clicking either part on the PDF selects it.
                if result[index].block.page == draft.block.page && result[index].column == draft.column {
                    result[index].block.bounds = result[index].block.bounds.union(draft.block.bounds)
                } else {
                    result[index].block.continuations =
                        (result[index].block.continuations ?? []) + draft.block.regions
                }
                result[index].lastLineIsFull = draft.lastLineIsFull
                continue
            }
            result.append(draft)
            openBlock = result.count - 1
        }
        return result
    }

    private static func continues(_ previous: Draft, with next: Draft) -> Bool {
        let earlier = previous.block.text
        guard !endsWithTerminalPunctuation(earlier), let firstLetter = next.block.text.first else { return false }
        if firstLetter.isLowercase { return true }
        let movedOn = next.block.page != previous.block.page || next.column != previous.column
        let sameSize = abs(next.block.fontSize - previous.block.fontSize) <= previous.block.fontSize * 0.1
        return movedOn && sameSize && previous.lastLineIsFull
    }

    // MARK: - Hyphenation

    /// Words in the document, used to decide whether a line-end hyphen is part of the word.
    struct Vocabulary {
        private var words: Set<String> = []

        init(pages: [ExtractedPage]) {
            for line in pages.flatMap(\.lines) {
                let tokens = line.text.split(whereSeparator: \.isWhitespace)
                for (index, token) in tokens.enumerated() {
                    let word = token.trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "-")))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                    // A hyphen at the end of a line is a break, not a spelling.
                    if index == tokens.count - 1 && token.hasSuffix("-") { continue }
                    if !word.isEmpty { words.insert(word.lowercased()) }
                }
            }
        }

        /// Joins two lines of one paragraph, repairing a word broken by a hyphen.
        /// The hyphen is kept when the document never spells the joined word and either
        /// spells it with a hyphen elsewhere ("well-known") or uses both halves as words
        /// on their own, as when a hyphen stands in for a dash ("people-yet").
        func join(_ first: String, _ second: String) -> String {
            let head = first.trimmingCharacters(in: .whitespaces)
            let tail = second.trimmingCharacters(in: .whitespaces)
            guard let last = head.last, let next = tail.first else { return head + tail }
            if last == "\u{00AD}" { return String(head.dropLast()) + tail }
            if "-‐".contains(last), head.dropLast().last?.isLetter == true {
                // Before a capital it is a real hyphen: "Priest-King".
                guard next.isLowercase else { return head + tail }
                let before = head.dropLast().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
                let after = String(tail.prefix(while: \.isLetter))
                let joined = (before + after).lowercased()
                if !words.contains(joined),
                    words.contains((before + "-" + after).lowercased())
                        || (words.contains(before.lowercased()) && words.contains(after.lowercased()))
                {
                    return head + tail
                }
                return String(head.dropLast()) + tail
            }
            if "—–/".contains(last) { return head + tail }
            return head + " " + tail
        }
    }
}
