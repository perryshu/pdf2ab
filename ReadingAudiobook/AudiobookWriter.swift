import AVFoundation
import CoreMedia

/// How the audiobook is encoded: smaller files sound a little duller.
enum SoundQuality: String, CaseIterable, Sendable {
    case highest, higher, medium, low

    static let key = "soundQuality"
    static let standard = SoundQuality.medium

    init(saved: String) { self = SoundQuality(rawValue: saved) ?? .standard }

    var name: String {
        switch self {
        case .highest: return "Highest"
        case .higher: return "Higher"
        case .medium: return "Medium"
        case .low: return "Low"
        }
    }

    var bitRate: Int {
        switch self {
        case .highest: return 64_000
        case .higher: return 48_000
        case .medium: return 32_000
        case .low: return 24_000
        }
    }

    /// Low uses HE-AAC, which rebuilds high sounds instead of storing them: much smaller, but
    /// duller. Below 32 kbps plain AAC sounds worse than that.
    var formatID: AudioFormatID { self == .low ? kAudioFormatMPEG4AAC_HE : kAudioFormatMPEG4AAC }

    /// Megabytes for an hour of listening.
    var megabytesPerHour: Int { bitRate * 3600 / 8 / 1_000_000 }
}

/// Streams mono Float32 PCM into a mono AAC `.m4b` with a title and chapter markers.
///
/// Chapter lengths must be known up front: chapters are written as a QuickTime
/// chapter text track (one timed text sample per chapter) linked to the audio
/// track, which is what AVFoundation-based players read.
final class AudiobookWriter {
    struct Chapter {
        var title: String
        var sampleCount: Int
    }

    private let writer: AVAssetWriter
    private let audioInput: AVAssetWriterInput
    private let chapterInput: AVAssetWriterInput
    private let audioFormat: CMAudioFormatDescription
    private let chapterFormat: CMFormatDescription
    private let sampleRate: Int
    private let chapters: [Chapter]
    private let chapterStarts: [Int]
    private let totalSamples: Int
    private var position = 0
    private var nextChapter = 0

