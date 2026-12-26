import AppKit
import SwiftUI

/// How large the text of a reading is shown in Review.
enum TextSize {
    static let key = "textSize"
    static let choices: [(name: String, scale: Double)] = [
        ("Small", 0.9), ("Standard", 1), ("Large", 1.2), ("Larger", 1.45), ("Largest", 1.75),
    ]

    static func scaled(_ font: NSFont, by scale: Double) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: font.pointSize * scale) ?? font
    }
}

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Storage", systemImage: "internaldrive") { StorageSettings() }
        }
        .frame(width: 560, height: 720)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage(TextSize.key) private var textSize = 1.0
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice
    @AppStorage(SoundQuality.key) private var savedQuality = SoundQuality.standard.rawValue

    var body: some View {
        Form {
            Section("Text size") {
                Picker("Reading text", selection: $textSize) {
                    ForEach(TextSize.choices, id: \.scale) { choice in
                        Text(choice.name).tag(choice.scale)
                    }
                }
                .pickerStyle(.segmented)
                Text("In the beginning was the Word, and the Word was with God.")
                    .font(.system(size: NSFont.preferredFont(forTextStyle: .body).pointSize * textSize))
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                Text("Changes the text beside the PDF in Review. To zoom the PDF, use the buttons below it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Sound quality") {
                Picker("Audiobook files", selection: $savedQuality) {
                    ForEach(SoundQuality.allCases, id: \.self) { quality in
                        Text("\(quality.name) · about \(quality.megabytesPerHour) MB an hour").tag(quality.rawValue)
                    }
                }
                Text("Smaller files sound a little duller. Medium sounds clear for speech. Changing this makes an existing audiobook out of date; creating it again takes only seconds.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Voice") {
                Picker("Voice", selection: $savedVoice) {
                    ForEach(Speech.voices, id: \.id) { voice in
                        VStack(alignment: .leading) {
                            Text(voice.name)
                            Text(voice.about).font(.callout).foregroundStyle(.secondary)
                        }
                        .tag(voice.id)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text("Used for every reading. You can listen to each voice on the Create Audiobook screen. Audiobooks made before a change keep their old voice until you create them again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // A voice no longer offered would leave no choice selected.
            savedVoice = Speech.voice(savedVoice)
        }
    }
}

// MARK: - Storage

private struct StorageSettings: View {
    @Environment(Library.self) private var library
    @AppStorage(AudiobookJob.keepsSpeechKey) private var keepsSpeech = true

    @State private var sizes: Sizes?
    @State private var confirmingDeleteAll = false

    struct Sizes: Equatable {
        var readings: Int64
        var models: Int64
        /// Saved speech for each reading that has any.
        var speech: [UUID: Int64]
        var totalSpeech: Int64 { speech.values.reduce(0, +) }
    }

    var body: some View {
        Form {
            Section {
                row(
                    "Readings and audiobooks", systemImage: "books.vertical",
                    about: "Your PDFs, the changes you made and finished audiobooks.",
                    size: sizes.map { $0.readings - $0.totalSpeech }
                ) {
                    Button("Show in Finder") { NSWorkspace.shared.open(library.folder) }
                }
                row(
                    "Voice files", systemImage: "waveform",
                    about: "Needed to read aloud. They were downloaded once and work without the internet.",
                    size: sizes?.models
                ) {
                    Button("Show in Finder") { NSWorkspace.shared.open(Speech.modelsFolder) }
                }
            }

            Section {
                row(
                    "Saved speech", systemImage: "square.stack.3d.up",
                    about: "Parts of audiobooks already spoken. A stopped audiobook continues from them, and a finished one, or some of its chapters, can be made again in seconds. Safe to delete: anything deleted is simply spoken again when needed.",
                    size: sizes?.totalSpeech
                ) {
                    Button("Delete All…", role: .destructive) { confirmingDeleteAll = true }
                        .disabled((sizes?.totalSpeech ?? 0) == 0)
                }
                ForEach(speechReadings, id: \.id) { reading in
                    HStack {
                        Text(reading.title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(formatted(sizes?.speech[reading.id]))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if library.creatingAudiobook == reading.id {
                            Text("Being made")
                                .foregroundStyle(.secondary)
                        } else {
                            Button("Delete \(reading.title)", systemImage: "trash") { delete([reading.id]) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help("Delete this reading’s saved speech")
                        }
                    }
                    .padding(.leading, 30)
                }
                Toggle(isOn: $keepsSpeech) {
                    Text("Keep saved speech after an audiobook is finished")
                    Text("Making an audiobook again, or making just some chapters, then only speaks what changed. Turn off to save space.")
                }
            }
        }
        .formStyle(.grouped)
        .task(id: library.savedSpeechChanges) { await measure() }
        .confirmationDialog(
            "Delete all saved speech?", isPresented: $confirmingDeleteAll
        ) {
            Button("Delete All Saved Speech", role: .destructive) {
                delete(speechReadings.map(\.id).filter { $0 != library.creatingAudiobook })
            }
        } message: {
            Text("Your readings and finished audiobooks are not affected. An audiobook that was stopped part way will start again from the beginning.")
        }
    }

    private var speechReadings: [Reading] {
        library.readings.filter { (sizes?.speech[$0.id] ?? 0) > 0 }
    }

    private func row(
        _ title: String, systemImage: String, about: String, size: Int64?,
        @ViewBuilder actions: () -> some View
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text(formatted(size))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text(about)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack { actions() }
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 4)
    }

    private func formatted(_ size: Int64?) -> String {
        guard let size else { return "Measuring…" }
        return size == 0 ? "None" : size.formatted(.byteCount(style: .file))
    }

    private func delete(_ ids: [UUID]) {
        for id in ids { library.deleteSavedSpeech(for: id) }
    }

    private func measure() async {
        let readingsFolder = library.folder
        let ids = library.readings.map(\.id)
        let audioFolders = ids.map { ($0, library.audioFolder(for: $0)) }
        let models = Speech.modelsFolder
        sizes = await Task.detached {
            var speech: [UUID: Int64] = [:]
            for (id, folder) in audioFolders {
                let size = Self.size(of: folder)
                if size > 0 { speech[id] = size }
            }
            return Sizes(readings: Self.size(of: readingsFolder), models: Self.size(of: models), speech: speech)
        }.value
    }

    nonisolated static func size(of folder: URL) -> Int64 {
        guard
            let files = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
        else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }
}
