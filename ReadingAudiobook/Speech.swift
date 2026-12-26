// The only file that imports FluidAudio, so the speech engine can be replaced.

import FluidAudio
import Foundation

struct Speech: Sendable {
    static let sampleRate = KokoroAneConstants.sampleRate
    static let defaultVoice = "af_heart"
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

    /// Downloads the model on first use, then loads it from the models folder.
    func load() async throws {
        do {
            try FileManager.default.createDirectory(at: Speech.modelsFolder, withIntermediateDirectories: true)
            try await manager.initialize(preloadVoices: [voice])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SpeechError.cannotLoad
        }
    }

    /// Mono Float32 samples at `Speech.sampleRate`. Long text is split by the library.
    func samples(for text: String) async throws -> [Float] {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice)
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
