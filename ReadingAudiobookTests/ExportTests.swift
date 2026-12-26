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
        let base = plan.signature(voice: "a", pronunciations: "")
        #expect(base == plan.signature(voice: "a", pronunciations: ""))
        #expect(base != other.signature(voice: "a", pronunciations: ""))
        #expect(base != plan.signature(voice: "b", pronunciations: ""))
        #expect(base != plan.signature(voice: "a", pronunciations: "Ridderbos=RID-er-boss"))
    }

    @Test func savedSpeechIsKeptPerTextAndVoice() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ChunkCache(folder: folder, voice: "a", pronunciations: "")
        let samples: [Float] = [0, 0.5, -0.5, 1, -1]

        try cache.save(samples, for: "Hello.")
        #expect(cache.contains("Hello."))
        #expect(try cache.sampleCount(for: "Hello.") == samples.count)
        let loaded = try cache.samples(for: "Hello.")
        #expect(zip(loaded, samples).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(!ChunkCache(folder: folder, voice: "b", pronunciations: "").contains("Hello."))

        try cache.save(samples, for: "Old.")
        cache.removeAll(except: ["Hello."])
        #expect(cache.contains("Hello.") && !cache.contains("Old."))
    }

    /// Saved speech and pauses become an audiobook a player sees the chapters of.
    @Test func savedSpeechIsWrittenWithChapters() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = ChunkCache(folder: folder, voice: "a", pronunciations: "")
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
}
