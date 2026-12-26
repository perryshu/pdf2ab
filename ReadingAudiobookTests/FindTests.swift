import Foundation
import Testing

@testable import ReadingAudiobook

@Suite struct FindTests {
    private func block(_ text: String, page: Int, edited: String? = nil) -> Block {
        var block = Block(page: page, bounds: .zero, fontSize: 11, text: text, kind: .paragraph)
        block.editedText = edited
        return block
    }

    @Test func findsEveryCopyIgnoringCaseAndAccents() {
        let first = block("The Café is near the cafe.", page: 0)
        let matches = Find.matches(of: "CAFE", in: [first])
        #expect(matches == [
            Find.Match(blockID: first.id, range: NSRange(location: 4, length: 4)),
            Find.Match(blockID: first.id, range: NSRange(location: 21, length: 4)),
        ])
    }

    @Test func listsMatchesInReadingOrder() {
        let later = block("A word on page two.", page: 1)
        let early = block("A word on page one.", page: 0)
        let alsoEarly = block("Another word.", page: 0)
        let matches = Find.matches(of: "word", in: [later, early, alsoEarly])
        #expect(matches.map(\.blockID) == [early.id, alsoEarly.id, later.id])
    }

    @Test func searchesEditedTextAndPartsOfWords() {
        let edited = block("The eartb is round.", page: 0, edited: "The earth is round.")
        #expect(Find.matches(of: "eartb", in: [edited]).isEmpty)
        #expect(Find.matches(of: "art", in: [edited]) == [Find.Match(blockID: edited.id, range: NSRange(location: 5, length: 3))])
    }

    @Test func findsPhrasesAndIgnoresSurroundingSpaces() {
        let text = block("Read the earth and the Earth again.", page: 0)
        #expect(Find.matches(of: "  the earth ", in: [text]).map(\.range) == [
            NSRange(location: 5, length: 9), NSRange(location: 19, length: 9),
        ])
    }

    @Test func emptySearchFindsNothing() {
        #expect(Find.matches(of: "   ", in: [block("Some text.", page: 0)]).isEmpty)
    }

    @Test func rangesCountEmojiAndAccentsAsTheTextViewDoes() {
        // UTF-16 offsets, so the shading lands on the right letters after wide characters.
        let text = block("🙂 naïve Naive", page: 0)
        #expect(Find.matches(of: "naive", in: [text]).map(\.range) == [
            NSRange(location: 3, length: 5), NSRange(location: 9, length: 5),
        ])
    }
}
