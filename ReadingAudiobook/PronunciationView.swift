import SwiftUI

/// Names and other words the voice says wrong, each with a spelling of how it should sound.
/// Every reading uses them. A new way is always heard before it can be saved.
struct PronunciationView: View {
    @Environment(Library.self) private var library
    @Environment(SpeechPreview.self) private var preview
    @Environment(\.dismiss) private var dismiss
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice

    /// A word to start with, such as one chosen in a reading.
    var startingWord = ""

    @State private var word = ""
    @State private var soundsLike = ""
    /// The saved pronunciation being changed, if any.
    @State private var editingID: UUID?
    /// The last way heard: the word, its spelling and the sounds made from it.
    @State private var heard: (word: String, soundsLike: String, phonemes: String)?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Names and Pronunciations")
                .font(.title2.bold())
            Text("When the voice says a name or word wrong, write how it should sound. It is then said that way in every reading.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            editor

            Divider()

            if library.pronunciations.isEmpty {
                Text("No words yet. Add one above, or right-click a word in a reading and choose Change How It Is Said.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(library.pronunciations.count == 1 ? "1 word" : "\(library.pronunciations.count) words")
                    .font(.headline)
                List(library.pronunciations) { pronunciation in
                    savedRow(pronunciation)
                }
                .listStyle(.bordered)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 560, height: 600)
        .onAppear { start(with: startingWord) }
        .onDisappear { preview.stop() }
    }

    // MARK: - Editing

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editingID == nil ? "Add a word" : "Change “\(word)”")
                .font(.headline)
            HStack {
                TextField("Word, like Siobhan", text: $word)
                    .textFieldStyle(.roundedBorder)
                hearButton(
                    "Hear Now", help: "Hear how the voice says it now", key: "current",
                    disabled: !Pronunciation.isWord(word), action: hearCurrent)
            }
            HStack {
                TextField("Sounds like, like shiv awn", text: $soundsLike)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(hearNew)
                hearButton(
                    "Hear It", help: "Hear the word said this new way", key: "new",
                    disabled: !Pronunciation.isWord(word) || trimmedSoundsLike.isEmpty, action: hearNew)
            }
            Text("Write it the way it sounds, with a space between the parts. Try a few spellings until it sounds right.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !word.isEmpty && !Pronunciation.isWord(word) {
                Text("Type one word, without spaces or numbers.")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let message = error ?? preview.error {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(heardPhonemes == nil)
                if editingID != nil || !word.isEmpty || !soundsLike.isEmpty {
                    Button("Clear") { start(with: "") }
                }
                if heardPhonemes == nil && Pronunciation.isWord(word) && !trimmedSoundsLike.isEmpty {
                    Text("Listen with Hear It before saving.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    private var trimmedSoundsLike: String { soundsLike.trimmingCharacters(in: .whitespaces) }

    private var trimmedWord: String { word.trimmingCharacters(in: .whitespaces) }

    /// The sounds to save: only when the word and spelling are exactly the ones last heard.
    private var heardPhonemes: String? {
        guard let heard, heard.word == trimmedWord, heard.soundsLike == trimmedSoundsLike,
            Pronunciation.isWord(trimmedWord)
        else { return nil }
        return heard.phonemes
    }

    private func start(with startingWord: String) {
        preview.stop()
        error = nil
        heard = nil
        let base = Self.withoutPossessive(startingWord.trimmingCharacters(in: .whitespaces))
        if let saved = library.pronunciation(for: base), !base.isEmpty {
            edit(saved)
        } else {
            editingID = nil
            word = base
            soundsLike = ""
        }
    }

    private func edit(_ pronunciation: Pronunciation) {
        editingID = pronunciation.id
        word = pronunciation.word
        soundsLike = pronunciation.soundsLike
        heard = (pronunciation.word, pronunciation.soundsLike, pronunciation.phonemes)
        error = nil
    }

    /// The word as the voice says it without a saved pronunciation for it.
    private func hearCurrent() {
        var lexicon = library.lexicon
        lexicon[Pronunciation.key(trimmedWord)] = nil
        play(trimmedWord, lexicon: lexicon, key: "current")
    }

    private func hearNew() {
        let word = trimmedWord, spelling = trimmedSoundsLike
        guard Pronunciation.isWord(word), !spelling.isEmpty else { return }
        error = nil
        preview.stop()
        working = true
        Task {
            defer { working = false }
            do {
                let phonemes = try await preview.phonemes(soundingLike: spelling)
                heard = (word, spelling, phonemes)
                var lexicon = library.lexicon
                lexicon[Pronunciation.key(word)] = phonemes
                play(word, lexicon: lexicon, key: "new")
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "That spelling couldn’t be heard. Try again."
            }
        }
    }

    private func save() {
        guard let phonemes = heardPhonemes else { return }
        library.setPronunciation(
            Pronunciation(id: editingID ?? UUID(), word: trimmedWord, soundsLike: trimmedSoundsLike, phonemes: phonemes))
        start(with: "")
    }

    // MARK: - Saved words

    private func savedRow(_ pronunciation: Pronunciation) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(pronunciation.word)
                Text("sounds like “\(pronunciation.soundsLike)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            hearButton(
                "Hear", help: "Hear how it is said", key: "saved-\(pronunciation.id)", disabled: false
            ) {
                play(pronunciation.word, lexicon: library.lexicon, key: "saved-\(pronunciation.id)")
            }
            Button("Change") { edit(pronunciation) }
            Button("Remove \(pronunciation.word)", systemImage: "minus.circle") {
                if editingID == pronunciation.id { start(with: "") }
                library.removePronunciation(pronunciation.id)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Go back to how the voice says it on its own")
        }
    }

    // MARK: - Listening

    private func play(_ text: String, lexicon: [String: String], key: String) {
        preview.play(text, voice: Speech.voice(savedVoice), lexicon: lexicon, key: key)
    }

    private func hearButton(
        _ title: String, help: String, key: String, disabled: Bool, action: @escaping () -> Void
    ) -> some View {
        let busy = preview.state == .preparing(key: key) || (key == "new" && working)
        return Button {
            if preview.isActive(key) { preview.stop() } else { action() }
        } label: {
            if busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(title)
                }
            } else if preview.state == .playing(key: key) {
                Label("Stop", systemImage: "stop.fill")
            } else {
                Label(title, systemImage: "play.fill")
            }
        }
        .disabled(disabled || (key == "new" && working))
        .help(help)
    }

    /// "Siobhan’s" is said as "Siobhan" plus an ending, so the name is what to change.
    static func withoutPossessive(_ word: String) -> String {
        for ending in ["’s", "'s"] where word.count > ending.count + 1 && word.hasSuffix(ending) {
            return String(word.dropLast(ending.count))
        }
        return word
    }
}
