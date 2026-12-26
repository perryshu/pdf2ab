import Foundation
import Testing

@testable import ExtractCheck

private func blocks(_ url: URL) async throws -> [Block] {
    Cleaner.blocks(from: try await PDFExtractor.extract(from: url))
}

private func spoken(_ blocks: [Block]) -> String {
    Cleaner.spokenText(of: blocks)
}

@Suite struct ExtractionTests {
    @Test func repeatedHeadersFootersAndPageNumbersAreRemoved() async throws {
        var pages: [[TextRun]] = []
        var bodies: [String] = []
        for index in 0..<4 {
            let n = index + 1
            let lines = [
                "This is page \(n), whose body text talks about sociology and",
                "research methods in a long sentence that continues on",
                "the next line and ends here on page number \(n).",
            ]
            bodies.append(lines.joined(separator: " "))
            // Left and right pages carry different running heads, as in a printed book.
            let header =
                index.isMultiple(of: 2)
                ? TextRun(text: "Introduction to Sociology", x: 72, y: 750, size: 9)
                : TextRun(text: "Chapter 2: Research Methods", x: 420, y: 750, size: 9)
            pages.append(
                [header]
                    + TestPDF.lines(lines, top: 690)
                    + [
                        TextRun(text: "SOC 101 Course Reader, Spring 2026, sheet \(n + 11)", x: 72, y: 40, size: 9),
                        TextRun(text: "\(n)", x: 520, y: 40, size: 9),
                    ])
        }
        let result = try await blocks(try TestPDF.make(pages, name: "headers"))
        let text = spoken(result)

        for body in bodies { #expect(text.contains(body)) }
        #expect(!text.contains("Introduction to Sociology"))
        #expect(!text.contains("Research Methods\n"))
        #expect(!text.contains("Chapter 2"))
        #expect(!text.contains("SOC 101"))
        let removals = Set(result.compactMap(\.removal))
        #expect(removals == [.header, .footer, .pageNumber])
        #expect(result.filter { $0.removal == .pageNumber }.count == 4)
    }

    @Test func romanNumeralPageNumbersAreRemoved() async throws {
        let pages = ["i", "ii", "iii"].map { numeral in
            TestPDF.lines(["A preface paragraph that is long enough to count as text."], top: 690)
                + [TextRun(text: numeral, x: 300, y: 40, size: 9)]
        }
        let result = try await blocks(try TestPDF.make(pages, name: "roman"))
        #expect(result.filter { $0.removal == .pageNumber }.map(\.text) == ["i", "ii", "iii"])
    }

    @Test func marginTextOnOnePageIsKeptAndFlagged() async throws {
        let page =
            [TextRun(text: "Draft, do not cite", x: 72, y: 750, size: 9)]
            + TestPDF.lines(["The only page of this reading has a paragraph of real body text."], top: 690)
        let result = try await blocks(try TestPDF.make([page], name: "single-margin"))
        let draft = try #require(result.first { $0.text == "Draft, do not cite" })
        #expect(!draft.isRemoved)
        #expect(draft.flag != nil)
    }

    @Test func footnotesAndTheirMarkersAreRemoved() async throws {
        let lastLine = "were treated as strong evidence."
        let lastWidth = TestPDF.width(of: lastLine)
        let page =
            TestPDF.lines(
                [
                    "Researchers have long argued about the role of schools, and",
                    "the early surveys of rural districts in the region",
                    lastLine,
                ], top: 690)
            + [
                TextRun(text: "1", x: 72 + lastWidth + 0.5, y: 690 - 28 + 4, size: 7),
                TextRun(text: "1 Smith, J. (2019). Methods of Social Research. Oxford University Press.", x: 72, y: 110, size: 8),
                TextRun(text: "2 A second note about the sampling frame.", x: 72, y: 100, size: 8),
            ]
        let result = try await blocks(try TestPDF.make([page], name: "footnotes"))
        let text = spoken(result)

        #expect(text.contains("in the region were treated as strong evidence."))
        #expect(!text.contains("evidence.1"))
        #expect(!text.contains("Oxford"))
        let notes = result.filter { $0.removal == .footnote }
        #expect(notes.count == 2)
        #expect(notes.first?.text.hasPrefix("1 Smith") == true)
    }

    @Test func twoColumnsAreReadLeftThenRight() async throws {
        let left = [
            "Left column opens the argument with",
            "a claim about how cities grew during",
            "the nineteenth century and how the",
            "railways changed where people could",
            "live, work, and trade with each other,",
            "and the argument",
        ]
        let right = [
            "continues in the right column with",
            "evidence from census records that",
            "show steady growth in every town",
            "near a station and a slow decline",
            "in towns the lines passed by, which",
            "is where the section ends.",
        ]
        let page =
            [TextRun(text: "Two Column Reading Title Example", x: 72, y: 720, size: 18, bold: true)]
            + TestPDF.lines(left, x: 72, top: 680) + TestPDF.lines(right, x: 320, top: 680)
        let result = try await blocks(try TestPDF.make([page], name: "two-columns"))
        let kept = result.filter { !$0.isRemoved }

        #expect(kept.first?.kind == .title)
        #expect(kept.count == 2)
        #expect(spoken(result) == "Two Column Reading Title Example\n\n" + (left + right).joined(separator: " "))
    }

    @Test func hyphenatedLineBreaksAreRepaired() async throws {
        let page = TestPDF.lines(
            [
                "The study collected infor-",
                "mation about how well-",
                "known authors wrote. A well-known example is common.",
            ], top: 690)
        let result = try await blocks(try TestPDF.make([page], name: "hyphens"))
        #expect(
            spoken(result)
                == "The study collected information about how well-known authors wrote. A well-known example is common.")
    }

