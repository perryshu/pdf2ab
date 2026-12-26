import Foundation
import Testing

@testable import ReadingAudiobook

@Suite struct PronunciationTests {
    @Test func wordsAreMatchedWholeIgnoringCaseAndEndings() {
        let lexicon = ["siobhan": "ʃɪvˈɔn", "o'brien": "oʊbɹˈaɪən"]
        #expect(Pronunciation.used(in: "Siobhan read it.", from: lexicon) == "siobhan=ʃɪvˈɔn")
        #expect(Pronunciation.used(in: "SIOBHAN’S book", from: lexicon) == "siobhan=ʃɪvˈɔn")
        #expect(Pronunciation.used(in: "Mr O’Brien and Siobhan", from: lexicon) == "o'brien=oʊbɹˈaɪən\nsiobhan=ʃɪvˈɔn")
        // Part of a longer word is a different word.
        #expect(Pronunciation.used(in: "Siobhanna came", from: lexicon) == "")
        #expect(Pronunciation.used(in: "Nobody here.", from: [:]) == "")
    }

    @Test func onlyOneWordCanBeChanged() {
        #expect(Pronunciation.isWord("Siobhan"))
        #expect(Pronunciation.isWord("O’Brien"))
        #expect(!Pronunciation.isWord("New York"))
        #expect(!Pronunciation.isWord("R2D2"))
        #expect(!Pronunciation.isWord("'tis"))
        #expect(!Pronunciation.isWord(""))
        #expect(Pronunciation.key("O’Brien") == "o'brien")
        #expect(PronunciationView.withoutPossessive("Siobhan’s") == "Siobhan")
        #expect(PronunciationView.withoutPossessive("is") == "is")
    }

    @Test func changingANameRemakesOnlySpeechThatSaysIt() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Pron-\(UUID().uuidString)")
        let before = ChunkCache(folder: folder, voice: "a", lexicon: ["siobhan": "one"])
        let after = ChunkCache(folder: folder, voice: "a", lexicon: ["siobhan": "two"])
        #expect(before.url(for: "Siobhan spoke.") != after.url(for: "Siobhan spoke."))
        #expect(before.url(for: "Nobody spoke.") == after.url(for: "Nobody spoke."))
        // Saved speech from before there were any names keeps its name.
        #expect(ChunkCache(folder: folder, voice: "a").url(for: "Nobody spoke.") == after.url(for: "Nobody spoke."))
    }

    @MainActor @Test func pronunciationsAreSavedAndOneWordHasOne() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Pron-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        library.setPronunciation(Pronunciation(word: "Siobhan", soundsLike: "shiv on", phonemes: "one"))
        library.setPronunciation(Pronunciation(word: "siobhan", soundsLike: "shiv awn", phonemes: "two"))
        library.setPronunciation(Pronunciation(word: "Aoife", soundsLike: "ee fa", phonemes: "three"))
        #expect(library.pronunciations.map(\.word) == ["Aoife", "siobhan"])
        #expect(library.lexicon == ["siobhan": "two", "aoife": "three"])

        let reopened = Library(folder: folder)
        #expect(reopened.pronunciations == library.pronunciations)
        #expect(reopened.pronunciation(for: "SIOBHAN")?.soundsLike == "shiv awn")
        let aoife = try #require(reopened.pronunciation(for: "Aoife"))
        reopened.removePronunciation(aoife.id)
        #expect(Library(folder: folder).lexicon == ["siobhan": "two"])
    }
}
