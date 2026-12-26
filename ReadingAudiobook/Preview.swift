import AVFoundation
import Foundation

/// Speaks a piece of text once, to hear a voice or a paragraph before making the audiobook.
/// One model is loaded and kept for every preview.
@MainActor @Observable final class SpeechPreview {
    enum State: Equatable {
        case idle
        /// Getting the voice ready or working out the speech; `key` says what was asked for.
        case preparing(key: String)
        case playing(key: String)
    }

    private(set) var state = State.idle
    private(set) var error: String?

    private var speech: Speech?
    /// The pronunciations the loaded voice is using, so they are only changed when needed.
    private var lexicon: [String: String] = [:]
    private var task: Task<Void, Never>?
    /// Counts previews, so a stopped one finishing late cannot end a newer one.
    private var playCount = 0
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(Speech.sampleRate), channels: 1, interleaved: false)

    init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func isActive(_ key: String) -> Bool {
        state == .preparing(key: key) || state == .playing(key: key)
    }

    /// Plays `text` in `voice` with `lexicon`'s pronunciations, stopping anything already
    /// playing. `key` names what is playing, so a button can show that it is the one speaking.
    func play(_ text: String, voice: String, lexicon: [String: String], key: String) {
        stop()
        error = nil
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        state = .preparing(key: key)
        task = Task {
            do {
                let speech = try await loadedSpeech()
                if lexicon != self.lexicon {
                    await speech.use(lexicon)
                    self.lexicon = lexicon
                }
                let samples = try await speech.samples(for: text, voice: voice)
                try Task.checkCancellation()
                try start(samples, key: key)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? LocalizedError)?.errorDescription
                    ?? "The voice couldn’t be played. Try again."
                state = .idle
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        playCount += 1
        player.stop()
        state = .idle
    }

    /// Frees the model's memory, for when the audiobook is being made with its own copy.
    func unload() {
        stop()
        speech = nil
        lexicon = [:]
    }

    /// What the voice would say for a spelling of how a word sounds.
    func phonemes(soundingLike spelling: String) async throws -> String {
        try await loadedSpeech().phonemes(soundingLike: spelling)
    }

    private func loadedSpeech() async throws -> Speech {
        if let speech { return speech }
        let speech = Speech()
        try await speech.load()
        self.speech = speech
        return speech
    }

    private func start(_ samples: [Float], key: String) throws {
        guard let format, !samples.isEmpty,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
            let channel = buffer.floatChannelData?[0]
        else { throw PreviewError.cannotPlay }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        if !engine.isRunning {
            do { try engine.start() } catch { throw PreviewError.cannotPlay }
        }
        state = .playing(key: key)
        let count = playCount
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                if self?.playCount == count { self?.state = .idle }
            }
        }
        player.play()
    }
}

enum PreviewError: LocalizedError {
    case cannotPlay

    var errorDescription: String? {
        "The sound couldn’t be played. Check that the Mac’s sound is on, then try again."
    }
}
