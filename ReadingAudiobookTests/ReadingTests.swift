import Foundation
import Testing

@testable import ReadingAudiobook

private func makeReading() -> Reading {
    Reading(
        title: "Test", pageCount: 2, scannedPages: [],
        blocks: [
            Block(page: 0, bounds: .zero, fontSize: 11, text: "Running head", kind: .paragraph, removal: .header),
            Block(page: 0, bounds: .zero, fontSize: 11, text: "First paragraph.", kind: .paragraph),
            Block(page: 1, bounds: .zero, fontSize: 11, text: "12", kind: .paragraph, flag: "Mostly numbers"),
        ],
        issues: [Quality.Issue(kind: .damagedPages, pages: [0, 1])])
}

@Suite struct ReadingTests {
    @Test func removingAndRestoringFollowsTheCleanerUntilChanged() {
        var reading = makeReading()
        let header = reading.blocks[0].id, body = reading.blocks[1].id

        reading.setRemoved(false, block: header)
        reading.setRemoved(true, block: body)
        #expect(reading.blocks[0].removedByUser == false)
        #expect(reading.blocks[1].removalReason == "Removed by you")
        #expect(reading.spokenText == "Running head\n\n12")

        // Choosing what the cleaner chose clears the override.
        reading.setRemoved(true, block: header)
        reading.setRemoved(false, block: body)
        #expect(reading.blocks.allSatisfy { $0.removedByUser == nil })
    }

    @Test func editsKeepTheOriginalAndCanBeUndone() {
        var reading = makeReading()
        let body = reading.blocks[1].id

        reading.setText("First paragraph, corrected.", block: body)
        #expect(reading.blocks[1].text == "First paragraph.")
        #expect(reading.spokenText.contains("corrected"))

        reading.setText("First paragraph.", block: body)
        #expect(reading.blocks[1].editedText == nil)

        reading.setText("Changed.", block: body)
        reading.revertText(block: body)
        #expect(reading.blocks[1].currentText == "First paragraph.")
    }

    @Test func addedTextCanBeDeletedButExtractedTextCannot() throws {
        var reading = makeReading()
        let body = reading.blocks[1].id

        let maybeAdded = reading.addBlock(after: body)
        let added = try #require(maybeAdded)
        #expect(reading.blocks[2].id == added)
        #expect(reading.spokenText == "First paragraph.\n\n12")
        reading.setText("A missed line.", block: added)
        #expect(reading.spokenText == "First paragraph.\n\nA missed line.\n\n12")

        reading.deleteAddedBlock(body)
        reading.deleteAddedBlock(added)
        #expect(reading.blocks.count == 3)
    }

    @Test func checksCanBeIgnoredAndBroughtBack() throws {
        var reading = makeReading()
        #expect(reading.checkItems.count == 2)
        let flag = try #require(reading.checkItems.last)
        #expect(flag.message.hasPrefix("Page 2: Mostly numbers"))

        reading.setIgnored(true, check: flag.id)
        reading.setIgnored(true, check: reading.checkItems[0].id)
        #expect(reading.checkItems.allSatisfy { $0.isIgnored })
        #expect(reading.underlinedPages.isEmpty)

        reading.setIgnored(false, check: flag.id)
        let stillOpen = reading.checkItems.filter { !$0.isIgnored }.map { $0.blockID }
        #expect(stillOpen == [reading.blocks[2].id])

        // Removing a flagged block settles its check.
        reading.setRemoved(true, block: reading.blocks[2].id)
        #expect(reading.checkItems.count == 1)
    }

    @Test func fixingADamagedPageShrinksThenFixesItsIssue() {
        var reading = makeReading()
        #expect(reading.underlinedPages == [0, 1])

        reading.recheck(page: 0, count: .init(words: 100, unknown: 20))
        #expect(reading.issues[0].pages == [0, 1])
        reading.recheck(page: 0, count: .init(words: 100, unknown: 2))
        #expect(reading.issues[0].pages == [1])
        #expect(reading.issues[0].message.hasPrefix("Page 2 has"))
        reading.recheck(page: 1, count: .init(words: 100, unknown: 0))
        #expect(reading.issues[0].status == .fixed)
        #expect(reading.checkItems.count == 1)
    }

    @Test func savedFormatRoundTripsAndRejectsNewerVersions() throws {
        var reading = makeReading()
        reading.setText("Corrected.", block: reading.blocks[1].id)
        let data = try JSONEncoder().encode(reading)
        let decoded = try Reading.decode(from: data)
        #expect(decoded.blocks == reading.blocks)
        #expect(decoded.issues == reading.issues)

        reading.formatVersion = Reading.currentFormatVersion + 1
        #expect(throws: LibraryError.self) { try Reading.decode(from: try JSONEncoder().encode(reading)) }
    }

    @Test(arguments: [
        ("Clowney%2C+The+Glory+of+the+Coming+Lord", "Clowney, The Glory of the Coming Lord"),
        ("Week 3 reading", "Week 3 reading"),
        ("C++ basics", "C++ basics"),
    ])
    func titlesFromWebEncodedFileNames(name: String, title: String) {
        #expect(Reading.title(fromFileName: name) == title)
    }

    @MainActor @Test func importedReadingIsSavedAndReloaded() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try TestPDF.make(
            [TestPDF.lines(["A short reading about the history of rural schools."], top: 690)], name: "library-import")

        let library = Library(folder: folder)
        var progressCalls = 0
        let id = try await library.importPDF(at: pdf) { _, _ in progressCalls += 1 }
        library.update(id) { $0.setText("An edited reading.", block: $0.blocks[0].id) }

