import AppKit
import CoreImage
import PDFKit
import Vision

/// One printed line, or one piece of it when it has wide gaps (columns, table cells).
struct ExtractedLine: Hashable, Sendable {
    var text: String
    /// PDF points, origin at the bottom left of the page.
    var bounds: CGRect
    var fontSize: Double
    var isBold: Bool
    /// Pieces cut from the same printed line share a row number.
    var row: Int
    /// How sure Vision was of a scanned line, 0 to 1. Nil for a PDF's own text.
    var confidence: Double? = nil
}

struct ExtractedPage: Sendable {
    var index: Int
    var bounds: CGRect
    var lines: [ExtractedLine]
    var usedOCR: Bool
    /// Printed text on a scanned page that could not be read, in PDF points.
    var unreadRegions: [CGRect] = []
    /// The page is a picture covering the whole page, with text from OCR software laid over it.
    var hasPageImage = false

    /// Read from a picture of the page, by Vision or by whoever made the PDF, so words may be misread.
    var isScan: Bool { usedOCR || hasPageImage }
}

enum ExtractionError: LocalizedError {
    case unreadable
    case locked
    case noText

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This file could not be opened as a PDF. Try exporting it as a PDF again."
        case .locked: return "This PDF is password protected. Open it in Preview, remove the password, and add it again."
        case .noText: return "No text was found in this PDF."
        }
    }
}

enum PDFExtractor {
    /// Pages with fewer visible characters than this are treated as scans.
    static let minimumTextCharacters = 20
    /// Gaps wider than this many font sizes split a line into pieces.
    static let pieceGap = 1.5

    /// Extra Vision reads allowed per page of the document for re-reading doubtful lines,
    /// shared by all pages so a few bad pages can use more. Each line takes at most two.
    static let retriesPerPage = 4

    /// Reads every page. `progress` is called after each page with the pages done and the total.
    /// `knownWords` are words the person added to the dictionary, so they never make a
    /// scanned line look doubtful.
    static func extract(
        from url: URL, knownWords: Set<String> = [],
        progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> [ExtractedPage] {
        guard let document = PDFDocument(url: url) else { throw ExtractionError.unreadable }
        guard !document.isLocked else { throw ExtractionError.locked }

        var retries = document.pageCount * retriesPerPage
        var pages: [ExtractedPage] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let textLines = lines(from: page)
            let visible = textLines.reduce(0) { $0 + $1.text.count(where: { !$0.isWhitespace }) }
            if visible >= minimumTextCharacters {
                pages.append(
                    ExtractedPage(
                        index: index, bounds: page.bounds(for: .mediaBox), lines: textLines, usedOCR: false,
                        hasPageImage: PageImage.isPictureOfText(page, lines: textLines)))
            } else if let (bounds, image) = renderForOCR(page) {
                var (ocrLines, unread) = try await readScan(image, pageSize: bounds.size)
                ocrLines = try await rereadDoubtful(
                    ocrLines, in: image, pageSize: bounds.size, retries: &retries, knownWords: knownWords)
                var pageBounds = bounds
                // Vision measures from the image corner; page space may not start at zero.
                if page.rotation % 360 == 0 {
                    let box = page.bounds(for: .mediaBox)
                    pageBounds = box
                    for index in ocrLines.indices {
                        ocrLines[index].bounds = ocrLines[index].bounds.offsetBy(dx: box.minX, dy: box.minY)
                    }
                    unread = unread.map { $0.offsetBy(dx: box.minX, dy: box.minY) }
                }
                pages.append(
                    ExtractedPage(
                        index: index, bounds: pageBounds, lines: ocrLines, usedOCR: true, unreadRegions: unread))
            }
            progress(index + 1, document.pageCount)
        }
        guard pages.contains(where: { !$0.lines.isEmpty }) else { throw ExtractionError.noText }
        return pages
    }

    // MARK: - Text layer

    private struct Glyph {
        var unit: UInt16
        var bounds: CGRect
        var size: Double
        var isBold: Bool
        var isSpace: Bool
        var hasBox: Bool

        /// Counts toward a line's position and size.
        var isVisible: Bool { !isSpace && hasBox }
    }

