// The only file that imports FluidAudio, so the speech engine can be replaced.

import FluidAudio
import Foundation

struct Speech: Sendable {
    static let sampleRate = KokoroAneConstants.sampleRate

    private let manager: KokoroAneManager
    private let voice: String

    init(modelsFolder: URL, voice: String) {
        manager = KokoroAneManager(directory: modelsFolder, version: .v3)
        self.voice = voice
    }

    /// Downloads the model on first use, then loads it from `modelsFolder`.
    func load() async throws {
        try await manager.initialize(preloadVoices: [voice])
    }

    /// Mono Float32 samples at `Speech.sampleRate`.
    func samples(for text: String) async throws -> [Float] {
        let result = try await manager.synthesizeDetailed(text: text, voice: voice)
        guard result.sampleRate == Speech.sampleRate else {
            throw SpeechError.unexpectedSampleRate(result.sampleRate)
        }
        return result.samples
    }
}

enum SpeechError: LocalizedError {
    case unexpectedSampleRate(Int)

    var errorDescription: String? {
        switch self {
        case .unexpectedSampleRate(let rate):
            return "The voice produced audio at \(rate) Hz instead of \(Speech.sampleRate) Hz."
        }
    }
}
