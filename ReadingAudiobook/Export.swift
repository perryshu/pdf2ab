import AVFoundation
import CryptoKit
import Foundation

/// What the audiobook will say, in order: chapters made of speech and pauses.
struct AudiobookPlan: Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case speech(String)
        case pause(Double)
    }

    struct Chapter: Equatable, Sendable {
        /// The block the chapter starts with.
        var id: UUID
        var title: String
        var parts: [Part]
    }

    static let paragraphPause = 0.6
    static let beforeHeadingPause = 1.5
    static let afterHeadingPause = 0.8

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

    /// The chapters chosen for the audiobook, or all of them with `allChapters`.
    init(reading: Reading, allChapters: Bool = false) {
        title = reading.title
        let spoken = reading.spokenBlocks
        let marks = Dictionary(reading.chapterMarks.map { ($0.blockID, $0.title) }, uniquingKeysWith: { first, _ in first })
        func isHeading(_ block: Block) -> Bool { block.kind == .title || block.kind == .heading }

        var chapters: [Chapter] = []
        for (index, item) in spoken.enumerated() {
            if let title = marks[item.block.id] {
                chapters.append(Chapter(id: item.block.id, title: title, parts: []))
            }
            guard !chapters.isEmpty else { continue }
            let nextIsHeading = index + 1 < spoken.count && isHeading(spoken[index + 1].block)
            let pause =
                nextIsHeading
                ? Self.beforeHeadingPause : isHeading(item.block) ? Self.afterHeadingPause : Self.paragraphPause
            chapters[chapters.count - 1].parts += [.speech(item.text), .pause(pause)]
        }
        let excluded = allChapters ? [] : reading.excludedChapters ?? []
        self.chapters = chapters.filter { !excluded.contains($0.id) }
    }

    /// Changes whenever anything that would be heard changes.
    func signature(voice: String, pronunciations: String = "", quality: SoundQuality = .highest) -> String {
        var text = "\(Speech.modelVersion)\n\(voice)\n\(pronunciations)\n\(title)\n"
        // Audiobooks made before the choice existed were all made at the highest quality.
        if quality != .highest { text += "quality \(quality.rawValue)\n" }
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
/// left off. A file's name comes from its text, voice and the pronunciations of words in it,
/// so changing any of them makes a new file and leaves the others to be reused.
struct ChunkCache: Sendable {
    let folder: URL
    let voice: String
    /// Each word's lookup form and what to say for it, as `Library.lexicon` gives them.
    var lexicon: [String: String] = [:]

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func url(for text: String) -> URL {
        let pronunciations = Pronunciation.used(in: text, from: lexicon)
        return folder.appending(path: Self.hash("\(Speech.modelVersion)\n\(voice)\n\(pronunciations)\n\(text)") + ".caf")
    }

    func contains(_ text: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: text).path(percentEncoded: false))
    }

    private static var format: AVAudioFormat? {
        AVAudioFormat(standardFormatWithSampleRate: Double(Speech.sampleRate), channels: 1)
    }

    /// Stored as Apple Lossless at 16 bits: about a quarter of the voice's 32-bit output,
    /// with no audible difference once encoded for the audiobook.
    func save(_ samples: [Float], for text: String) throws {
        guard let format = Self.format,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1))),
            let channel = buffer.floatChannelData?[0]
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() { channel[index] = sample }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = url(for: text)
        // Written beside the final name and moved into place, so a crash never leaves a
        // half-written file that looks finished.
        let partial = destination.deletingPathExtension().appendingPathExtension("partial.caf")
        try? FileManager.default.removeItem(at: partial)
        do {
            let file = try AVAudioFile(
                forWriting: partial,
                settings: [
                    AVFormatIDKey: kAudioFormatAppleLossless,
                    AVSampleRateKey: Speech.sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitDepthHintKey: 16,
                ],
                commonFormat: .pcmFormatFloat32, interleaved: false)
            if samples.count > 0 { try file.write(from: buffer) }
        }
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
    }

    func samples(for text: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: url(for: text), commonFormat: .pcmFormatFloat32, interleaved: false)
        let length = AVAudioFrameCount(file.length)
        guard length > 0 else { return [] }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: length) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    func sampleCount(for text: String) throws -> Int {
        Int(try AVAudioFile(forReading: url(for: text)).length)
    }

    /// Deletes saved speech the plan no longer uses, so the folder does not keep growing.
    /// Also clears speech saved in the older raw format, which is no longer read.
    func removeAll(except texts: [String]) {
        let keep = Set(texts.map { url(for: $0).lastPathComponent })
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where ["caf", "pcm"].contains(file.pathExtension) && !keep.contains(file.lastPathComponent) {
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

    /// Speaks every piece of text not already saved. Saved speech for text in neither the plan
    /// nor `keeping` is deleted, so leaving chapters out doesn't throw away their speech. A piece that fails is tried once more,
    /// then left out and returned, so the rest is still saved for the next try.
    @concurrent static func speak(
        _ plan: AudiobookPlan, keeping: [String] = [], speech: Speech, cache: ChunkCache,
        progress: @escaping @Sendable (Progress) async -> Void
    ) async throws -> [String] {
        let texts = plan.texts
        cache.removeAll(except: texts + keeping)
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

    /// The voice speaks well below the usual level for spoken audio, so audiobooks sounded
    /// quiet. Raises the whole book evenly to an average of about −20 dB. Never more than four
    /// times as loud, so a very quiet piece isn't blown up.
    static func loudnessGain(rms: Float) -> Float {
        let target: Float = 0.1  // −20 dB
        guard rms > 0 else { return 1 }
        return min(max(target / rms, 1), 4)
    }

    /// Applies `gain`, then turns down the rare moments that would go past −1.5 dB. The turn
    /// down starts 5 ms before such a moment and recovers over 50 ms, so it isn't heard as
    /// a click the way cutting off the top of the sound would be.
    static func limited(_ samples: [Float], gain: Float) -> [Float] {
        let ceiling: Float = 0.84
        let attack: Float = 1 / Float(Speech.sampleRate / 200)
        let release: Float = 1 / Float(Speech.sampleRate / 20)
        let raised = samples.map { $0 * gain }
        var level = [Float](repeating: 1, count: raised.count)
        var previous: Float = 1
        for index in raised.indices {
            let needed = abs(raised[index]) > ceiling ? ceiling / abs(raised[index]) : 1
            previous = min(needed, previous + release)
            level[index] = previous
        }
        var next: Float = 1
        for index in raised.indices.reversed() {
            next = min(level[index], next + attack)
            level[index] = next
        }
        return zip(raised, level).map { $0 * $1 }
    }

    /// Joins the saved speech and pauses into an `.m4b` with one chapter marker per chapter.
    /// Writes beside `url` first, so a stopped or failed write never replaces a good file.
    @concurrent static func write(
        _ plan: AudiobookPlan, cache: ChunkCache, to url: URL, quality: SoundQuality = .standard
    ) async throws {
        var chapters: [AudiobookWriter.Chapter] = []
        var squares: Double = 0
        var spoken = 0
        for chapter in plan.chapters {
            var count = 0
            for part in chapter.parts {
                try Task.checkCancellation()
                switch part {
                case .speech(let text):
                    let samples = try cache.samples(for: text)
                    count += samples.count
                    spoken += samples.count
                    squares = samples.reduce(squares) { $0 + Double($1 * $1) }
                case .pause(let seconds): count += AudiobookPlan.silence(seconds)
                }
            }
            chapters.append(AudiobookWriter.Chapter(title: chapter.title, sampleCount: count))
        }
        let gain = loudnessGain(rms: spoken > 0 ? Float((squares / Double(spoken)).squareRoot()) : 0)

        let partial = url.deletingLastPathComponent().appending(path: "partial-audiobook.m4b")
        let writer = try AudiobookWriter(
            url: partial, title: plan.title, author: "Reading Audiobook", sampleRate: Speech.sampleRate,
            chapters: chapters, quality: quality)
        do {
            for part in plan.chapters.flatMap(\.parts) {
                try Task.checkCancellation()
                switch part {
                case .speech(let text): try await writer.append(limited(try cache.samples(for: text), gain: gain))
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
