import AppKit
import SwiftUI

// MARK: - Dictionary

struct DictionaryHelp: View {
    var body: some View {
        HelpPage(
            topic: .dictionary,
            summary: "The dictionary is a list of words you have told the app are spelled right, such as names and special terms. It is shared by all your readings."
        ) {
            HelpSection(title: "What it is for") {
                HelpText("On scanned pages, the app underlines words in red that the Mac doesn’t know, because they may have been misread. Names and special terms are often spelled right but still get underlined.")
                HelpText("Words in the dictionary are never underlined, and never listed in **Things to check** as possibly misread. Add a word once and it counts in every reading.")
            }
            HelpSection(title: "Adding words") {
                HelpPoint("character.book.closed", "In the Library, click **Dictionary…**. Type or paste words into the box, separated by spaces or commas, and click **Add**.")
                HelpPoint("doc.text", "To add a long list at once, click **Add Words from a File…** and choose a plain text file. Every word in it is added.")
                HelpPoint("cursorarrow.click.2", "In a reading, right-click an underlined word and choose **Add “word” to Dictionary**.")
                HelpPoint("checkmark.circle", "In **Things to check**, click **Spelled Right** next to a word the app thought was misread.")
            }
            HelpSection(title: "Finding and removing words") {
                HelpText("The dictionary window lists every word you have added. Type in the **Search** box to find one. To take a word out, click the minus button next to it. Click **Done** when you are finished.")
            }
            HelpTip("The dictionary only changes how words are checked for spelling. It does not change how the voice says them. To fix how a word sounds, use **Names…** instead.")
            DictionaryTryIt()
            HStack(spacing: 16) {
                HelpLink(.names)
                HelpLink(.checks)
                HelpLink(.fixingWords)
            }
        }
    }
}

/// A sentence with two unusual words underlined, and a practice word list. Adding a word to
/// the list takes its underline away.
private struct DictionaryTryIt: View {
    @State private var words: [String] = []
    @State private var newWords = ""
    @State private var note: String?

    private let sentence = "Ridderbos wrote about eschatology in the letters of Paul."
    private let unusual = ["Ridderbos", "eschatology"]

    var body: some View {
        TryIt(instructions: "Two words below are underlined because the Mac doesn’t know them. Type one of them into the box and click Add. Its underline goes away.") {
            Text(underlinedSentence)
                .font(.title3)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            HStack {
                TextField("Type a word, like eschatology", text: $newWords)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add)
                    .disabled(Library.dictionaryWords(in: newWords).isEmpty)
            }
            if let note {
                Text(note)
                    .foregroundStyle(.secondary)
            }
            if !words.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Practice dictionary")
                        .font(.headline)
                    ForEach(words, id: \.self) { word in
                        HStack {
                            Text(word)
                            Spacer()
                            Button("Remove \(word)", systemImage: "minus.circle") {
                                words.removeAll { $0 == word }
                                note = nil
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Remove from the practice dictionary")
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            }
        }
    }

    private var underlinedSentence: AttributedString {
        var text = AttributedString(sentence)
        for word in unusual where !words.contains(word.lowercased()) {
            if let range = text.range(of: word) {
                text[range].swiftUI.underlineStyle = Text.LineStyle(pattern: .solid, color: .red)
            }
        }
        return text
    }

    private func add() {
        // The same splitting the real dictionary uses, so pasted lists behave the same.
        let new = Library.dictionaryWords(in: newWords).filter { !words.contains($0) }
        let unique = Array(Set(new)).sorted()
        words = (words + unique).sorted()
        note = unique.isEmpty ? "Those words are already in the practice dictionary." : "Added \(unique.count) \(unique.count == 1 ? "word" : "words")."
        newWords = ""
    }
}

// MARK: - Names and Pronunciations

struct NamesHelp: View {
    var body: some View {
        HelpPage(
            topic: .names,
            summary: "When the voice says a name or word wrong, you can write how it should sound. From then on it is said your way everywhere."
        ) {
            HelpSection(title: "Fixing a word the voice says wrong") {
                HelpPoint("person.wave.2", "In the Library, click **Names…**. Or, in a reading, right-click the word and choose **Change How “word” Is Said…**.")
                HelpPoint("character.cursor.ibeam", "Type the word, then write how it sounds in the **Sounds like** box, using ordinary letters with a space between the parts. For example, write Siobhan as “shiv awn”. You don’t need any special symbols.")
                HelpPoint("play.circle", "Click **Hear Now** to hear how the voice says the word now. Click **Hear It** to hear it said your new way.")
                HelpPoint("checkmark.circle", "When it sounds right, click **Save**. If it doesn’t, change the spelling and click **Hear It** again. Try a few spellings until it sounds right. **Clear** empties the boxes to start over.")
            }
            HelpTip("**Save** only works after you have listened with **Hear It**, so you always hear a new way before it is kept. If you change the spelling, listen again before saving.")
            HelpSection(title: "Where it is used") {
                HelpText("A saved word is said your way in every reading, when you click **Listen**, and in every audiobook you make. It matches whole words only and ignores capital letters, so “Siobhan” and “SIOBHAN” are both changed, and so is “Siobhan’s”.")
                HelpText("Each entry is one word. For a two-word name, add each word on its own.")
                HelpText("If you change a word after making an audiobook, create it again to hear the change. With **Keep saved speech after an audiobook is finished** turned on in Settings, only the parts with that word are spoken again.")
            }
            HelpSection(title: "Changing or removing a saved word") {
                HelpText("Saved words are listed below the boxes. Click **Hear** to listen to one, **Change** to adjust it, or the minus button to remove it so the voice goes back to saying it on its own. Click **Done** to close the window.")
            }
            NamesTryIt()
            HStack(spacing: 16) {
                HelpLink(.voice)
                HelpLink(.dictionary)
            }
        }
    }
}

/// A working copy of the word and sounds-like boxes. It plays the word both ways but never saves.
private struct NamesTryIt: View {
    @Environment(Library.self) private var library
    @Environment(SpeechPreview.self) private var preview
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice

