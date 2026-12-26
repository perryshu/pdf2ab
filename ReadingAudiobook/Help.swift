import SwiftUI

/// The topics in the help window, in the order someone meets them while making an audiobook.
enum HelpTopic: String, CaseIterable, Identifiable, Hashable {
    case welcome, library, review, checks, fixingWords, dictionary, names, finding, chapters, voice, creating,
        sharing, settings, keyboard, problems

    var id: String { rawValue }

    var title: String {
        switch self {
        case .welcome: return "How It Works"
        case .library: return "Adding Readings"
        case .review: return "Reviewing the Text"
        case .checks: return "Things to Check"
        case .fixingWords: return "Fixing Words"
        case .dictionary: return "Dictionary"
        case .names: return "Names and Pronunciations"
        case .finding: return "Finding Text"
        case .chapters: return "Chapters"
        case .voice: return "Voice and Listening"
        case .creating: return "Creating the Audiobook"
        case .sharing: return "Listening on an iPhone"
        case .settings: return "Settings"
        case .keyboard: return "Keyboard Shortcuts"
        case .problems: return "If Something Goes Wrong"
        }
    }

    var symbol: String {
        switch self {
        case .welcome: return "sparkles"
        case .library: return "books.vertical"
        case .review: return "doc.text.magnifyingglass"
        case .checks: return "exclamationmark.triangle"
        case .fixingWords: return "character.cursor.ibeam"
        case .dictionary: return "character.book.closed"
        case .names: return "person.wave.2"
        case .finding: return "magnifyingglass"
        case .chapters: return "list.number"
        case .voice: return "waveform"
        case .creating: return "headphones"
        case .sharing: return "iphone"
        case .settings: return "gearshape"
        case .keyboard: return "keyboard"
        case .problems: return "lifepreserver"
        }
    }

    /// Sidebar groups, so the list reads as a short table of contents.
    static let sections: [(title: String, topics: [HelpTopic])] = [
        ("Start Here", [.welcome, .library]),
        ("Getting the Text Right", [.review, .checks, .fixingWords, .dictionary, .finding]),
        ("Making the Audiobook", [.names, .voice, .chapters, .creating, .sharing]),
        ("More", [.settings, .keyboard, .problems]),
    ]
}

/// Which help topic to show, so opening help from a screen starts at the topic for it.
@MainActor @Observable final class HelpCenter {
    var topic: HelpTopic = .welcome
}

struct HelpView: View {
    @Environment(HelpCenter.self) private var help

    var body: some View {
        @Bindable var help = help
        NavigationSplitView {
            List(selection: Binding<HelpTopic?>(get: { help.topic }, set: { if let topic = $0 { help.topic = topic } })) {
                ForEach(HelpTopic.sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.topics) { topic in
                            Label(topic.title, systemImage: topic.symbol)
                                .tag(topic)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            ScrollViewReader { proxy in
                ScrollView {
                    page(help.topic)
                        .id(help.topic)
                        .padding(32)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: help.topic) { proxy.scrollTo(help.topic, anchor: .top) }
            }
        }
        .frame(minWidth: 820, minHeight: 560)
    }

    @ViewBuilder
    private func page(_ topic: HelpTopic) -> some View {
        switch topic {
        case .welcome: WelcomeHelp()
        case .library: LibraryHelp()
        case .review: ReviewHelp()
        case .checks: ChecksHelp()
        case .fixingWords: FixingWordsHelp()
        case .dictionary: DictionaryHelp()
        case .names: NamesHelp()
        case .finding: FindingHelp()
        case .chapters: ChaptersHelp()
        case .voice: VoiceHelp()
        case .creating: CreatingHelp()
        case .sharing: SharingHelp()
        case .settings: SettingsHelp()
        case .keyboard: KeyboardHelp()
        case .problems: ProblemsHelp()
        }
    }
}

// MARK: - Building blocks for pages

/// A page: its title, a line saying what it is for, then sections.
struct HelpPage<Content: View>: View {
    let topic: HelpTopic
    let summary: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Label(topic.title, systemImage: topic.symbol)
                    .font(.largeTitle.bold())
                Text(summary)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
    }
}

struct HelpSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title2.bold())
            content
        }
    }
}