    static func lines(from page: PDFPage) -> [ExtractedLine] {
        guard let string = page.string, !string.isEmpty else { return [] }
        let text = string as NSString
        let attributed = page.attributedString
        let hasFonts = attributed?.length == text.length

        var result: [ExtractedLine] = []
        var current: [Glyph] = []
        var row = 0
        var glyphIndex = 0
        for index in 0..<text.length {
            let unit = text.character(at: index)
            if unit == 10 || unit == 13 {
                result += pieces(of: current, row: &row)
                current = []
                continue
            }
            let bounds = glyphBounds(forCharacterAt: index, on: page, nextGlyph: &glyphIndex)
            var size = Double(bounds.height)
            var isBold = false
            if hasFonts, let font = attributed?.attribute(.font, at: index, effectiveRange: nil) as? NSFont {
                // Some generators draw 1 pt fonts scaled up by the text matrix; the box height is right there.
                if font.pointSize >= 3 { size = Double(font.pointSize) }
                isBold = isBoldFont(font)
            }
            let isSpace = Character(Unicode.Scalar(unit) ?? " ").isWhitespace
            // A character at a wrap point can get a box spanning two lines; keep its text, not its box.
            let hasBox = !bounds.isEmpty && bounds.width < size * 3 && bounds.height < size * 2.5
            current.append(Glyph(unit: unit, bounds: bounds, size: size, isBold: isBold, isSpace: isSpace, hasBox: hasBox))
        }
        result += pieces(of: current, row: &row)
        return result
    }

