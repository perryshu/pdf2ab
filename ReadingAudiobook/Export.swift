import CryptoKit
import Foundation

/// What the audiobook will say, in order: chapters made of speech and pauses.
struct AudiobookPlan: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case speech(String)
        case pause(Double)
    }

    struct Chapter: Equatable, Sendable {
        var title: String
        var parts: [Part]
    }

    static let paragraphPause = 0.6
    static let beforeHeadingPause = 1.5
    static let afterHeadingPause = 0.8
    /// Without headings a chapter starts every few pages, so a player can still skip around.
    static let pagesPerChapter = 5

    var title: String
    var chapters: [Chapter]

    /// Every piece of text to speak, in order.
    var texts: [String] {
        chapters.flatMap(\.parts).compactMap { part in
            if case .speech(let text) = part { return text }
            return nil
        }
    }

    init(title: String, chapters: [Chapter]) {
        self.title = title
        self.chapters = chapters
    }

    init(reading: Reading) {
        title = reading.title
        let spoken: [(block: Block, text: String)] = reading.blocks.filter { !$0.isRemoved }.compactMap { block in
            var text = block.currentText
            if reading.removesCitations { text = Cleaner.removingCitations(from: text) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (block, text)
        }
        func isHeading(_ block: Block) -> Bool { block.kind == .title || block.kind == .heading }
        let usesHeadings = spoken.contains { $0.block.kind == .heading }

        var chapters: [Chapter] = []
        var pageGroup = -1
        for (index, item) in spoken.enumerated() {
            if usesHeadings {
                if chapters.isEmpty || isHeading(item.block) {
                    chapters.append(Chapter(title: isHeading(item.block) ? item.text : reading.title, parts: []))
                }
            } else if reading.pageCount <= Self.pagesPerChapter {
                if chapters.isEmpty { chapters.append(Chapter(title: reading.title, parts: [])) }
            } else if item.block.page / Self.pagesPerChapter != pageGroup {
                pageGroup = item.block.page / Self.pagesPerChapter
                let first = pageGroup * Self.pagesPerChapter + 1
                let last = min(first + Self.pagesPerChapter - 1, reading.pageCount)
                chapters.append(Chapter(title: first == last ? "Page \(first)" : "Pages \(first)–\(last)", parts: []))
            }

            let nextIsHeading = index + 1 < spoken.count && isHeading(spoken[index + 1].block)
            let pause =
                nextIsHeading
                ? Self.beforeHeadingPause : isHeading(item.block) ? Self.afterHeadingPause : Self.paragraphPause
            chapters[chapters.count - 1].parts += [.speech(item.text), .pause(pause)]
        }
        self.chapters = chapters
    }

    /// Changes whenever anything that would be heard changes.
    func signature(voice: String, pronunciations: String) -> String {
        var text = "\(Speech.modelVersion)\n\(voice)\n\(pronunciations)\n\(title)\n"
        for chapter in chapters {
            text += "# \(chapter.title)\n"
            for part in chapter.parts {
                switch part {
                case .speech(let speech): text += "s \(speech)\n"
                case .pause(let seconds): text += "p \(seconds)\n"
                }
            }
        }
        return ChunkCache.hash(text)
    }

    static func silence(_ seconds: Double) -> Int { Int(seconds * Double(Speech.sampleRate)) }
}

/// Finished speech saved one file per piece of text, so a stopped audiobook resumes where it
/// left off. A file's name comes from its text, voice and pronunciations, so changing any of
/// them makes a new file and leaves the others to be reused.
struct ChunkCache: Sendable {
    let folder: URL
    let voice: String
    let pronunciations: String

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func url(for text: String) -> URL {
        folder.appending(path: Self.hash("\(Speech.modelVersion)\n\(voice)\n\(pronunciations)\n\(text)") + ".pcm")
    }