/// A paragraph of help text, sized to wrap.
struct HelpText: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One point in a list: a symbol, then text. Text may use **bold** for button names.
struct HelpPoint: View {
    let symbol: String
    let text: LocalizedStringKey

    init(_ symbol: String, _ text: LocalizedStringKey) {
        self.symbol = symbol
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A tip set apart from the text, for things that are easy to miss.
struct HelpTip: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "lightbulb")
                .foregroundStyle(.yellow)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.yellow.opacity(0.1)))
    }
}

/// A box with a small working copy of a feature, to practice on. Nothing done here changes
/// any reading, the dictionary or the names list.
struct TryIt<Content: View>: View {
    var title = "Try It"
    let instructions: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: "hand.tap")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
            Text(instructions)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content
            Text("Practice only. Nothing here changes your readings.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.3)))
    }
}

/// A key as it appears on the keyboard, such as ⌘F.
struct KeyCap: View {
    let keys: String

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.body.monospaced())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary))
    }
}

/// A link to another help topic.
struct HelpLink: View {
    @Environment(HelpCenter.self) private var help
    let topic: HelpTopic

    init(_ topic: HelpTopic) { self.topic = topic }

    var body: some View {
        Button {
            help.topic = topic
        } label: {
            Label("See \(topic.title)", systemImage: "arrow.right.circle")
        }
        .buttonStyle(.link)
    }
}

/// Reads a sentence aloud in the chosen voice, the same way Listen does in a reading.
struct HelpListenButton: View {
    @Environment(SpeechPreview.self) private var preview
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice
    let text: String
    var lexicon: [String: String] = [:]
    var title = "Listen"
    /// Names this button's playback, so only this one shows Stop.
    let key: String

    var body: some View {
        Button {
            if preview.isActive(key) {
                preview.stop()
            } else {
                preview.play(text, voice: Speech.voice(savedVoice), lexicon: lexicon, key: key)
            }
        } label: {
            if preview.state == .preparing(key: key) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Stop")
                }
            } else if preview.state == .playing(key: key) {
                Label("Stop", systemImage: "stop.fill")
            } else {
                Label(title, systemImage: "play.fill")
            }
        }
    }
}

// MARK: - Opening help

/// The gear beside the help button, for people who don't look in the app menu.
struct CornerSettingsButton: View {
    var body: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(.tertiary))
        }
        .buttonStyle(.plain)
        .help("Settings: text size, voice and storage")
        .accessibilityLabel("Settings")
    }
}

/// The round ? in the corner of every screen.
struct HelpButton: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(HelpCenter.self) private var help
    let topic: HelpTopic

    var body: some View {
        Button {
            help.topic = topic
            openWindow(id: "help")
        } label: {
            Image(systemName: "questionmark")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(.tertiary))
        }
        .buttonStyle(.plain)
        .help("How to use Reading Audiobook")
        .accessibilityLabel("Help")
    }
}

struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Reading Audiobook Help") {
                openWindow(id: "help")
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

// MARK: - How It Works