    /// The box of the glyph drawn for one character of `page.string`.
    ///
    /// `characterBounds(at:)` counts glyphs, not characters: a ligature such as "fi" is
    /// one glyph for two characters, and the line breaks PDFKit adds to `page.string`
    /// are no glyph at all, so the two indexes drift apart. A one-character selection
    /// uses the string's index and has the right horizontal position, but can be as tall
    /// as a whole paragraph. So walk the glyphs in step with the text, matching each
    /// character to the glyph that starts where its selection starts.
    private static func glyphBounds(forCharacterAt index: Int, on page: PDFPage, nextGlyph: inout Int) -> CGRect {
        guard let selection = page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page),
            !selection.isEmpty
        else { return .zero }
        // Next glyph first, then the previous one (second letter of a ligature), then
        // further ahead to catch up after characters that had no glyph.
        let candidates = [nextGlyph, nextGlyph - 1] + Array((nextGlyph + 1)..<(nextGlyph + 120))
        for candidate in candidates where candidate >= 0 && candidate < page.numberOfCharacters {
            let glyph = page.characterBounds(at: candidate)
            if abs(glyph.minX - selection.minX) <= 1.5, glyph.midY >= selection.minY - 1,
                glyph.midY <= selection.maxY + 1
            {
                nextGlyph = max(nextGlyph, candidate + 1)
                return glyph
            }
        }
        // Spaces PDFKit inserts between separate runs have no glyph. The selection box
        // is a rough fallback; oversized boxes are ignored when measuring lines.
        return selection
    }

    private static func isBoldFont(_ font: NSFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        let name = font.fontName.lowercased()
        return ["bold", "black", "heavy", "semibold", "demi"].contains { name.contains($0) }
    }

    private static let superscriptMarks = Set("0123456789*†‡§,".utf16)
    private static let unicodeSuperscripts = Set("¹²³⁰⁴⁵⁶⁷⁸⁹".utf16)

    /// Splits the text between two line breaks into printed lines and pieces, and drops
    /// superscript footnote markers. PDFKit sometimes joins all the lines of a paragraph
    /// without a break, so a move to another line also starts a new row.
    private static func pieces(of glyphs: [Glyph], row: inout Int) -> [ExtractedLine] {
        guard glyphs.contains(where: { !$0.isSpace }) else { return [] }
        let visible = glyphs.filter(\.isVisible)
        // No usable boxes at all: keep the text with a rough position rather than lose it.
        guard !visible.isEmpty else {
            let boxes = glyphs.map(\.bounds).filter { !$0.isEmpty }
            let text = String(decoding: glyphs.map(\.unit), as: UTF16.self).trimmingCharacters(in: .whitespaces)
            defer { row += 1 }
            return [
                ExtractedLine(
                    text: text, bounds: boxes.reduce(CGRect.null) { $0.union($1) }.standardized,
                    fontSize: mostCommonSize(glyphs), isBold: false, row: row)
            ]
        }
        let dominant = mostCommonSize(visible)

        // A footnote marker is small and attached to the word before it, as in "evidence.¹".
        // Browsers set superscripts at 83% of the text size.
        var markers = Set<Int>()
        for index in glyphs.indices.dropFirst() where !glyphs[index - 1].isSpace || markers.contains(index - 1) {
            let glyph = glyphs[index]
            if unicodeSuperscripts.contains(glyph.unit)
                || (superscriptMarks.contains(glyph.unit) && glyph.size <= dominant * 0.86)
            {
                markers.insert(index)
            }
        }

        var groups: [(row: Int, glyphs: [Glyph])] = [(row, [])]
        var lastVisible: Glyph?
        // Vertical extent of the printed line so far. Glyph boxes hug the ink, so a period
        // and a closing quote sit at different heights; only a glyph clear of the whole
        // line's extent is on another line.
        var lineSpan = CGRect.null
        for (index, glyph) in glyphs.enumerated() where !markers.contains(index) {
            if glyph.isVisible, let last = lastVisible {
                let newLine = glyph.bounds.maxY < lineSpan.minY || glyph.bounds.minY > lineSpan.maxY
                if newLine {
                    row += 1
                    lineSpan = .null
                }
                let wideGap = glyph.bounds.minX - last.bounds.maxX > pieceGap * dominant
                // A list number or bullet set apart from its text stays with it.
                if newLine || (wideGap && !isListMarker(groups[groups.count - 1].glyphs)) {
                    groups.append((row, []))
                }
            }
            groups[groups.count - 1].glyphs.append(glyph)
            if glyph.isVisible {
                lastVisible = glyph
                lineSpan = lineSpan.union(glyph.bounds)
            }
        }
        row += 1

        // A piece with no usable boxes joins its neighbour so its text is never dropped.
        var merged: [(row: Int, glyphs: [Glyph])] = []
        for group in groups {
            if !group.glyphs.contains(where: \.isVisible), !merged.isEmpty {
                merged[merged.count - 1].glyphs += group.glyphs
            } else if let last = merged.last, !last.glyphs.contains(where: \.isVisible) {
                merged[merged.count - 1] = (group.row, last.glyphs + group.glyphs)
            } else {
                merged.append(group)
            }
        }

        return merged.compactMap { group in
            let visible = group.glyphs.filter(\.isVisible)
            guard !visible.isEmpty else { return nil }
            let text = String(decoding: group.glyphs.map(\.unit), as: UTF16.self)
                .trimmingCharacters(in: .whitespaces)
            let bounds = visible.dropFirst().reduce(visible[0].bounds) { $0.union($1.bounds) }
            let boldCount = visible.count(where: \.isBold)
            return ExtractedLine(
                text: text, bounds: bounds, fontSize: mostCommonSize(visible),
                isBold: boldCount * 2 > visible.count, row: group.row)
        }
    }

    nonisolated(unsafe) private static let listMarker = /(?:\d{1,3}|[a-zA-Z]|[ivxIVX]{1,4})[.)]|[•▪◦‣●○■□–—*-]/

    private static func isListMarker(_ glyphs: [Glyph]) -> Bool {
        let text = String(decoding: glyphs.map(\.unit), as: UTF16.self).trimmingCharacters(in: .whitespaces)
        return text.wholeMatch(of: listMarker) != nil
    }

    private static func mostCommonSize(_ glyphs: [Glyph]) -> Double {
        var counts: [Double: Int] = [:]
        for glyph in glyphs { counts[(glyph.size * 2).rounded() / 2, default: 0] += 1 }
        return counts.max { $0.value < $1.value || ($0.value == $1.value && $0.key < $1.key) }?.key ?? 0
    }

    // MARK: - Scanned pages

    /// Renders the page as displayed (rotation applied) at 4x, about 288 dpi. On a real
    /// photocopied article Vision misread more at 3x and skipped whole lines at 5x.
    private static func renderForOCR(_ page: PDFPage) -> (CGRect, CGImage)? {
        let box = page.bounds(for: .mediaBox)
        let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        let scale = 4.0
        let image = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return (CGRect(origin: .zero, size: size), cgImage)
    }

    /// Reads a page image, then re-reads each band of printed text Vision skipped from a crop
    /// of the page, which it usually reads. Returns the lines and the regions still unread.
    static func readScan(_ image: CGImage, pageSize: CGSize) async throws -> (lines: [ExtractedLine], unread: [CGRect]) {
        var lines = try await recognizeText(in: image, pageSize: pageSize)
        let missed = unreadTextRegions(in: image, pageSize: pageSize, read: lines.map(\.bounds))
        guard !missed.isEmpty else { return (lines, []) }

        let page = CGRect(origin: .zero, size: pageSize)
        let left = lines.map(\.bounds.minX).min() ?? 0
        let right = lines.map(\.bounds.maxX).max() ?? pageSize.width
        let scale = Double(image.width) / pageSize.width
        for region in missed {
            try Task.checkCancellation()
            // The whole text column with a margin, so words cut at the region's edge are read whole.
            let margin = max(region.height * 0.2, 6)
            let minX = min(left, region.minX) - margin, maxX = max(right, region.maxX) + margin
            let area = CGRect(x: minX, y: region.minY - margin, width: maxX - minX, height: region.height + margin * 2)
                .intersection(page)
            let pixels = CGRect(
                x: area.minX * scale, y: (pageSize.height - area.maxY) * scale, width: area.width * scale,
                height: area.height * scale
            ).integral
            guard !area.isEmpty, let crop = image.cropping(to: pixels) else { continue }
            for var line in try await recognizeText(in: crop, pageSize: area.size) {
                line.bounds = line.bounds.offsetBy(dx: area.minX, dy: area.minY)
                // The margin can take in parts of lines already read.
                let alreadyRead = lines.contains { existing in
                    let overlap = existing.bounds.intersection(line.bounds)
                    let smaller = min(existing.bounds.width * existing.bounds.height, line.bounds.width * line.bounds.height)
                    return !overlap.isNull && overlap.width * overlap.height > smaller * 0.5
                }
                if !alreadyRead {
                    line.row = lines.count
                    lines.append(line)
                }
            }
        }
        return (lines, unreadTextRegions(in: image, pageSize: pageSize, read: lines.map(\.bounds)))
    }

    nonisolated(unsafe) private static let imageContext = CIContext()

    /// Reads each doubtful line again from a crop of the page: first as it is, then turned grey
    /// with more contrast and sharpened. On two scanned books the plain crop fixed 5 of 6
    /// garbled lines, including two lines Vision had merged into one. Enlarging the crop made
    /// things worse, so it is not tried. A reading is kept only if it is no longer doubtful,
    /// or has fewer unknown words, and does not lose words.
    static func rereadDoubtful(
        _ lines: [ExtractedLine], in image: CGImage, pageSize: CGSize, retries: inout Int, knownWords: Set<String>
    ) async throws -> [ExtractedLine] {
        var lines = lines
        let page = CGRect(origin: .zero, size: pageSize)
        let left = lines.map(\.bounds.minX).min() ?? 0
        let right = lines.map(\.bounds.maxX).max() ?? pageSize.width
        let scale = Double(image.width) / pageSize.width

        for target in lines {
            guard retries > 0 else { break }
            guard await Quality.isDoubtful(target, known: knownWords) else { continue }
            let others = lines.filter { $0 != target }
            var best: [ExtractedLine]?
            var bestUnknown = await Quality.unknownWordRanges(in: target.text, known: knownWords).count
            let targetWords = target.text.split(whereSeparator: \.isWhitespace).count

            for cleaned in [false, true] {
                guard retries > 0 else { break }
                try Task.checkCancellation()
                retries -= 1
                // The whole column, so cut-off words are read whole; slivers of the lines above
                // and below are dropped below.
                let margin = max(target.bounds.height * 0.3, 4)
                let area = CGRect(
                    x: left - margin, y: target.bounds.minY - margin, width: right - left + margin * 2,
                    height: target.bounds.height + margin * 2
                ).intersection(page)
                let pixels = CGRect(
                    x: area.minX * scale, y: (pageSize.height - area.maxY) * scale, width: area.width * scale,
                    height: area.height * scale
                ).integral
                guard !area.isEmpty, var crop = image.cropping(to: pixels) else { break }
                if cleaned {
                    let filtered = CIImage(cgImage: crop)
                        .applyingFilter(
                            "CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.4])
                        .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 2, kCIInputIntensityKey: 0.8])
                    guard let output = imageContext.createCGImage(filtered, from: filtered.extent) else { break }
                    crop = output
                }
                let found = try await recognizeText(in: crop, pageSize: area.size)
                    .map { line in
                        var line = line
                        line.bounds = line.bounds.offsetBy(dx: area.minX, dy: area.minY)
                        return line
                    }
                    .filter { line in
                        line.bounds.midY >= target.bounds.minY && line.bounds.midY <= target.bounds.maxY
                            && !others.contains { overlapsMostly($0.bounds, line.bounds) }
                    }
                let words = found.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
                guard !found.isEmpty, Double(words) >= Double(targetWords) * 0.7 else { continue }

                var unknown = 0
                var stillDoubtful = false
                for line in found {
                    unknown += await Quality.unknownWordRanges(in: line.text, known: knownWords).count
                    if await Quality.isDoubtful(line, known: knownWords) { stillDoubtful = true }
                }
                if !stillDoubtful {
                    best = found
                    break
                }
                if unknown < bestUnknown {
                    best = found
                    bestUnknown = unknown
                }
            }

            if let best, let index = lines.firstIndex(of: target) {
                let replacement = best.enumerated().map { offset, line in
                    var line = line
                    line.row = offset == 0 ? target.row : lines.count + offset
                    return line
                }
                lines.replaceSubrange(index...index, with: replacement)
            }
        }
        return lines
    }

    /// More than half of the smaller box is covered by the other.
    private static func overlapsMostly(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        let smaller = min(a.width * a.height, b.width * b.height)
        return !overlap.isNull && overlap.width * overlap.height > smaller * 0.5
    }

    static func recognizeText(in image: CGImage, pageSize: CGSize) async throws -> [ExtractedLine] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        request.textRecognitionOptions.useLanguageCorrection = true
        let observations = try await request.perform(on: image)

        var lines: [ExtractedLine] = []
        for observation in observations {
            // Measured line height changes with the letters in the line (descenders, brackets),
            // so lines close to their paragraph's median height take that median instead.
            var paragraphHeight: [RecognizedTextObservation: Double] = [:]
            for paragraph in observation.document.paragraphs {
                let heights = paragraph.lines.map { lineHeight($0, pageSize: pageSize) }.sorted()
                guard !heights.isEmpty else { continue }
                let median = heights[heights.count / 2]
                for line in paragraph.lines { paragraphHeight[line] = median }
            }
            for line in observation.document.text.lines {
                let candidate = line.topCandidates(1).first
                let text = (candidate?.string ?? line.transcript).trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let box = line.boundingBox.toImageCoordinates(pageSize, origin: .lowerLeft)
                // OCR has no font size; the line height is a consistent stand-in within a page.
                let height = min(Double(box.height), lineHeight(line, pageSize: pageSize))
                var size = height
                if let median = paragraphHeight[line], abs(height - median) <= median * 0.15 { size = median }
                let bounds = CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height)
                lines.append(
                    ExtractedLine(
                        text: text, bounds: bounds, fontSize: size, isBold: false, row: lines.count,
                        confidence: candidate.map { Double($0.confidence) }))
            }
        }
        return lines
    }

    // MARK: - Finding a word

    /// Where the `occurrence`-th copy of a word in a block is printed, counting from 0 in
    /// reading order, so the PDF can point at it. From the text layer when the page has one;
    /// otherwise the block's area is read again, as only whole lines were kept from the first read.
    static func locateWord(
        _ word: String, occurrence: Int, in regions: [Block.Region], of url: URL
    ) async -> Block.Region? {
        guard let document = PDFDocument(url: url) else { return nil }
        var found: [Block.Region] = []
        for region in regions {
            guard let page = document.page(at: region.page) else { continue }
            for bounds in textLayerMatches(of: word, on: page, within: region.bounds) {
                found.append(Block.Region(page: region.page, bounds: bounds))
            }
        }
        if found.isEmpty {
            for region in regions {
                guard let page = document.page(at: region.page) else { continue }
                for bounds in await scannedMatches(of: word, on: page, within: region.bounds) {
                    found.append(Block.Region(page: region.page, bounds: bounds))
                }
            }
        }
        guard !found.isEmpty else { return nil }
        return found[min(occurrence, found.count - 1)]
    }

    /// Ranges of a word in text that are not part of a longer word.
    static func wholeWordRanges(of word: String, in text: String) -> [NSRange] {
        let pattern = "(?<![\\p{L}'’])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private static func textLayerMatches(of word: String, on page: PDFPage, within area: CGRect) -> [CGRect] {
        guard let text = page.string else { return [] }
        let area = area.insetBy(dx: -4, dy: -4)
        return wholeWordRanges(of: word, in: text).compactMap { range in
            guard let bounds = page.selection(for: range)?.bounds(for: page),
                area.contains(CGPoint(x: bounds.midX, y: bounds.midY))
            else { return nil }
            return bounds
        }
    }

    private static func scannedMatches(of word: String, on page: PDFPage, within area: CGRect) async -> [CGRect] {
        // The same misreading usually comes back; if not, the word closest in spelling.
        var exact: [CGRect] = []
        var closest: (distance: Int, bounds: CGRect)?
        for found in await scannedWords(on: page, within: area) {
            if found.text == word {
                exact.append(found.bounds)
            } else {
                let distance = Quality.editDistance(Array(found.text.lowercased()), Array(word.lowercased()))
                if distance <= 2, distance < (closest?.distance ?? .max) { closest = (distance, found.bounds) }
            }
        }
        if !exact.isEmpty { return exact }
        return closest.map { [$0.bounds] } ?? []
    }

    /// Reads an area of a scanned page again and returns its words with their boxes in page
    /// space, in reading order.
    private static func scannedWords(on page: PDFPage, within area: CGRect) async -> [(text: String, bounds: CGRect)] {
        guard page.rotation % 360 == 0, let (pageRect, image) = renderForOCR(page) else { return [] }
        let box = page.bounds(for: .mediaBox)
        // Vision measures from the image corner; blocks are in page space.
        let local = area.offsetBy(dx: -box.minX, dy: -box.minY).insetBy(dx: -6, dy: -6).intersection(pageRect)
        let scale = Double(image.width) / pageRect.width
        let pixels = CGRect(
            x: local.minX * scale, y: (pageRect.height - local.maxY) * scale, width: local.width * scale,
            height: local.height * scale
        ).integral
        guard !local.isEmpty, let crop = image.cropping(to: pixels) else { return [] }
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        request.textRecognitionOptions.useLanguageCorrection = true
        guard let observations = try? await request.perform(on: crop) else { return [] }

        // Top of the area first, so copies are counted in reading order.
        let lines = observations.flatMap(\.document.text.lines).sorted {
            $0.boundingBox.origin.y > $1.boundingBox.origin.y
        }
        var words: [(text: String, bounds: CGRect)] = []
        for line in lines {
            guard let candidate = line.topCandidates(1).first else { continue }
            let string = candidate.string
            string.enumerateSubstrings(in: string.startIndex..., options: .byWords) { token, range, _, _ in
                guard let token, let rectangle = candidate.boundingBox(for: range) else { return }
                let found = rectangle.boundingBox.toImageCoordinates(local.size, origin: .lowerLeft)
                words.append((token, found.offsetBy(dx: local.minX + box.minX, dy: local.minY + box.minY)))
            }
        }
        return words
    }

    // MARK: - The word under a click

    /// The word printed at a point on the PDF, and which copy of that word in the block it is,
    /// counted from 0 in reading order the same way `locateWord` counts. `regions` are the
    /// block's regions up to and including the clicked one, which comes last. A scanned page
    /// is read again around the block, as only whole lines were kept from the first read.
    static func word(
        at point: CGPoint, in regions: [Block.Region], scanned: Bool, of url: URL
    ) async -> (word: String, occurrence: Int, bounds: CGRect)? {
        guard let clicked = regions.last, let document = PDFDocument(url: url),
            let clickedPage = document.page(at: clicked.page)
        else { return nil }

        if !scanned {
            guard let selection = clickedPage.selectionForWord(at: point), let string = selection.string else {
                return nil
            }
            let word = string.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            // Between words PDFKit can return the nearest one, which was not clicked.
            let bounds = selection.bounds(for: clickedPage)
            guard word.contains(where: \.isLetter), bounds.insetBy(dx: -2, dy: -2).contains(point) else { return nil }
            var earlier = 0
            for (index, region) in regions.enumerated() {
                guard let page = document.page(at: region.page) else { continue }
                let matches = textLayerMatches(of: word, on: page, within: region.bounds)
                if index == regions.count - 1 {
                    guard let hit = matches.firstIndex(where: { $0.intersects(bounds) }) else { return nil }
                    return (word, earlier + hit, matches[hit])
                }
                earlier += matches.count
            }
            return nil
        }

        var earlierWords: [String] = []
        for region in regions.dropLast() {
            guard let page = document.page(at: region.page) else { continue }
            earlierWords += await scannedWords(on: page, within: region.bounds).map(\.text)
            if Task.isCancelled { return nil }
        }
        let words = await scannedWords(on: clickedPage, within: clicked.bounds)
        guard !Task.isCancelled,
            let hit = words.firstIndex(where: { $0.bounds.insetBy(dx: -2, dy: -2).contains(point) }),
            words[hit].text.contains(where: \.isLetter)
        else { return nil }
        let word = words[hit].text
        let occurrence = (earlierWords + words[..<hit].map(\.text)).filter { $0 == word }.count
        return (word, occurrence, words[hit].bounds)
    }

    /// Where the `occurrence`-th copy of a word read from the PDF is in a block's text. If the
    /// text spells it differently, as when a scan is read differently the second time, the
    /// closest spellings are counted instead. Nil when no word is close enough or the copies
    /// do not add up, as marking the wrong word is worse than marking none.
    static func range(ofWord word: String, occurrence: Int, in text: String) -> NSRange? {
        let exact = wholeWordRanges(of: word, in: text)
        if !exact.isEmpty { return occurrence < exact.count ? exact[occurrence] : nil }

        let limit = word.count <= 2 ? 0 : word.count <= 4 ? 1 : 2
        let target = Array(word.lowercased())
        var best: [NSRange] = []
        var bestDistance = limit + 1
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { token, range, _, _ in
            guard let token else { return }
            let distance = Quality.editDistance(Array(token.lowercased()), target)
            guard distance <= limit else { return }
            if distance < bestDistance {
                bestDistance = distance
                best = [NSRange(range, in: text)]
            } else if distance == bestDistance {
                best.append(NSRange(range, in: text))
            }
        }
        return occurrence < best.count ? best[occurrence] : nil
    }

    // MARK: - Text Vision did not read

    /// Bands of printed text on the page image that no recognized line covers, in page points.
    /// Vision sometimes skips whole lines of clear text, so the ink is checked directly: each
    /// band of ink shaped like a line of text should mostly fall inside a recognized line.
    static func unreadTextRegions(in image: CGImage, pageSize: CGSize, read: [CGRect]) -> [CGRect] {
        // Half the render resolution is plenty to see lines of text.
        let width = image.width / 2, height = image.height / 2
        guard width > 0, height > 0, pageSize.width > 0 else { return [] }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        let scale = Double(width) / pageSize.width  // pixels per point
        func isInk(_ x: Int, _ y: Int) -> Bool { pixels[y * width + x] < 128 }

        // Scanner shadows and page edges run the height of the page; they are not text.
        var ignoredColumn = [Bool](repeating: false, count: width)
        for x in 0..<width {
            var count = 0
            for y in 0..<height where isInk(x, y) { count += 1 }
            ignoredColumn[x] = count > height / 2
        }

        let heights = read.map(\.height).sorted()
        let lineHeight = max((heights.isEmpty ? 10 : heights[heights.count / 2]) * scale, 4)
        // Recognized lines in pixel rows from the top, padded a little.
        let readBoxes = read.map { box in
            CGRect(
                x: box.minX * scale, y: (pageSize.height - box.maxY) * scale, width: box.width * scale,
                height: box.height * scale
            ).insetBy(dx: -lineHeight * 0.3, dy: -lineHeight * 0.3)
        }

        // Bands are found in vertical strips: across a whole page a slightly tilted scan's
        // lines overlap and no white row separates them.
        var unread: [CGRect] = []
        let strips = 4
        for strip in 0..<strips {
            let left = width * strip / strips, right = width * (strip + 1) / strips
            var rowInk = [Int](repeating: 0, count: height)
            for y in 0..<height {
                for x in left..<right where !ignoredColumn[x] && isInk(x, y) { rowInk[y] += 1 }
            }
            var y = 0
            while y < height {
                guard rowInk[y] >= 2 else {
                    y += 1
                    continue
                }
                let top = y
                while y < height && (rowInk[y] >= 2 || (y + 1 < height && rowInk[y + 1] >= 2)) { y += 1 }
                let bandHeight = y - top
                // Lines of text, not specks, rules or pictures.
                guard Double(bandHeight) >= lineHeight * 0.4, Double(bandHeight) <= lineHeight * 3 else { continue }

                var columnInk = [Int](repeating: 0, count: width)
                for row in top..<y {
                    for x in left..<right where !ignoredColumn[x] && isInk(x, row) { columnInk[x] += 1 }
                }
                // Runs of ink along the band, joined across word gaps.
                var x = left
                while x < right {
                    guard columnInk[x] > 0 else {
                        x += 1
                        continue
                    }
                    let start = x
                    var lastInk = x
                    while x < right && Double(x - lastInk) <= lineHeight * 1.5 {
                        if columnInk[x] > 0 { lastInk = x }
                        x += 1
                    }
                    let segmentWidth = lastInk + 1 - start
                    let ink = columnInk[start...lastInk].reduce(0, +)
                    let density = Double(ink) / Double(segmentWidth * bandHeight)
                    // Letters and words break the ink up; a scan's dark edge or a rule does not.
                    let breaks = (start...lastInk).dropFirst().count { columnInk[$0] > 0 && columnInk[$0 - 1] == 0 }
                    guard Double(segmentWidth) >= lineHeight * 3, density >= 0.04, density <= 0.4,
                        Double(breaks) >= Double(segmentWidth) / (lineHeight * 3)
                    else { continue }

                    var covered = 0
                    for row in top..<y {
                        for column in start...lastInk where !ignoredColumn[column] && isInk(column, row) {
                            let point = CGPoint(x: Double(column) + 0.5, y: Double(row) + 0.5)
                            if readBoxes.contains(where: { $0.contains(point) }) { covered += 1 }
                        }
                    }
                    if Double(covered) < Double(ink) * 0.4 {
                        unread.append(CGRect(x: start, y: top, width: segmentWidth, height: bandHeight))
                    }
                }
            }
        }

        // Neighbouring unread lines form one region; back to page points.
        var regions: [CGRect] = []
        for box in unread.sorted(by: { $0.minY < $1.minY }) {
            let near = box.insetBy(dx: -lineHeight, dy: -lineHeight * 1.5)
            if let index = regions.lastIndex(where: { $0.intersects(near) }) {
                regions[index] = regions[index].union(box)
            } else {
                regions.append(box)
            }
        }
        return regions.map { box in
            CGRect(
                x: box.minX / scale, y: pageSize.height - box.maxY / scale, width: box.width / scale,
                height: box.height / scale)
        }
    }

    /// Height along the line's own left edge. On a slightly tilted scan the axis-aligned
    /// box is taller than the line.
    private static func lineHeight(_ line: RecognizedTextObservation, pageSize: CGSize) -> Double {
        let top = line.topLeft.cgPoint, bottom = line.bottomLeft.cgPoint
        return Double(hypot((top.x - bottom.x) * pageSize.width, (top.y - bottom.y) * pageSize.height))
    }
}

