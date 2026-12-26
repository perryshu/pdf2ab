import Foundation
import PDFKit
import Testing

@testable import ReadingAudiobook

@Suite struct ClickedWordTests {
    private let text = "The cat saw the dog, and the dog saw the cat."

    @Test func findsTheCopyThatWasClicked() {
        #expect(PDFExtractor.range(ofWord: "the", occurrence: 0, in: text) == NSRange(location: 12, length: 3))
        #expect(PDFExtractor.range(ofWord: "the", occurrence: 2, in: text) == NSRange(location: 37, length: 3))
        #expect(PDFExtractor.range(ofWord: "The", occurrence: 0, in: text) == NSRange(location: 0, length: 3))
        #expect(PDFExtractor.range(ofWord: "dog", occurrence: 1, in: text) == NSRange(location: 29, length: 3))
    }

    @Test func doesNotMatchPartOfALongerWord() {
        #expect(PDFExtractor.range(ofWord: "cat", occurrence: 0, in: "A catalogue of one cat.")
            == NSRange(location: 19, length: 3))
    }

    @Test func fallsBackToTheClosestSpelling() {
        // A second read of a scan can differ from the first by a letter.
        let scanned = "The rnodern school and the modem view."
        #expect(PDFExtractor.range(ofWord: "modern", occurrence: 0, in: scanned) == NSRange(location: 4, length: 7))
        #expect(PDFExtractor.range(ofWord: "modern", occurrence: 1, in: scanned) == NSRange(location: 27, length: 5))
    }

    @Test func marksNothingWhenUnsure() {
        #expect(PDFExtractor.range(ofWord: "elephant", occurrence: 0, in: text) == nil)
        // More copies on the PDF than in the text: the text was edited, so which one is unknown.
        #expect(PDFExtractor.range(ofWord: "cat", occurrence: 2, in: text) == nil)
        // Short words must match exactly.
        #expect(PDFExtractor.range(ofWord: "ox", occurrence: 0, in: "An ax.") == nil)
        #expect(PDFExtractor.range(ofWord: "dog", occurrence: 0, in: "") == nil)
    }

    @MainActor @Test func findsTheWordClickedOnATextLayer() async throws {
        let url = try TestPDF.make(
            [TestPDF.lines(["The cat saw the dog, and the dog saw the cat."], top: 690)], name: "clicked-word")
        let blocks = Cleaner.blocks(from: try await PDFExtractor.extract(from: url))
        let block = try #require(blocks.first { $0.currentText.contains("dog") })
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let pageText = try #require(page.string)
        // The second "dog" on the page.
        let range = try #require(PDFExtractor.wholeWordRanges(of: "dog", in: pageText).last)
        let bounds = try #require(page.selection(for: range)?.bounds(for: page))

        let found = try #require(
            await PDFExtractor.word(
                at: CGPoint(x: bounds.midX, y: bounds.midY), in: block.regions, scanned: false, of: url))
        #expect(found.word == "dog")
        #expect(found.occurrence == 1)
        #expect(PDFExtractor.range(ofWord: found.word, occurrence: found.occurrence, in: block.currentText)
            == NSRange(location: 29, length: 3))

        // Well away from any word, nothing is found.
        #expect(await PDFExtractor.word(at: CGPoint(x: 5, y: 5), in: block.regions, scanned: false, of: url)?.word == nil)
    }
}