    func contains(_ text: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: text).path(percentEncoded: false))
    }

    /// Stored as 16-bit samples: half the space of the voice's 32-bit output and no audible
    /// difference once encoded at 64 kbps.
    func save(_ samples: [Float], for text: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let values = samples.map { Int16((max(-1, min(1, $0)) * Float(Int16.max)).rounded()).littleEndian }
        let data = values.withUnsafeBytes { Data($0) }
        try data.write(to: url(for: text), options: .atomic)
    }

    func samples(for text: String) throws -> [Float] {
        let data = try Data(contentsOf: url(for: text))
        return data.withUnsafeBytes { buffer in
            buffer.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / Float(Int16.max) }
        }
    }

    func sampleCount(for text: String) throws -> Int {
        let size = try FileManager.default.attributesOfItem(atPath: url(for: text).path(percentEncoded: false))[.size]
        return ((size as? Int) ?? 0) / MemoryLayout<Int16>.size
    }

    /// Deletes saved speech the plan no longer uses, so the folder does not keep growing.
    func removeAll(except texts: [String]) {
        let keep = Set(texts.map { url(for: $0).lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "pcm" && !keep.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// Speaks a plan, then writes the audiobook. Runs off the main thread.
enum AudiobookMaker {
    struct Progress: Sendable {
        var done: Int
        var total: Int
        var secondsLeft: Double?
    }

    /// Speaks every piece of text not already saved. A piece that fails is tried once more,
    /// then left out and returned, so the rest is still saved for the next try.
    @concurrent static func speak(
        _ plan: AudiobookPlan, speech: Speech, cache: ChunkCache,
        progress: @escaping @Sendable (Progress) async -> Void
    ) async throws -> [String] {
        let texts = plan.texts
        cache.removeAll(except: texts)
        let missing = texts.filter { !cache.contains($0) }
        var done = texts.count - missing.count
        guard !missing.isEmpty else { return [] }

        try await speech.load()
        await progress(Progress(done: done, total: texts.count))
        var failed: [String] = []
        let start = Date()
        var charactersDone = 0
        let charactersTotal = missing.reduce(0) { $0 + $1.count }
        for text in missing {
            try Task.checkCancellation()
            var samples: [Float]?
            for _ in 1...2 where samples == nil {
                try Task.checkCancellation()
                samples = try? await speech.samples(for: text)
            }
            if let samples, !samples.isEmpty {
                try cache.save(samples, for: text)
            } else {
                failed.append(text)
            }
            done += 1
            charactersDone += text.count
            let elapsed = Date().timeIntervalSince(start)
            // Early guesses swing wildly; wait for a few paragraphs' worth.
            let secondsLeft =
                charactersDone >= 400 && elapsed > 5
                ? elapsed / Double(charactersDone) * Double(charactersTotal - charactersDone) : nil
            await progress(Progress(done: done, total: texts.count, secondsLeft: secondsLeft))
        }
        return failed
    }

    /// Joins the saved speech and pauses into an `.m4b` with one chapter marker per chapter.
    /// Writes beside `url` first, so a stopped or failed write never replaces a good file.
    @concurrent static func write(_ plan: AudiobookPlan, cache: ChunkCache, to url: URL) async throws {
        var chapters: [AudiobookWriter.Chapter] = []
        for chapter in plan.chapters {
            var count = 0
            for part in chapter.parts {
                switch part {
                case .speech(let text): count += try cache.sampleCount(for: text)
                case .pause(let seconds): count += AudiobookPlan.silence(seconds)
                }
            }
            chapters.append(AudiobookWriter.Chapter(title: chapter.title, sampleCount: count))
        }

        let partial = url.deletingLastPathComponent().appending(path: "partial-audiobook.m4b")
        let writer = try AudiobookWriter(
            url: partial, title: plan.title, author: "Reading Audiobook", sampleRate: Speech.sampleRate,
            chapters: chapters)
        do {
            for part in plan.chapters.flatMap(\.parts) {
                try Task.checkCancellation()
                switch part {
                case .speech(let text): try await writer.append(try cache.samples(for: text))
                case .pause(let seconds):
                    try await writer.append([Float](repeating: 0, count: AudiobookPlan.silence(seconds)))
                }
            }
            try await writer.finish()
        } catch {
            writer.cancel()
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: url)
        }
    }
}