        let reopened = Library(folder: folder)
        #expect(reopened.readings.map { $0.id } == [id])
        #expect(reopened.reading(id)?.spokenText == "An edited reading.")
        #expect(reopened.reading(id)?.title == "library-import")
        #expect(FileManager.default.fileExists(atPath: reopened.pdfURL(for: id).path))
    }

    @MainActor @Test func renamingIsSavedAndBlankNamesAreIgnored() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try TestPDF.make(
            [TestPDF.lines(["A short reading about the history of rural schools."], top: 690)], name: "library-rename")

        let library = Library(folder: folder)
        let id = try await library.importPDF(at: pdf) { _, _ in }
        library.rename(id, to: "  Rural Schools  ")
        library.rename(id, to: "   ")
        #expect(Library(folder: folder).reading(id)?.title == "Rural Schools")

        // Show in Finder points at the original PDF while it exists, then at the app's copy.
        #expect(library.pdfToShow(for: id).standardizedFileURL == pdf.standardizedFileURL)
        let moved = pdf.deletingLastPathComponent().appending(path: "library-rename-moved.pdf")
        try? FileManager.default.removeItem(at: moved)
        try FileManager.default.moveItem(at: pdf, to: moved)
        #expect(library.pdfToShow(for: id) == library.pdfURL(for: id))
    }

    @MainActor @Test func duplicatesAreFoundByFileOrTitleAndNumbered() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try TestPDF.make(
            [TestPDF.lines(["A short reading about the history of rural schools."], top: 690)], name: "library-dupe")

        let library = Library(folder: folder)
        let id = try await library.importPDF(at: pdf) { _, _ in }
        library.rename(id, to: "Rural Schools")
        // Found by where it came from even after a rename, and by title from anywhere else.
        #expect(library.existingReading(for: pdf, title: "library-dupe")?.id == id)
        let elsewhere = URL(filePath: "/elsewhere/rural.pdf")
        #expect(library.existingReading(for: elsewhere, title: "rural schools")?.id == id)
        #expect(library.existingReading(for: elsewhere, title: "Something Else") == nil)

        #expect(library.unusedTitle(like: "Rural Schools") == "Rural Schools 2")
        let second = try await library.importPDF(at: pdf, title: library.unusedTitle(like: "Rural Schools")) { _, _ in }
        #expect(library.reading(second)?.title == "Rural Schools 2")
        #expect(library.unusedTitle(like: "Rural Schools") == "Rural Schools 3")
    }

    @MainActor @Test func dictionaryWordsAreSavedAndNoLongerUnknown() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "the praecepta and consilia were kept"
        let library = Library(folder: folder)
        #expect(Quality.unknownWordRanges(in: text, known: library.dictionary).count == 2)

        // Pasted lists and files: any separators, capitals and quotes, single letters dropped.
        #expect(Library.dictionaryWords(in: "Praecepta, consilia;\n'evangelica' a") == ["praecepta", "consilia", "evangelica"])
        #expect(library.addToDictionary(["Praecepta, consilia"]) == 2)
        #expect(library.addToDictionary(["consilia"]) == 0)
        #expect(Quality.unknownWordRanges(in: text, known: library.dictionary).isEmpty)

        let reopened = Library(folder: folder)
        #expect(reopened.dictionary == ["praecepta", "consilia"])
        #expect(reopened.readings.isEmpty)
        reopened.removeFromDictionary(["consilia"])
        #expect(Library(folder: folder).dictionary == ["praecepta"])
    }

    @MainActor @Test func failedImportLeavesNothingBehind() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let notPDF = FileManager.default.temporaryDirectory.appending(path: "not-a-pdf-\(UUID().uuidString).pdf")
        try Data("hello".utf8).write(to: notPDF)

        let library = Library(folder: folder)
        await #expect(throws: ExtractionError.self) { try await library.importPDF(at: notPDF) { _, _ in } }
        #expect(library.readings.isEmpty)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty ?? true)
    }
}

@Suite struct ReviewPositionTests {
    @Test func positionIsKeptPerReadingUntilForgotten() throws {
        let suite = "ReviewPositionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = UUID(), second = UUID()

        #expect(ReviewPosition.load(for: first, from: defaults) == nil)
        let zoomed = ReviewPosition(blockID: UUID(), pdfPage: 3, pdfScale: 1.5)
        let fitted = ReviewPosition(blockID: nil, pdfPage: 0)
        zoomed.save(for: first, to: defaults)
        fitted.save(for: second, to: defaults)
        #expect(ReviewPosition.load(for: first, from: defaults) == zoomed)
        #expect(ReviewPosition.load(for: second, from: defaults) == fitted)

        ReviewPosition.forget(first, in: defaults)
        #expect(ReviewPosition.load(for: first, from: defaults) == nil)
        #expect(ReviewPosition.load(for: second, from: defaults) == fitted)
    }

    @Test func theNextThingToCheckTakesThePlaceOfTheOneDealtWith() {
        func item(_ word: String) -> Reading.CheckItem {
            Reading.CheckItem(id: .word(word), message: word, blockID: nil, page: 0, isIgnored: false, word: word)
        }
        let before: [Reading.CheckItem.Source] = [.word("a"), .word("b"), .word("c"), .word("d")]
        func next(after word: String, now: [String]) -> Reading.CheckItem.Source? {
            Reading.CheckItem.next(after: .word(word), in: before, now: now.map(item))?.id
        }

        #expect(next(after: "b", now: ["a", "c", "d"]) == .word("c"))
        // The last one goes back to the one before it.
        #expect(next(after: "d", now: ["a", "b", "c"]) == .word("c"))
        // Several gone at once: the one now at the same place.
        #expect(next(after: "b", now: ["a", "d"]) == .word("d"))
        #expect(next(after: "c", now: ["a"]) == .word("a"))
        #expect(next(after: "a", now: []) == nil)
        #expect(next(after: "e", now: ["a"]) == nil)
    }
}
