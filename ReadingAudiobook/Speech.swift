// The only file that imports FluidAudio, so the speech engine can be replaced.

import FluidAudio
import Foundation

struct Speech: Sendable {
    static let sampleRate = KokoroAneConstants.sampleRate
    static let defaultVoice = "af_heart"

    struct Voice: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let about: String
    }

    /// American voices only: the English pronunciation here is American, so British voices
    /// would sound mixed. These are the ones Kokoro's makers rate best (VOICES.md).
    static let voices = [
        Voice(id: "af_heart", name: "Heart", about: "Woman, warm. The clearest voice."),
        Voice(id: "af_bella", name: "Bella", about: "Woman, bright."),
        Voice(id: "am_michael", name: "Michael", about: "Man, calm and lower."),
        Voice(id: "am_fenrir", name: "Fenrir", about: "Man, lighter."),
    ]

    /// A saved voice choice, or the default if it is no longer offered.
    static func voice(_ id: String) -> String {
        voices.contains { $0.id == id } ? id : defaultVoice
    }
    /// Part of every saved chunk's name, so audio from a different model is never reused.
    static let modelVersion = "kokoro-ane-v3"

    static var modelsFolder: URL {
        URL.applicationSupportDirectory.appending(path: "ReadingAudiobook/Models", directoryHint: .isDirectory)
    }

    let voice: String
    /// Each word's lookup form and what to say for it.
    let lexicon: [String: String]
    private let manager: KokoroAneManager

    init(voice: String = Speech.defaultVoice, lexicon: [String: String] = [:], modelsFolder: URL = Speech.modelsFolder) {
        manager = KokoroAneManager(directory: modelsFolder, version: .v3)
        self.voice = voice
        self.lexicon = lexicon
    }

    /// Downloads the model and every offered voice on first use, so a different voice can be
    /// chosen later without the internet, then loads them from the models folder.
    func load() async throws {
        do {
            try FileManager.default.createDirectory(at: Speech.modelsFolder, withIntermediateDirectories: true)
            try await manager.initialize(preloadVoices: Set(Speech.voices.map(\.id)).union([voice]))
            await manager.setEnglishCustomLexicon(lexicon)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpeechError.cannotLoad
        }
    }

    /// Mono Float32 samples at `Speech.sampleRate`. Long text is split by the library.
    /// Replaces how words are said, for previews of changes not yet saved.
    func use(_ lexicon: [String: String]) async {
        await manager.setEnglishCustomLexicon(lexicon)
    }

    /// What the voice would say for a spelling of how a word sounds, such as "shiv awn",
    /// joined into one word so it can stand in for one.
    func phonemes(soundingLike spelling: String) async throws -> String {
        let phonemes = try await manager.englishPhonemes(for: spelling)
        let joined = phonemes.filter { !$0.isWhitespace && !$0.isPunctuation }
        guard !joined.isEmpty else { throw SpeechError.cannotRespell }
        return joined
    }

    /// `voice` overrides this speech's voice, so one loaded model can preview them all.
    func samples(for text: String, voice: String? = nil) async throws -> [Float] {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice ?? self.voice)
        guard result.sampleRate == Speech.sampleRate else {
            throw SpeechError.unexpectedSampleRate(result.sampleRate)
        }
        return result.samples
    }
}

enum SpeechError: LocalizedError {
    case cannotLoad
    case cannotRespell
    case unexpectedSampleRate(Int)

    var errorDescription: String? {
        switch self {
        case .cannotLoad:
            return "The voice could not be loaded. The first time, it needs an internet connection to "
                + "download. Connect to Wi-Fi and try again."
        case .cannotRespell:
            return "That spelling couldn’t be turned into sounds. Try writing it with ordinary letters, like “shiv awn”."
        case .unexpectedSampleRate(let rate):
            return "The voice produced audio at \(rate) Hz instead of \(Speech.sampleRate) Hz."
        }
    }
}
