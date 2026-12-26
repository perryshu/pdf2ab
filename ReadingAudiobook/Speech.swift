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
    private let manager: KokoroAneManager

    init(voice: String = Speech.defaultVoice, modelsFolder: URL = Speech.modelsFolder) {
        manager = KokoroAneManager(directory: modelsFolder, version: .v3)
        self.voice = voice
    }

    /// Downloads the model and every offered voice on first use, so a different voice can be
    /// chosen later without the internet, then loads them from the models folder.
    func load() async throws {
        do {
            try FileManager.default.createDirectory(at: Speech.modelsFolder, withIntermediateDirectories: true)
            try await manager.initialize(preloadVoices: Set(Speech.voices.map(\.id)).union([voice]))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpeechError.cannotLoad
        }
    }

    /// Mono Float32 samples at `Speech.sampleRate`. Long text is split by the library.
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
    case unexpectedSampleRate(Int)

    var errorDescription: String? {
        switch self {
        case .cannotLoad:
            return "The voice could not be loaded. The first time, it needs an internet connection to "
                + "download. Connect to Wi-Fi and try again."
        case .unexpectedSampleRate(let rate):
            return "The voice produced audio at \(rate) Hz instead of \(Speech.sampleRate) Hz."
        }
    }
}
