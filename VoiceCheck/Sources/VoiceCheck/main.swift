// Step 1 voice check: proves Kokoro (KokoroAne v3) loads from our own folder
// and honours a custom pronunciation. Writes the same sentence twice, once
// with the default pronunciation of a name and once with an override that
// was built from a "sounds like" respelling.
//
// Usage: swift run VoiceCheck [output-folder]

import FluidAudio
import Foundation

let name = "Siobhan"
let soundsLike = "shiv awn"
let sentence = "Today \(name) will read the first chapter aloud."
let voice = "af_heart"

let outputFolder = URL(
    fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "output",
    isDirectory: true)

// Keep models in Application Support rather than FluidAudio's default
// ~/.cache/fluidaudio, which is easier for cleanup tools to purge.
guard
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
else {
    print("Could not find the Application Support folder.")
    exit(1)
}
let modelsFolder = appSupport.appendingPathComponent("ReadingAudiobook/Models", isDirectory: true)

do {
    try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: modelsFolder, withIntermediateDirectories: true)

    let start = Date()
    let manager = KokoroAneManager(directory: modelsFolder, version: .v3)
    try await manager.initialize(preloadVoices: [voice])
    print("Loaded in \(String(format: "%.1f", Date().timeIntervalSince(start))) s from \(modelsFolder.path)")

    let defaultPhonemes = try await manager.phonemes(for: sentence)
    let defaultAudio = try await manager.synthesize(text: sentence, voice: voice)
    let defaultURL = outputFolder.appendingPathComponent("1-without-override.wav")
    try defaultAudio.write(to: defaultURL)

    // Respelling -> IPA with the library's own frontend, joined into one word.
    let respelled = try await manager.englishPhonemes(for: soundsLike)
    let overrideIPA = respelled.filter { !$0.isWhitespace && !$0.isPunctuation }
    await manager.setEnglishCustomLexicon([name: overrideIPA])

    let overridePhonemes = try await manager.phonemes(for: sentence)
    let overrideAudio = try await manager.synthesize(text: sentence, voice: voice)
    let overrideURL = outputFolder.appendingPathComponent("2-with-override.wav")
    try overrideAudio.write(to: overrideURL)

    print("Respelling \"\(soundsLike)\" -> /\(overrideIPA)/")
    print("Without override: \(defaultPhonemes)")
    print("With override:    \(overridePhonemes)")
    print("Wrote \(defaultURL.path)")
    print("Wrote \(overrideURL.path)")

    if defaultPhonemes == overridePhonemes {
        print("FAIL: the override did not change the phonemes.")
        exit(2)
    }
    print("OK")
} catch {
    print("Voice check failed: \(error.localizedDescription)")
    exit(1)
}