    @Test func paragraphSplitAcrossPagesIsJoined() async throws {
        let first =
            TestPDF.lines(
                [
                    "The survey reached every household in the district, and",
                    "the results of the survey were",
                ], top: 690) + [TextRun(text: "1", x: 300, y: 40, size: 9)]
        let second =
            TestPDF.lines(["consistent with the earlier findings from the census."], top: 690)
            + [TextRun(text: "2", x: 300, y: 40, size: 9)]
        let result = try await blocks(try TestPDF.make([first, second], name: "across-pages"))
        #expect(
            spoken(result)
                == "The survey reached every household in the district, and the results of the survey were consistent with the earlier findings from the census."
        )
    }

    @Test func headingsListsAndQuotesAreKept() async throws {
        var runs = [TextRun(text: "Background", x: 72, y: 700, size: 14, bold: true)]
        runs += TestPDF.lines(["The project began with three questions about local history."], top: 676)
        runs += TestPDF.lines(["• Who settled the valley first?", "• Why did the mill close?"], top: 650)
        runs += TestPDF.lines(
            [
                "We remember the river as it was, not as it is, and",
                "we tell the story the way our parents told it.",
            ], x: 120, top: 610)
        runs += TestPDF.lines(["The answers came from letters and interviews."], top: 570)
        let result = try await blocks(try TestPDF.make([runs], name: "kinds"))

        #expect(result.map(\.kind) == [.heading, .paragraph, .listItem, .listItem, .quote, .paragraph])
        #expect(result.allSatisfy { !$0.isRemoved })
    }

    @Test func tablesAndCaptionsAreRemovedButBodyIsKept() async throws {
        var runs = TestPDF.lines(["Table 1: Survey responses by group."], top: 700)
        for (index, row) in [["Group", "Mean", "Count"], ["Rural", "4.2", "118"], ["Urban", "3.9", "240"]].enumerated() {
            let y = 680 - Double(index) * 14
            runs += [
                TextRun(text: row[0], x: 72, y: y), TextRun(text: row[1], x: 250, y: y),
                TextRun(text: row[2], x: 400, y: y),
            ]
        }
        runs += TestPDF.lines(["Rural respondents rated the service slightly higher overall."], top: 620)
        let result = try await blocks(try TestPDF.make([runs], name: "table"))

        #expect(spoken(result) == "Rural respondents rated the service slightly higher overall.")
        #expect(result.first?.removal == .table)
        #expect(result.contains { $0.removal == .table && $0.text.contains("Urban") })
    }

    @Test func scannedPageIsReadWithOCR() async throws {
        let runs = TestPDF.lines(
            [
                "This page was scanned from a printed book.",
                "Optical character recognition reads it aloud.",
            ], top: 690, size: 14, leading: 20)
        let result = try await blocks(try TestPDF.makeScan(runs, name: "scan"))
        let text = spoken(result).lowercased()

        #expect(result.allSatisfy { $0.fromOCR })
        #expect(text.contains("scanned from a printed book"))
        #expect(text.contains("optical character recognition"))
    }

    @Test func unreadableFileThrowsPlainError() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-pdf.pdf")
        try Data("hello".utf8).write(to: url)
        await #expect(throws: ExtractionError.self) { try await PDFExtractor.extract(from: url) }
    }
}

@Suite struct CitationTests {
    @Test(arguments: [
        ("This is known (Smith, 2020).", "This is known."),
        ("Studies agree (Smith & Jones, 2019; Lee et al., 2021, p. 4).", "Studies agree."),
        ("As shown before [12], and again [3, 4] and [1–3].", "As shown before, and again and."),
        ("Smith (2020) argues the point.", "Smith argues the point."),
        ("Keep this (see below) and this (in 2020).", "Keep this (see below) and this (in 2020)."),
        ("Keep ordinary parentheses (like these) too.", "Keep ordinary parentheses (like these) too."),
    ])
    func citations(input: String, expected: String) {
        #expect(Cleaner.removingCitations(from: input) == expected)
    }

    @Test func citationsStayByDefault() {
        let block = Block(
            page: 0, bounds: .zero, fontSize: 11, text: "Known (Smith, 2020).", kind: .paragraph)
        #expect(Cleaner.spokenText(of: [block]) == "Known (Smith, 2020).")
        #expect(Cleaner.spokenText(of: [block], removingCitations: true) == "Known.")
    }
}
