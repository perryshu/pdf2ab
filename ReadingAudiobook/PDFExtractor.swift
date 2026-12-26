import AppKit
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
}

struct ExtractedPage: Sendable {
    var index: Int
    var bounds: CGRect
    var lines: [ExtractedLine]
    var usedOCR: Bool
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

    /// Reads every page. `progress` is called after each page with the pages done and the total.
    static func extract(
        from url: URL, progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> [ExtractedPage] {
        guard let document = PDFDocument(url: url) else { throw ExtractionError.unreadable }
        guard !document.isLocked else { throw ExtractionError.locked }

        var pages: [ExtractedPage] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let textLines = lines(from: page)
            let visible = textLines.reduce(0) { $0 + $1.text.count(where: { !$0.isWhitespace }) }
            if visible >= minimumTextCharacters {
                pages.append(
                    ExtractedPage(index: index, bounds: page.bounds(for: .mediaBox), lines: textLines, usedOCR: false))
            } else if let (bounds, image) = renderForOCR(page) {
                var ocrLines = try await recognizeText(in: image, pageSize: bounds.size)
                var pageBounds = bounds
                // Vision measures from the image corner; page space may not start at zero.
                if page.rotation % 360 == 0 {
                    let box = page.bounds(for: .mediaBox)
                    pageBounds = box
                    for index in ocrLines.indices {
                        ocrLines[index].bounds = ocrLines[index].bounds.offsetBy(dx: box.minX, dy: box.minY)
                    }
                }
                pages.append(ExtractedPage(index: index, bounds: pageBounds, lines: ocrLines, usedOCR: true))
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
                let text = (line.topCandidates(1).first?.string ?? line.transcript)
                    .trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let box = line.boundingBox.toImageCoordinates(pageSize, origin: .lowerLeft)
                // OCR has no font size; the line height is a consistent stand-in within a page.
                let height = min(Double(box.height), lineHeight(line, pageSize: pageSize))
                var size = height
                if let median = paragraphHeight[line], abs(height - median) <= median * 0.15 { size = median }
                let bounds = CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height)
                lines.append(
                    ExtractedLine(text: text, bounds: bounds, fontSize: size, isBold: false, row: lines.count))
            }
        }
        return lines
    }

    /// Height along the line's own left edge. On a slightly tilted scan the axis-aligned
    /// box is taller than the line.
    private static func lineHeight(_ line: RecognizedTextObservation, pageSize: CGSize) -> Double {
        let top = line.topLeft.cgPoint, bottom = line.bottomLeft.cgPoint
        return Double(hypot((top.x - bottom.x) * pageSize.width, (top.y - bottom.y) * pageSize.height))
    }
}