struct WelcomeHelp: View {
    var body: some View {
        HelpPage(
            topic: .welcome,
            summary: "Reading Audiobook turns a PDF reading into an audiobook you can listen to on an iPhone. Everything happens on this Mac. Your documents are never sent anywhere."
        ) {
            HelpSection(title: "The four steps") {
                HelpPoint("1.circle.fill", "**Add a PDF.** Click **Add PDFs…** or drag a PDF onto the window. The app reads the text, even from scanned pages.")
                HelpPoint("2.circle.fill", "**Check the text.** The reading opens beside its PDF. Page numbers, headers and footnotes are already left out, shown in gray. Fix anything the app got wrong.")
                HelpPoint("3.circle.fill", "**Create the audiobook.** Click **Create Audiobook**, choose a voice and the chapters, and start. You can stop at any time and continue later.")
                HelpPoint("4.circle.fill", "**Send it to your iPhone.** Click **Share or AirDrop…** and open it in BookPlayer.")
            }
            HelpSection(title: "What you will see") {
                HelpText("**The Library** lists your readings. Click one to open it. An orange note such as “12 things to check” means the app found places worth a look.")
                HelpText("**Review** shows the PDF on the left and the words that will be read aloud on the right. Click a paragraph on either side and the other side follows.")
                HelpText("**Create Audiobook** shows how long it will be, lets you choose a voice and chapters, and shows the progress while it is made.")
            }
            HelpTip("Every screen has a **?** button in the bottom-right corner. It opens this help at the topic for that screen.")
            TryIt(instructions: "Click Listen to hear the voice your audiobooks use. You can choose a different voice on the Create Audiobook screen.") {
                HelpListenButton(
                    text: "Welcome. This is how your readings will sound when they are turned into an audiobook.",
                    key: "help-welcome")
            }
            HStack(spacing: 16) {
                HelpLink(.library)
                HelpLink(.review)
            }
        }
    }
}

// MARK: - Settings

struct SettingsHelp: View {
    @AppStorage(TextSize.key) private var textSize = 1.0

    var body: some View {
        HelpPage(
            topic: .settings,
            summary: "Settings changes how big the text is, the sound quality, which voice reads, and how much space the app uses."
        ) {
            HelpSection(title: "Opening Settings") {
                HelpText("Click the gear button in the bottom-right corner of the window, beside **?**. You can also choose **Reading Audiobook > Settings…** in the menu bar, or press ⌘,.")
            }
            HelpSection(title: "General") {
                HelpPoint("textformat.size", "**Text size** makes the text beside the PDF in Review bigger or smaller. The PDF has its own zoom buttons below it.")
                HelpPoint("speaker.wave.2", "**Sound quality** sets how big audiobook files are. **Medium** sounds clear for speech and is the usual choice. **Low** makes the smallest files but sounds a little duller. After changing it, create an audiobook again to use the new quality; this takes only seconds.")
                HelpPoint("waveform", "**Voice** chooses who reads every reading. It is the same choice as on the Create Audiobook screen, where you can listen to each voice first.")
            }
            HelpSection(title: "Storage") {
                HelpText("Storage shows how much space the app uses, with **Show in Finder** to see the files.")
                HelpPoint("books.vertical", "**Readings and audiobooks** are your PDFs, your changes and the finished audiobooks.")
                HelpPoint("waveform", "**Voice files** are needed to read aloud. They are downloaded once.")
                HelpPoint("square.stack.3d.up", "**Saved speech** is the parts of an audiobook already spoken, kept so a stopped audiobook can continue and a finished one can be made again in seconds. Delete it for one reading with the trash button, or all at once with **Delete All…**. Nothing is lost: deleted speech is simply spoken again when needed.")
                HelpPoint("checkmark.square", "**Keep saved speech after an audiobook is finished** is on at first. Making an audiobook again, or making just some chapters, then only speaks what changed. Turn it off to save space; each audiobook is then spoken from the start every time.")
            }
            HelpTip("Saved speech for an audiobook that is being made right now can’t be deleted until it finishes or you stop it.")
            HelpSection(title: "Text size, right here") {
                HelpText("Pick a size to see how text in Review will look. This changes the real setting, the same as in Settings.")
                Picker("Text size", selection: $textSize) {
                    ForEach(TextSize.choices, id: \.scale) { choice in
                        Text(choice.name).tag(choice.scale)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("The Lord is my shepherd; I shall not want.")
                    .font(.system(size: NSFont.preferredFont(forTextStyle: .body).pointSize * textSize))
            }
        }
    }
}
