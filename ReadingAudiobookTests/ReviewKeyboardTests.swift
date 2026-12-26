import Foundation
import Testing

@testable import ReadingAudiobook

@Suite struct ReviewKeyboardTests {
    /// Blocks stored out of page order, as text added on an earlier page can be.
    private let reading = Reading(
        title: "Keys", pageCount: 2, scannedPages: [],
        blocks: [
            Block(page: 0, bounds: .zero, fontSize: 11, text: "First.", kind: .paragraph),
            Block(page: 1, bounds: .zero, fontSize: 11, text: "Third.", kind: .paragraph),
            Block(page: 0, bounds: .zero, fontSize: 11, text: "Second.", kind: .paragraph),
            Block(page: 1, bounds: .zero, fontSize: 11, text: "Fourth.", kind: .paragraph),
        ],
        issues: [])

    private func text(_ id: UUID?) -> String? {
        id.flatMap { id in reading.blocks.first { $0.id == id }?.text }
    }

    private func id(_ text: String) -> UUID? {
        reading.blocks.first { $0.text == text }?.id
    }

    @Test func movesInPageOrder() {
        #expect(text(reading.blockID(movingFrom: id("First."), by: 1)) == "Second.")
        #expect(text(reading.blockID(movingFrom: id("Second."), by: 1)) == "Third.")
        #expect(text(reading.blockID(movingFrom: id("Fourth."), by: -1)) == "Third.")
        #expect(text(reading.blockID(movingFrom: id("Third."), by: -1)) == "Second.")
    }

    @Test func stopsAtEitherEnd() {
        #expect(reading.blockID(movingFrom: id("Fourth."), by: 1) == nil)
        #expect(reading.blockID(movingFrom: id("First."), by: -1) == nil)
    }

    @Test func startsFromAnEndWithNothingSelected() {
        #expect(text(reading.blockID(movingFrom: nil, by: 1)) == "First.")
        #expect(text(reading.blockID(movingFrom: nil, by: -1)) == "Fourth.")
        #expect(text(reading.blockID(movingFrom: UUID(), by: 1)) == "First.")
    }

    @Test func emptyReadingHasNothingToSelect() {
        let empty = Reading(title: "Empty", pageCount: 1, scannedPages: [], blocks: [], issues: [])
        #expect(empty.blockID(movingFrom: nil, by: 1) == nil)
    }
}
