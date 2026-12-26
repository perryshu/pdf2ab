import Foundation
import Testing

@testable import ReadingAudiobook

@MainActor private func issues(_ url: URL) async throws -> [Quality.Issue] {
    let pages = try await PDFExtractor.extract(from: url)
    return Quality.issues(pages: pages, wordCounts: Quality.wordCounts(of: Cleaner.blocks(from: pages)))
}

private let clean = [
    "Researchers have long argued about the role of schools in rural districts, and the",
    "early surveys of the region were treated as strong evidence for the claim that",
    "attendance rose whenever a railway station opened nearby, although later work",
    "questioned both the sampling and the interpretation of those records. The debate",
    "continued for many years without any clear answer from either side of the argument.",
]

/// The same text with words split and letters swapped, as from a damaged text layer.
private let damaged = [
    "Researchers have lo ng argu ed about the ro le of scho ols in rur al districts, and the",
    "ear ly surv eys of the reg ion were trea ted as str ong evid ence for the cla im that",
    "atte ndance ro se when ever a rail way stat ion ope ned nearby, alth ough la ter work",
    "ques tioned bo th the samp ling and the inter pretation of tho se rec ords. The deb ate",
    "cont inued for ma ny yea rs with out any cle ar ans wer from eit her si de of the argu ment.",
]

@Suite struct QualityTests {
    @MainActor @Test func cleanPDFHasNoIssues() async throws {
        let pages = (0..<3).map { _ in TestPDF.lines(clean, top: 690) }
        #expect(try await issues(try TestPDF.make(pages, name: "quality-clean")).isEmpty)
    }

    @MainActor @Test func damagedTextIsReportedForTheWholeDocument() async throws {
        let pages = (0..<3).map { _ in TestPDF.lines(damaged, top: 690) }
        let found = try await issues(try TestPDF.make(pages, name: "quality-damaged"))
        #expect(found.count == 1)
        #expect(found.first?.pages == [])
        #expect(found.first?.message.hasPrefix("About 1 word in") == true)
    }

    @MainActor @Test func oneBadPageIsNamed() async throws {
        let pages = [clean, clean, damaged, clean, clean, clean, clean, clean].map { TestPDF.lines($0, top: 690) }
        let found = try await issues(try TestPDF.make(pages, name: "quality-one-page"))
        #expect(found.map(\.pages) == [[2]])
        #expect(found.first?.message.hasPrefix("Page 3 has many words") == true)
    }

    @Test func unreadTextIsReportedWithItsArea() {
        let area = CGRect(x: 72, y: 300, width: 400, height: 40)
        var pages = (0..<3).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: true) }
        pages[1].unreadRegions = [area]
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.kind) == [.unreadText, .scanned(wholeDocument: true)])
        #expect(found.first?.regions == [Block.Region(page: 1, bounds: area)])
        #expect(found.first?.message.hasPrefix("Page 2 has printed text that could not be read") == true)
    }

    @Test func scansGetANote() {
        var pages = (0..<3).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: false) }
        pages[2].usedOCR = true
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.kind) == [.scanned(wholeDocument: false)])
        #expect(found.first?.message.hasPrefix("Page 3 is a scan, so the words") == true)

        let allScanned = pages.map { page in
            var page = page
            page.usedOCR = true
            return page
        }
        #expect(
            Quality.issues(pages: allScanned, wordCounts: [:]).first?.message.hasPrefix("This PDF is a scan") == true)
    }

    @Test func rulesUseThresholdsAndMinimums() {
        let pages = (0..<4).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: false) }
        func count(_ words: Int, _ unknown: Int) -> Quality.PageCount { .init(words: words, unknown: unknown) }

        // A short page full of unusual words, such as an index or a Latin phrase, is not reported.
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(30, 10)]).isEmpty)
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(100, 10)]).map(\.pages) == [[1]])
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(100, 7)]).isEmpty)
        // A damaged document is reported once, not page by page.
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 30), 1: count(100, 10)]).map(\.pages) == [[]])
    }

    @Test func mostlyEmptyScanIsReported() {
        let pages = (0..<5).map { ExtractedPage(index: $0, bounds: .zero, lines: $0 < 2 ? [line] : [], usedOCR: true) }
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.pages) == [[2, 3, 4]])
        #expect(found.first?.message.hasPrefix("Only 2 of 5 pages") == true)
    }

    @Test func pageListsReadNaturally() {
        #expect(Quality.pageList([2]) == "Page 3")
        #expect(Quality.pageList([2, 6]) == "Pages 3 and 7")
        #expect(Quality.pageList([2, 6, 11]) == "Pages 3, 7 and 12")
    }
}

private let line = ExtractedLine(text: "text", bounds: .zero, fontSize: 11, isBold: false, row: 0)
