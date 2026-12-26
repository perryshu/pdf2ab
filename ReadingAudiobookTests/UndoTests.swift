import Foundation
import Testing

@testable import ReadingAudiobook

/// A library holding one saved reading with a scanned page, made without a PDF.
@MainActor private func makeLibrary() throws -> (library: Library, id: UUID, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appending(path: "UndoTest-\(UUID().uuidString)")
    let reading = Reading(
        title: "Undo", pageCount: 2, scannedPages: [1],
        blocks: [
            Block(page: 0, bounds: .zero, fontSize: 11, text: "The eartb is round.", kind: .paragraph),
            Block(page: 1, bounds: .zero, fontSize: 11, text: "On eartb as it is.", kind: .paragraph),
            Block(page: 1, bounds: .zero, fontSize: 11, text: "The eartb’s orbit.", kind: .paragraph),
        ],
        issues: [Quality.Issue(kind: .damagedPages, pages: [1])])
    let item = folder.appending(path: reading.id.uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
    try JSONEncoder().encode(reading).write(to: item.appending(path: "reading.json"))
    return (Library(folder: folder), reading.id, folder)
}

@MainActor private func saved(_ id: UUID, in folder: URL) throws -> Reading {
    try Reading.decode(from: Data(contentsOf: folder.appending(path: "\(id.uuidString)/reading.json")))
}

@MainActor @Suite struct UndoTests {
    @Test func changingAWordEverywhereIsUndoneAndRedone() throws {
        let (library, id, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try #require(library.reading(id))

        library.undoable(id, "Change Word", with: nil) {
            let pages = library.update(id) { $0.replaceScannedWord("eartb", with: "earth") } ?? []
            for page in pages { library.recheck(id, page: page) }
        }
        let changed = try #require(library.reading(id))
        #expect(changed.blocks.map(\.currentText) == ["The eartb is round.", "On earth as it is.", "The earth’s orbit."])

        #expect(library.undo(id))
        #expect(library.reading(id) == original)
        #expect(try saved(id, in: folder) == original)

        #expect(library.redo(id))
        #expect(library.reading(id) == changed)
        #expect(try saved(id, in: folder) == changed)
        #expect(!library.redo(id))
    }

    @Test func aNewChangeClearsRedoAndNoChangeIsNoStep() throws {
        let (library, id, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let block = try #require(library.reading(id)?.blocks[0].id)

        #expect(!library.undo(id))
        library.undoable(id, "Remove", with: nil) { library.update(id) { $0.setRemoved(true, block: block) } }
        #expect(library.undo(id))
        library.undoable(id, "Change Type", with: nil) { library.update(id) { $0.setKind(.heading, block: block) } }
        #expect(!library.redo(id))
        #expect(library.reading(id)?.blocks[0].isRemoved == false)

        // Choosing what is already chosen leaves nothing to undo but the step before.
        library.undoable(id, "Change Type", with: nil) { library.update(id) { $0.setKind(.heading, block: block) } }
        #expect(library.undo(id))
        #expect(library.reading(id)?.blocks[0].kind == .paragraph)
        #expect(!library.undo(id))
    }

    @Test func undoKeepsTheTitleAndAudiobookAndTakesBackDictionaryWords() throws {
        let (library, id, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }

        library.undoable(id, "Spelled Right", with: nil) {
            library.addToDictionary(["eartb"])
            library.recheck(id, page: 1)
        }
        #expect(library.dictionary == ["eartb"])
        library.rename(id, to: "Renamed")
        library.recordAudiobook(id, at: library.newAudiobookURL(for: id, named: "Renamed"), signature: "abc")

        #expect(library.undo(id))
        #expect(library.dictionary.isEmpty)
        #expect(library.reading(id)?.title == "Renamed")
        #expect(library.reading(id)?.audiobookSignature == "abc")
        #expect(library.redo(id))
        #expect(library.dictionary == ["eartb"])
        #expect(Library(folder: folder).dictionary == ["eartb"])
    }

    @Test func theUndoManagerUndoesAndRedoesSteps() throws {
        let (library, id, folder) = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let block = try #require(library.reading(id)?.blocks[1].id)
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        library.undoable(id, "Edit Text", with: undoManager) { library.update(id) { $0.setText("New.", block: block) } }
        undoManager.endUndoGrouping()
        #expect(undoManager.undoActionName == "Edit Text")

        undoManager.undo()
        #expect(library.reading(id)?.blocks[1].currentText == "On eartb as it is.")
        #expect(undoManager.redoActionName == "Edit Text")
        undoManager.redo()
        #expect(library.reading(id)?.blocks[1].currentText == "New.")
        #expect(undoManager.canUndo)

        library.forgetUndo(id, in: undoManager)
        #expect(!undoManager.canUndo)
        #expect(!library.undo(id))
    }
}