    @State private var word = "Siobhan"
    @State private var soundsLike = "shiv awn"
    @State private var working = false
    @State private var error: String?
    /// Whether one of these buttons played, so a problem from elsewhere isn't shown here.
    @State private var played = false

    private var trimmedWord: String { word.trimmingCharacters(in: .whitespaces) }
    private var trimmedSoundsLike: String { soundsLike.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        TryIt(instructions: "Click Hear Now to hear how the voice says “Siobhan” on its own. Then click Hear It to hear it said like “shiv awn”. Change the words and listen again as often as you like.") {
            HStack {
                TextField("Word, like Siobhan", text: $word)
                    .textFieldStyle(.roundedBorder)
                PracticeHearButton(title: "Hear Now", key: "help-names-current", busy: false, action: hearCurrent)
                    .disabled(!Pronunciation.isWord(trimmedWord))
                    .help("Hear how the voice says it now")
            }
            HStack {
                TextField("Sounds like, like shiv awn", text: $soundsLike)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(hearNew)
                PracticeHearButton(title: "Hear It", key: "help-names-new", busy: working, action: hearNew)
                    .disabled(!Pronunciation.isWord(trimmedWord) || trimmedSoundsLike.isEmpty || working)
                    .help("Hear the word said this new way")
            }
            if !word.isEmpty && !Pronunciation.isWord(trimmedWord) {
                Text("Type one word, without spaces or numbers.")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let message = error ?? (played ? preview.error : nil) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            Text("Nothing is saved here. To keep a new way of saying a word, click **Names…** in the Library.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func hearCurrent() {
        error = nil
        played = true
        var lexicon = library.lexicon
        lexicon[Pronunciation.key(trimmedWord)] = nil
        preview.play(trimmedWord, voice: Speech.voice(savedVoice), lexicon: lexicon, key: "help-names-current")
    }

    private func hearNew() {
        let word = trimmedWord, spelling = trimmedSoundsLike
        guard Pronunciation.isWord(word), !spelling.isEmpty else { return }
        error = nil
        played = true
        preview.stop()
        working = true
        Task {
            defer { working = false }
            do {
                let phonemes = try await preview.phonemes(soundingLike: spelling)
                var lexicon = library.lexicon
                lexicon[Pronunciation.key(word)] = phonemes
                preview.play(word, voice: Speech.voice(savedVoice), lexicon: lexicon, key: "help-names-new")
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "That spelling couldn’t be heard. Try again."
            }
        }
    }
}

// MARK: - Finding Text

struct FindingHelp: View {
    var body: some View {
        HelpPage(
            topic: .finding,
            summary: "While reviewing a reading, you can find every place a word or phrase appears in its text."
        ) {
            HelpSection(title: "Opening the find bar") {
                HelpText("Press ⌘F or click the magnifying glass in the toolbar at the top of the window. A bar opens above the text. Type what you are looking for.")
                HelpText("Every match is shaded yellow, and the bar says how many were found. Press Return to go to the first one. The match you are on is shaded brighter, and the bar shows where you are, such as “3 of 12”.")
            }
            HelpSection(title: "Moving between matches") {
                HelpPoint("arrow.down.circle", "**Next match:** press Return, press ⌘G, or click the down arrow.")
                HelpPoint("arrow.up.circle", "**Previous match:** press Shift-Return, press Shift-⌘G, or click the up arrow.")
                HelpPoint("xmark.circle", "**Close the bar:** click **Done**, or press Escape.")
                HelpText("After the last match it goes back to the first. The PDF follows along: a single word is outlined on the page, and for a phrase, the paragraph is outlined.")
            }
            HelpSection(title: "What it finds") {
                HelpText("Capital letters and accents don’t matter: “cafe” finds “Café” too. It also finds parts of longer words, so “art” finds “earth”.")
                HelpText("Text that is left out of the audiobook, such as footnotes, is searched too. When the match you are on is left out, the bar adds “left out”.")
            }
            HelpSection(title: "Finding a word from the PDF") {
                HelpText("Click a word on the PDF. The app selects its paragraph, outlines the word on the PDF and shades the same word in the text, so you can see exactly where it is.")
            }
            HelpTip("If the bar says “Not found”, check the spelling, or try a shorter part of the word.")
            FindingTryIt()
            HStack(spacing: 16) {
                HelpLink(.review)
                HelpLink(.keyboard)
            }
        }
    }
}

/// A working find bar over two practice paragraphs, one of them left out, using the same
/// search as Review.
private struct FindingTryIt: View {
    @State private var query = "cafe"
    @State private var index: Int?

    private static let blocks = [
        Block(
            page: 0, bounds: .zero, fontSize: 11,
            text: "Every morning the café filled with students. Some came for the coffee and some came to read. By noon the Café was quiet again.",
            kind: .paragraph),
        Block(
            page: 0, bounds: .zero, fontSize: 9, text: "1. The cafe closed in 1998.", kind: .paragraph,
            removal: .footnote),
    ]

    private var matches: [Find.Match] { Find.matches(of: query, in: Self.blocks) }

    var body: some View {
        TryIt(instructions: "Press Return or click the arrows to go from one match to the next. Try searching for other words, like “came” or “noon”.") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Find in the text", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if NSEvent.modifierFlags.contains(.shift) { move(by: -1) } else { move(by: 1) }
                    }
                Text(status)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Button { move(by: -1) } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(matches.isEmpty)
                    .help("Previous match (⇧⌘G)")
                Button { move(by: 1) } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut("g")
                    .disabled(matches.isEmpty)
                    .help("Next match (⌘G)")
            }
            .onChange(of: query) { index = nil }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.blocks) { block in
                    VStack(alignment: .leading, spacing: 2) {
                        if let reason = block.removalReason {
                            Text("Left out: \(reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(shaded(block))
                            .font(block.isRemoved ? .callout : .body)
                            .foregroundStyle(block.isRemoved ? .tertiary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background))
        }
    }

    /// The same wording as the find bar in Review.
    private var status: String {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        guard !matches.isEmpty else { return "Not found" }
        guard let index, matches.indices.contains(index) else {
            return matches.count == 1 ? "1 found" : "\(matches.count) found"
        }
        let leftOut = Self.blocks.first { $0.id == matches[index].blockID }?.isRemoved ?? false
        return "\(index + 1) of \(matches.count)" + (leftOut ? " · left out" : "")
    }

    private func move(by step: Int) {
        let count = matches.count
        guard count > 0 else {
            index = nil
            return
        }
        let next = (index ?? (step > 0 ? -1 : 0)) + step
        index = (next % count + count) % count
    }

    private func shaded(_ block: Block) -> AttributedString {
        var text = AttributedString(block.currentText)
        let all = matches
        for (position, match) in all.enumerated() where match.blockID == block.id {
            guard let range = Range(match.range, in: text) else { continue }
            if position == index {
                // Black stays readable on the bright yellow in dark mode too, as in Review.
                text[range].swiftUI.backgroundColor = Color(nsColor: .findHighlightColor)
                text[range].swiftUI.foregroundColor = .black
            } else {
                text[range].swiftUI.backgroundColor = .yellow.opacity(0.3)
            }
        }
        return text
    }
}

// MARK: - Voice and Listening

struct VoiceHelp: View {
    var body: some View {
        HelpPage(
            topic: .voice,
            summary: "Choose the voice that reads your audiobooks, and listen to any paragraph before you make one."
        ) {
            HelpSection(title: "Choosing a voice") {
                HelpText("Voices are chosen on the **Create Audiobook** screen. In the **Voice** box there are four voices: Heart and Bella are women’s voices, and Michael and Fenrir are men’s voices.")
                HelpPoint("play.circle", "Click **Listen** next to a voice to hear it read the start of your reading. Click **Stop** to end it early.")
                HelpPoint("largecircle.fill.circle", "Click a voice’s name to choose it. The filled circle shows the voice in use.")
                HelpText("The same voice is used for all your readings, until you choose another.")
            }
            HelpSection(title: "Changing the voice later") {
                HelpText("An audiobook keeps the voice it was made with. If you choose a different voice afterwards, the Create Audiobook screen shows an orange note saying the reading or its voice changed. Click **Create Audiobook** again to make it in the new voice.")
            }
            HelpSection(title: "Listening to a paragraph") {
                HelpText("In Review, click a paragraph to select it, then click **Listen** below it. It is read in the chosen voice, with your saved names said your way, just as it will sound in the audiobook. Click **Stop** to end it.")
                HelpText("Parts that are left out of the audiobook have no Listen button, because they won’t be read.")
            }
            HelpTip("The first time you click Listen after opening the app, it takes a few seconds while the voice gets ready. After that it starts quickly.")
            HelpText("The voices are downloaded the very first time they are used, which needs an internet connection. After that they work without the internet.")
            VoiceTryIt()
            HStack(spacing: 16) {
                HelpLink(.names)
                HelpLink(.creating)
            }
        }
    }
}

/// Every voice with a sample to hear. Shows the chosen voice but never changes it.
private struct VoiceTryIt: View {
    @Environment(Library.self) private var library
    @Environment(SpeechPreview.self) private var preview
    // Read only: the voice is chosen on the Create Audiobook screen.
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice

    private let sample = "Hello. This is how your readings sound in this voice."

    var body: some View {
        TryIt(instructions: "Click Listen to hear each voice. To choose one, go to the Create Audiobook screen and click its name there.") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Speech.voices) { voice in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(voice.name)
                                if voice.id == Speech.voice(savedVoice) {
                                    Label("Chosen", systemImage: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text(voice.about)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        PracticeHearButton(title: "Listen", key: "help-voice-\(voice.id)", busy: false) {
                            preview.play(sample, voice: voice.id, lexicon: library.lexicon, key: "help-voice-\(voice.id)")
                        }
                        .frame(minWidth: 90)
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            if let error = preview.error, preview.state == .idle {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}

// MARK: - Shared

/// A play button for a practice box: shows a spinner while the voice gets ready, Stop while
/// playing, and stops when clicked again.
private struct PracticeHearButton: View {
    @Environment(SpeechPreview.self) private var preview
    let title: String
    let key: String
    /// Work done before playing starts, such as turning a spelling into sounds.
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button {
            if preview.isActive(key) { preview.stop() } else { action() }
        } label: {
            if busy || preview.state == .preparing(key: key) {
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
    }
}