    init(
        url: URL, title: String, author: String, sampleRate: Int, chapters: [Chapter], quality: SoundQuality = .standard
    ) throws {
        guard !chapters.isEmpty, chapters.allSatisfy({ $0.sampleCount > 0 }) else {
            throw AudiobookWriterError.noAudio
        }
        self.sampleRate = sampleRate
        self.chapters = chapters
        var starts: [Int] = []
        var total = 0
        for chapter in chapters {
            starts.append(total)
            total += chapter.sampleCount
        }
        chapterStarts = starts
        totalSamples = total

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        // There is no .m4b file type; an audiobook is an MPEG-4 audio file with that extension.
        writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        writer.shouldOptimizeForNetworkUse = true
        writer.metadata = Self.metadata(title: title, author: author)

        audioFormat = try Self.makeAudioFormat(sampleRate: sampleRate)
        audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: quality.formatID,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: sampleRate,
                AVEncoderBitRateKey: quality.bitRate,
            ],
            sourceFormatHint: audioFormat)
        audioInput.expectsMediaDataInRealTime = false

        chapterFormat = try Self.makeChapterFormat()
        chapterInput = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: chapterFormat)
        chapterInput.expectsMediaDataInRealTime = false
        // A chapter track is navigation data, not something to display.
        chapterInput.marksOutputTrackAsEnabled = false
        // Untagged tracks read back as "und", which language-based chapter lookups skip.
        chapterInput.languageCode = "eng"
        chapterInput.extendedLanguageTag = "en"
        audioInput.languageCode = "eng"
        audioInput.extendedLanguageTag = "en"

        guard writer.canAdd(audioInput) else { throw AudiobookWriterError.cannotAddTrack("audio") }
        writer.add(audioInput)
        guard writer.canAdd(chapterInput) else { throw AudiobookWriterError.cannotAddTrack("chapter") }
        writer.add(chapterInput)
        audioInput.addTrackAssociation(withTrackOf: chapterInput, type: AVAssetTrack.AssociationType.chapterList.rawValue)

        guard writer.startWriting() else { throw AudiobookWriterError.writer(writer.error) }
        writer.startSession(atSourceTime: .zero)
    }

    /// Appends the next samples. Call in order; the total must match the chapter lengths.
    func append(_ samples: [Float]) async throws {
        guard !samples.isEmpty else { return }
        guard position + samples.count <= totalSamples else { throw AudiobookWriterError.tooManySamples }
        let buffer = try makeAudioBuffer(samples[...], at: position)
        try await waitUntilAudioReady()
        guard audioInput.append(buffer) else { throw AudiobookWriterError.writer(writer.error) }
        position += samples.count
    }

    func finish() async throws {
        guard position == totalSamples else {
            writer.cancelWriting()
            throw AudiobookWriterError.missingSamples(expected: totalSamples, got: position)
        }
        audioInput.markAsFinished()
        while nextChapter < chapters.count {
            try appendReadyChapterMarkers()
            try await pause()
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw AudiobookWriterError.writer(writer.error) }
    }

    func cancel() {
        writer.cancelWriting()
    }

    // MARK: - Private

    /// The writer interleaves tracks and stops accepting audio until the chapter
    /// track catches up, so feed it markers whenever the audio input is not ready.
    private func waitUntilAudioReady() async throws {
        while true {
            try appendReadyChapterMarkers()
            if audioInput.isReadyForMoreMediaData { return }
            try await pause()
        }
    }

    private func appendReadyChapterMarkers() throws {
        while nextChapter < chapters.count, chapterInput.isReadyForMoreMediaData {
            let chapter = chapters[nextChapter]
            let buffer = try makeChapterBuffer(
                chapter.title, start: chapterStarts[nextChapter], length: chapter.sampleCount)
            guard chapterInput.append(buffer) else { throw AudiobookWriterError.writer(writer.error) }
            nextChapter += 1
            // Finish the track at once, or the writer keeps waiting for more of it.
            if nextChapter == chapters.count { chapterInput.markAsFinished() }
        }
    }

    private func pause() async throws {
        guard writer.status == .writing else { throw AudiobookWriterError.writer(writer.error) }
        try Task.checkCancellation()
        try await Task.sleep(for: .milliseconds(5))
    }

    private func time(_ samples: Int) -> CMTime {
        CMTime(value: CMTimeValue(samples), timescale: CMTimeScale(sampleRate))
    }

    private func makeAudioBuffer(_ samples: ArraySlice<Float>, at start: Int) throws -> CMSampleBuffer {
        let byteCount = samples.count * MemoryLayout<Float>.size
        let block = try CMBlockBuffer(length: byteCount, flags: .assureMemoryNow)
        try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return try CMSampleBuffer(
            dataBuffer: block,
            formatDescription: audioFormat,
            numSamples: samples.count,
            presentationTimeStamp: time(start),
            packetDescriptions: [])
    }

    /// A 3GPP timed-text sample: big-endian UInt16 length, UTF-8 text, then an
    /// `encd` box declaring UTF-8, as Apple's own chapter tracks do.
    private func makeChapterBuffer(_ title: String, start: Int, length: Int) throws -> CMSampleBuffer {
        let text = Data(title.utf8.prefix(Int(UInt16.max)))
        var data = Data()
        data.append(contentsOf: withUnsafeBytes(of: UInt16(text.count).bigEndian, Array.init))
        data.append(text)
        data.append(contentsOf: [0, 0, 0, 12] + Array("encd".utf8) + [0, 0, 1, 0])

        let block = try CMBlockBuffer(length: data.count, flags: .assureMemoryNow)
        try data.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let timing = CMSampleTimingInfo(duration: time(length), presentationTimeStamp: time(start), decodeTimeStamp: .invalid)
        return try CMSampleBuffer(
            dataBuffer: block,
            formatDescription: chapterFormat,
            numSamples: 1,
            sampleTimings: [timing],
            sampleSizes: [data.count])
    }

    private static func makeAudioFormat(sampleRate: Int) throws -> CMAudioFormatDescription {
        let description = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0)
        return try CMAudioFormatDescription(audioStreamBasicDescription: description)
    }

    private static func makeChapterFormat() throws -> CMFormatDescription {
        let black: [CFString: Any] = [
            kCMTextFormatDescriptionColor_Red: 0, kCMTextFormatDescriptionColor_Green: 0,
            kCMTextFormatDescriptionColor_Blue: 0, kCMTextFormatDescriptionColor_Alpha: 255,
        ]
        let zeroRect: [CFString: Any] = [
            kCMTextFormatDescriptionRect_Top: 0, kCMTextFormatDescriptionRect_Left: 0,
            kCMTextFormatDescriptionRect_Bottom: 0, kCMTextFormatDescriptionRect_Right: 0,
        ]
        let style: [CFString: Any] = [
            kCMTextFormatDescriptionStyle_StartChar: 0, kCMTextFormatDescriptionStyle_EndChar: 0,
            kCMTextFormatDescriptionStyle_Font: 1, kCMTextFormatDescriptionStyle_FontFace: 0,
            kCMTextFormatDescriptionStyle_ForegroundColor: black, kCMTextFormatDescriptionStyle_FontSize: 12,
        ]
        let extensions: [CFString: Any] = [
            kCMTextFormatDescriptionExtension_DisplayFlags: 0,
            kCMTextFormatDescriptionExtension_BackgroundColor: black,
            kCMTextFormatDescriptionExtension_DefaultTextBox: zeroRect,
            kCMTextFormatDescriptionExtension_DefaultStyle: style,
            kCMTextFormatDescriptionExtension_HorizontalJustification: 0,
            kCMTextFormatDescriptionExtension_VerticalJustification: 0,
            kCMTextFormatDescriptionExtension_FontTable: ["1": "Sans-Serif"],
        ]
        var format: CMFormatDescription?
        let status = CMFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            mediaType: kCMMediaType_Text,
            mediaSubType: kCMTextFormatType_3GText,
            extensions: extensions as CFDictionary,
            formatDescriptionOut: &format)
        guard status == noErr, let format else { throw AudiobookWriterError.chapterFormat(status) }
        return format
    }

    private static func metadata(title: String, author: String) -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item
        }
        return [
            item(.iTunesMetadataSongName, title),
            item(.iTunesMetadataAlbum, title),
            item(.iTunesMetadataArtist, author),
            item(.iTunesMetadataAlbumArtist, author),
        ]
    }
}

enum AudiobookWriterError: LocalizedError {
    case noAudio
    case cannotAddTrack(String)
    case chapterFormat(OSStatus)
    case tooManySamples
    case missingSamples(expected: Int, got: Int)
    case writer(Error?)

    var errorDescription: String? {
        switch self {
        case .noAudio:
            return "There is no audio to save. Add some text and try again."
        case .cannotAddTrack(let kind):
            return "The audiobook file could not hold the \(kind) track."
        case .chapterFormat(let status):
            return "The chapter list could not be prepared (error \(status))."
        case .tooManySamples, .missingSamples:
            return "The audio did not match the chapter lengths, so the audiobook was not saved."
        case .writer(let error):
            return "The audiobook could not be saved. \(error?.localizedDescription ?? "")"
        }
    }
}