/// Finds scanned pages that OCR software gave a text layer: a large picture with the page's
/// text laid over it. The picture's place comes from following the page's drawing commands.
/// A figure on a text page fails, because the body text is beside it, not on it.
enum PageImage {
    /// Share of the page the picture must cover. Scans are often cropped to the printed area,
    /// with white margins added around them: one measured 69%.
    static let minimumCover = 0.5
    /// Share of the text that must sit on the picture.
    static let minimumTextOnPicture = 0.9

    static func isPictureOfText(_ page: PDFPage, lines: [ExtractedLine]) -> Bool {
        guard let cgPage = page.pageRef, !lines.isEmpty else { return false }
        let box = cgPage.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return false }
        let walker = Walker()
        walker.scan(CGPDFContentStreamCreateWithPage(cgPage), ctm: .identity, depth: 0)
        let pageArea = box.width * box.height
        return walker.placements.contains { placed in
            let cover = placed.intersection(box)
            guard !cover.isNull, cover.width * cover.height >= pageArea * minimumCover else { return false }
            let picture = placed.insetBy(dx: -2, dy: -2)
            let onPicture = lines.filter { picture.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) }
            return Double(onPicture.count) >= Double(lines.count) * minimumTextOnPicture
        }
    }

    /// Tracks the drawing position through q, Q and cm, and records where pictures land.
    private final class Walker {
        var ctm = CGAffineTransform.identity
        var saved: [CGAffineTransform] = []
        var placements: [CGRect] = []
        var stream: CGPDFContentStreamRef?
        var depth = 0

        func scan(_ content: CGPDFContentStreamRef, ctm start: CGAffineTransform, depth: Int) {
            let outer = (ctm, saved, stream, self.depth)
            ctm = start
            saved = []
            stream = content
            self.depth = depth
            guard let table = Walker.operators else { return }
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
            (ctm, saved, stream, self.depth) = outer
        }

        private static func walker(_ info: UnsafeMutableRawPointer?) -> Walker? {
            info.map { Unmanaged<Walker>.fromOpaque($0).takeUnretainedValue() }
        }

        private static func number(_ scanner: CGPDFScannerRef) -> CGFloat? {
            var value: CGPDFReal = 0
            return CGPDFScannerPopNumber(scanner, &value) ? value : nil
        }

        nonisolated(unsafe) static let operators: CGPDFOperatorTableRef? = {
            guard let table = CGPDFOperatorTableCreate() else { return nil }
            CGPDFOperatorTableSetCallback(table, "q") { _, info in
                guard let walker = walker(info) else { return }
                walker.saved.append(walker.ctm)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, info in
                guard let walker = walker(info), let last = walker.saved.popLast() else { return }
                walker.ctm = last
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                guard let walker = walker(info),
                    let f = number(scanner), let e = number(scanner), let d = number(scanner),
                    let c = number(scanner), let b = number(scanner), let a = number(scanner)
                else { return }
                walker.ctm = CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f).concatenating(walker.ctm)
            }
            CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
                guard let walker = walker(info), let content = walker.stream else { return }
                var name: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(scanner, &name), let name,
                    let object = CGPDFContentStreamGetResource(content, "XObject", name)
                else { return }
                var xobject: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &xobject), let xobject,
                    let dictionary = CGPDFStreamGetDictionary(xobject)
                else { return }
                var subtype: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
                switch String(cString: subtype) {
                case "Image":
                    // A picture fills the unit square of the current drawing position.
                    walker.placements.append(CGRect(x: 0, y: 0, width: 1, height: 1).applying(walker.ctm))
                case "Form" where walker.depth < 3:
                    var matrix = CGAffineTransform.identity
                    var array: CGPDFArrayRef?
                    if CGPDFDictionaryGetArray(dictionary, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 {
                        var values = [CGFloat](repeating: 0, count: 6)
                        for index in 0..<6 {
                            var value: CGPDFReal = 0
                            if CGPDFArrayGetNumber(array, index, &value) { values[index] = value }
                        }
                        matrix = CGAffineTransform(
                            a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
                    }
                    var resources: CGPDFDictionaryRef?
                    _ = CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
                    let form = CGPDFContentStreamCreateWithStream(xobject, resources ?? dictionary, content)
                    walker.scan(form, ctm: matrix.concatenating(walker.ctm), depth: walker.depth + 1)
                default:
                    break
                }
            }
            return table
        }()
    }
}
