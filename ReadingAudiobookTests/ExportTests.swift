import AVFoundation
import Foundation
import Testing

@testable import ReadingAudiobook

private func block(_ text: String, page: Int = 0, kind: Block.Kind = .paragraph, removal: Block.Removal? = nil) -> Block {
    Block(page: page, bounds: .zero, fontSize: 11, text: text, kind: kind, removal: removal)
}

private func reading(_ blocks: [Block], pages: Int = 2) -> Reading {
    Reading(title: "A Reading", pageCount: pages, scannedPages: [], blocks: blocks, issues: [])
}

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "ExportTest-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@Suite struct ExportTests {
    @Test func savedVoicesFallBackToTheDefaultWhenNoLongerOffered() {
        #expect(Speech.voices.contains { $0.id == Speech.defaultVoice })
        // American voices only, since the pronunciation is American.
        #expect(Speech.voices.allSatisfy { $0.id.hasPrefix("af_") || $0.id.hasPrefix("am_") })
        #expect(Speech.voice("am_michael") == "am_michael")
        #expect(Speech.voice("bf_emma") == Speech.defaultVoice)
        #expect(Speech.voice("") == Speech.defaultVoice)
    }

    @Test func headingsStartChaptersWithPausesAroundThem() {
        let plan = AudiobookPlan(
            reading: reading([
                block("Opening words."),
                block("Running head", removal: .header),
                block("Part One", kind: .heading),
                block("First point."),
                block("Second point."),
            ]))
        #expect(plan.chapters.map(\.title) == ["A Reading", "Part One"])
        #expect(plan.chapters[0].parts == [.speech("Opening words."), .pause(AudiobookPlan.beforeHeadingPause)])
        #expect(
            plan.chapters[1].parts == [
                .speech("Part One"), .pause(AudiobookPlan.afterHeadingPause),
                .speech("First point."), .pause(AudiobookPlan.paragraphPause),
                .speech("Second point."), .pause(AudiobookPlan.paragraphPause),
            ])
    }

    @Test func withoutHeadingsChaptersFollowPages() {
        let blocks = [block("The Title", kind: .title)] + (0..<12).map { block("Page \($0 + 1) text.", page: $0) }
        let plan = AudiobookPlan(reading: reading(blocks, pages: 12))
        #expect(plan.chapters.map(\.title) == ["Pages 1–5", "Pages 6–10", "Pages 11–12"])

        let short = AudiobookPlan(reading: reading([block("Only page.")], pages: 3))
        #expect(short.chapters.map(\.title) == ["A Reading"])
    }

    @Test func chaptersCanBeMarkedRemovedRenamedAndLeftOut() {
        var item = reading([
            block("Opening words."),
            block("Part One", kind: .heading),
            block("A paragraph that should start a chapter."),
            block("Part Two", kind: .heading),
            block("Last words."),
        ])
        let ids = item.blocks.map(\.id)
        item.setChapterStart(true, block: ids[2])
        item.setChapterStart(false, block: ids[3])
        item.renameChapter("The Middle", block: ids[2])
        #expect(AudiobookPlan(reading: item).chapters.map(\.title) == ["A Reading", "Part One", "The Middle"])
        // Renaming changes the chapter name, not what is read.
        #expect(AudiobookPlan(reading: item).texts.contains("A paragraph that should start a chapter."))

        item.setChapter(ids[1], included: false)
        let chosen = AudiobookPlan(reading: item)
        #expect(chosen.chapters.map(\.title) == ["A Reading", "The Middle"])
        #expect(!chosen.texts.contains("Part One"))
        #expect(AudiobookPlan(reading: item, allChapters: true).chapters.count == 3)

        item.renameChapter("  ", block: ids[2])
        #expect(item.chapterMarks.map { $0.title } == ["A Reading", "Part One", "A paragraph that should start a chapter."])
    }

    @Test func pageChaptersCanBeRenamedAndJoined() {
        var item = reading((0..<12).map { block("Page \($0 + 1) text.", page: $0) }, pages: 12)
        let sixth = item.blocks[5].id
        item.renameChapter("Middle Pages", block: sixth)
        #expect(item.chapterMarks.map { $0.title } == ["Pages 1–5", "Middle Pages", "Pages 11–12"])
        #expect(item.chapterMarks.allSatisfy { $0.fromPages })

        item.setChapterStart(false, block: sixth)
        #expect(item.chapterMarks.map { $0.title } == ["Pages 1–5", "Pages 11–12"])
        #expect(AudiobookPlan(reading: item).chapters.first?.parts.count == 20)
    }

    @Test func typeChangesMoveChapters() {
        var item = reading([block("Intro."), block("Not really a heading", kind: .heading), block("More.")])
        #expect(item.chapterMarks.count == 2)
        item.setKind(.paragraph, block: item.blocks[1].id)
        #expect(item.chapterMarks.count == 1)
    }

    @Test func editsRestoresAndCitationsAreFollowed() {
        var item = reading([block("Kept (Smith, 2020)."), block("Footnote", removal: .footnote)])
        item.blocks[1].removedByUser = false
        item.setText("Edited (Smith, 2020).", block: item.blocks[0].id)
        item.removesCitations = true
        #expect(AudiobookPlan(reading: item).texts == ["Edited.", "Footnote"])
    }

    @Test func signatureChangesWithWhatIsHeard() {
        let plan = AudiobookPlan(reading: reading([block("Words.")]))
        let other = AudiobookPlan(reading: reading([block("Other words.")]))
        let base = plan.signature(voice: "a")
        #expect(base == plan.signature(voice: "a"))
        #expect(base != other.signature(voice: "a"))
        #expect(base != plan.signature(voice: "b"))
        #expect(base != plan.signature(voice: "a", pronunciations: "Ridderbos=RID-er-boss"))
    }

    @Test func savedSpeechIsKeptPerTextAndVoice() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ChunkCache(folder: folder, voice: "a")
        let samples: [Float] = [0, 0.5, -0.5, 1, -1]

        try cache.save(samples, for: "Hello.")
        #expect(cache.contains("Hello."))
        #expect(try cache.sampleCount(for: "Hello.") == samples.count)
        let loaded = try cache.samples(for: "Hello.")
        #expect(zip(loaded, samples).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(!ChunkCache(folder: folder, voice: "b").contains("Hello."))

        try cache.save(samples, for: "Old.")
        cache.removeAll(except: ["Hello."])
        #expect(cache.contains("Hello.") && !cache.contains("Old."))
    }

    /// Saved speech and pauses become an audiobook a player sees the chapters of.
    @Test func savedSpeechIsWrittenWithChapters() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ChunkCache(folder: folder, voice: "a")
        let plan = AudiobookPlan(
            reading: reading([
                block("Introduction", kind: .heading), block("One."),
                block("Ending", kind: .heading), block("Two."),
            ]))
        let tone = (0..<Speech.sampleRate).map { Float(sin(Double($0) * 0.05) * 0.3) }
        for text in plan.texts { try cache.save(tone, for: text) }

        let url = folder.appending(path: "Out.m4b")
        try await AudiobookMaker.write(plan, cache: cache, to: url)
        // Writing again replaces the file in place.
        try await AudiobookMaker.write(plan, cache: cache, to: url)

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let locale = try #require(try await asset.load(.availableChapterLocales).first)
        let groups = try await asset.loadChapterMetadataGroups(withTitleLocale: locale, containingItemsWithCommonKeys: [])
        #expect(groups.count == 2)
        #expect(abs(duration - (4 + 0.8 + 1.5 + 0.8 + 0.6)) < 0.2)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "partial-audiobook.m4b").path))
    }

    /// An author line under the title, or "Chapter 1" under "Part One", joins that chapter
    /// instead of making a chapter with nothing in it.
    @Test func headingStraightAfterAChapterStartJoinsIt() {
        var book = reading([
            block("The Kingdom", kind: .title),
            block("Bruce Waltke", kind: .heading),
            block("Some opening words."),
            block("First Motif", page: 1, kind: .heading),
            block("More words.", page: 1),
        ])
        #expect(book.chapterMarks.map { $0.title } == ["The Kingdom", "First Motif"])
        book.setChapterStart(true, block: book.blocks[1].id)
        #expect(book.chapterMarks.map { $0.title } == ["The Kingdom", "Bruce Waltke", "First Motif"])
    }

    @MainActor @Test func savedSpeechIsDeletedExceptWhileItsAudiobookIsBeingMade() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = Library(folder: folder)
        let busy = UUID(), idle = UUID()
        for id in [busy, idle] {
            try ChunkCache(folder: library.audioFolder(for: id), voice: "a").save([0.5], for: "Hello.")
        }
        library.creatingAudiobook = busy
        library.deleteSavedSpeech(for: busy)
        library.deleteSavedSpeech(for: idle)
        #expect(FileManager.default.fileExists(atPath: library.audioFolder(for: busy).path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: library.audioFolder(for: idle).path(percentEncoded: false)))
        #expect(library.savedSpeechChanges == 1)
    }

    @MainActor @Test func anAudiobookOfSomeChaptersNeverReplacesTheWholeOne() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Books-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = reading([block("One.")])
        let item = folder.appending(path: saved.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: item.appending(path: "reading.json"))
        let library = Library(folder: folder)
        let id = saved.id
        func make(_ name: String, whole: Bool) throws -> URL {
            let url = library.newAudiobookURL(for: id, named: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
            library.recordAudiobook(id, at: url, signature: name, whole: whole)
            return url
        }
        let wholeBook = try make("Book", whole: true)
        let first = try make("Book - Chapter 1", whole: false)
        #expect(library.audiobookURL(for: id) == wholeBook)
        #expect(library.audiobookURL(for: id, whole: false) == first)

        let second = try make("Book - Chapter 2", whole: false)
        #expect(!FileManager.default.fileExists(atPath: first.path(percentEncoded: false)))
        #expect(library.audiobookURL(for: id, whole: false) == second)
        #expect(library.audiobookURL(for: id) == wholeBook)
        #expect(library.reading(id)?.audiobookSignature == "Book")
    }

    @Test func makingSomeChaptersKeepsTheSpeechOfTheOthers() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var book = reading([
            block("Introduction", kind: .heading), block("One."),
            block("Ending", kind: .heading), block("Two."),
        ])
        let cache = ChunkCache(folder: folder, voice: "a")
        let everything = AudiobookPlan(reading: book).texts
        for text in everything { try cache.save([0.1], for: text) }
        try cache.save([0.1], for: "Text no longer in the reading.")

        book.excludedChapters = [book.chapterMarks[1].blockID]
        let some = AudiobookPlan(reading: book)
        #expect(some.texts.count < everything.count)
        // Everything is saved, so nothing is spoken and the voice is never loaded.
        let unspoken = try await AudiobookMaker.speak(some, keeping: everything, speech: Speech(), cache: cache) { _ in }
        #expect(unspoken.isEmpty)
        #expect(everything.allSatisfy(cache.contains))
        #expect(!cache.contains("Text no longer in the reading."))
    }

    @Test(arguments: SoundQuality.allCases)
    func everySoundQualityWritesAPlayableAudiobook(quality: SoundQuality) async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ChunkCache(folder: folder, voice: "a")
        let plan = AudiobookPlan(reading: reading([block("Introduction", kind: .heading), block("One.")]))
        let tone = (0..<(Speech.sampleRate * 4)).map { Float(sin(Double($0) * 0.05) * 0.3) }
        for text in plan.texts { try cache.save(tone, for: text) }

        let url = folder.appending(path: "Out.m4b")
        try await AudiobookMaker.write(plan, cache: cache, to: url, quality: quality)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.duration).seconds > 8)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        // HE-AAC is stored as AAC at half the sample rate, with the high sounds rebuilt on playback.
        let core = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee.mSampleRate
        #expect(core == Double(Speech.sampleRate) / (quality == .low ? 2 : 1))
    }

    @Test func quietSpeechIsRaisedButNotTooMuch() {
        #expect(abs(AudiobookMaker.loudnessGain(rms: 0.05) - 2) < 0.01)
        #expect(AudiobookMaker.loudnessGain(rms: 0.3) == 1)
        #expect(AudiobookMaker.loudnessGain(rms: 0.001) == 4)
        #expect(AudiobookMaker.loudnessGain(rms: 0) == 1)
    }

    @Test func raisedSpeechNeverGoesPastTheCeiling() {
        var samples = (0..<4800).map { Float(sin(Double($0) * 0.05) * 0.2) }
        samples[2400] = 0.9
        let out = AudiobookMaker.limited(samples, gain: 3)
        #expect(out.allSatisfy { abs($0) <= 0.84 + 0.0001 })
        // Away from the loud moment, the gain applies in full.
        #expect(abs(out[100] - samples[100] * 3) < 0.0001)
        #expect(abs(out[4700] - samples[4700] * 3) < 0.0001)
    }
}
