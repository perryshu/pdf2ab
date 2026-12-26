import AppKit
import SwiftUI

/// Making one audiobook: start, progress, stopping, and continuing where it left off.
@MainActor @Observable final class AudiobookJob {
    enum Stage: Equatable {
        case ready
        case speaking
        case saving
        case finished
        case failed(String)
        /// Pieces of text that could not be spoken, even after a second try.
        case unspoken([String])
    }

    private(set) var stage = Stage.ready
    private(set) var progress: AudiobookMaker.Progress?
    private var task: Task<Void, Never>?

    var isRunning: Bool { stage == .speaking || stage == .saving }

    /// Settings: keep saved speech after finishing, so making the audiobook again is quick.
    static let keepsSpeechKey = "keepsSavedSpeech"

    func start(
        _ plan: AudiobookPlan, keeping: [String], cache: ChunkCache, to url: URL, quality: SoundQuality,
        onFinished: @escaping @MainActor () -> Void
    ) {
        guard !isRunning else { return }
        guard !plan.texts.isEmpty else {
            stage = .failed("There is nothing to read aloud. Go back to Review and restore some text, then try again.")
            return
        }
        stage = .speaking
        progress = nil
        task = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Creating an audiobook")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let unspoken = try await AudiobookMaker.speak(
                    plan, keeping: keeping, speech: Speech(voice: cache.voice, lexicon: cache.lexicon), cache: cache
                ) {
                    [weak self] progress in
                    await self?.report(progress)
                }
                guard unspoken.isEmpty else {
                    stage = .unspoken(unspoken)
                    return
                }
                stage = .saving
                try await AudiobookMaker.write(plan, cache: cache, to: url, quality: quality)
                // The finished file is a fraction of the size of the saved speech, which is
                // only needed to continue an unfinished audiobook or to remake it quickly.
                if !(UserDefaults.standard.object(forKey: Self.keepsSpeechKey) as? Bool ?? true) {
                    try? FileManager.default.removeItem(at: cache.folder)
                }
                onFinished()
                stage = .finished
            } catch {
                stage = Task.isCancelled || error is CancellationError ? .ready : .failed(error.localizedDescription)
            }
        }
    }

    /// Stops after the current piece. Everything already spoken is kept for next time.
    func stop() {
        task?.cancel()
        task = nil
    }

    private func report(_ progress: AudiobookMaker.Progress) {
        self.progress = progress
    }
}

struct ExportView: View {
    @Environment(Library.self) private var library
    @Environment(\.undoManager) private var undoManager
    @Environment(SpeechPreview.self) private var preview
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice
    @AppStorage(SoundQuality.key) private var savedQuality = SoundQuality.standard.rawValue
    let readingID: UUID
    var onClose: () -> Void

    @State private var job = AudiobookJob()
    /// Pieces already spoken by an earlier, stopped run.
    @State private var alreadySpoken = 0
    @State private var confirmingLeave = false
    /// Shows the choices again after an audiobook is finished.
    @State private var choosing = false
    @State private var renaming: Reading.ChapterMark?
    @State private var newName = ""

    var body: some View {
        if let reading = library.reading(readingID) {
            let plan = AudiobookPlan(reading: reading)
            let cache = ChunkCache(
                folder: library.audioFolder(for: readingID), voice: Speech.voice(savedVoice), lexicon: library.lexicon)
            let signature = plan.signature(
                voice: cache.voice, pronunciations: Pronunciation.used(in: plan.texts.joined(separator: "\n"), from: cache.lexicon),
                quality: SoundQuality(saved: savedQuality))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content(reading: reading, plan: plan, cache: cache, signature: signature)
                }
                .padding(32)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(reading.title)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        if job.isRunning { confirmingLeave = true } else { onClose() }
                    } label: {
                        Label("Review", systemImage: "chevron.left")
                    }
                    .help("Back to the text")
                }
            }
            .alert(
                "Rename Chapter",
                isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                presenting: renaming
            ) { mark in
                TextField("Chapter name", text: $newName)
                Button("Rename") {
                    library.undoable(readingID, "Rename Chapter", with: undoManager) {
                        library.update(readingID) { $0.renameChapter(newName, block: mark.blockID) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The name shows in the audiobook player. What is read aloud does not change.")
            }
            .confirmationDialog("Stop creating the audiobook?", isPresented: $confirmingLeave) {
                Button("Stop and Go Back") {
                    job.stop()
                    onClose()
                }
                Button("Keep Going", role: .cancel) {}
            } message: {
                Text("What is done so far is kept, so you can continue later.")
            }
            .task(id: "\(signature)\n\(library.savedSpeechChanges)") {
                let texts = plan.texts
                alreadySpoken = await Task.detached { texts.count { cache.contains($0) } }.value
            }
            .onChange(of: job.isRunning) {
                library.creatingAudiobook = job.isRunning ? readingID : nil
            }
            .onChange(of: job.stage) {
                if job.stage == .ready || job.stage == .finished {
                    alreadySpoken = plan.texts.count { cache.contains($0) }
                }
            }
            .onDisappear {
                job.stop()
                library.creatingAudiobook = nil
                preview.stop()
            }
        }
    }

    @ViewBuilder
    private func content(reading: Reading, plan: AudiobookPlan, cache: ChunkCache, signature: String) -> some View {
        let whole = isWhole(plan, reading)
        let existing = library.audiobookURL(for: readingID, whole: whole)
        let isCurrent = existing != nil && (whole ? reading.audiobookSignature : reading.partAudiobookSignature) == signature
        switch job.stage {
        case .speaking, .saving:
            working(reading)
        case .finished:
            if let existing, !choosing {
                finished(existing, other: library.audiobookURL(for: readingID, whole: !whole))
            } else {
                ready(reading: reading, plan: plan, outdated: false, cache: cache, signature: signature)
            }
        case .failed(let message):
            problem(title: "The audiobook couldn’t be made", message: message)
            startButton("Try Again", plan: plan, cache: cache, signature: signature)
        case .unspoken(let texts):
            unspoken(texts, plan: plan, cache: cache, signature: signature)
        case .ready:
            if let existing, isCurrent, !choosing {
                finished(existing, other: library.audiobookURL(for: readingID, whole: !whole))
            } else {
                ready(reading: reading, plan: plan, outdated: whole && existing != nil && !isCurrent, cache: cache, signature: signature)
            }
        }
    }

    // MARK: - Stages

    private func ready(
        reading: Reading, plan: AudiobookPlan, outdated: Bool, cache: ChunkCache, signature: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Create Audiobook")
                .font(.largeTitle.bold())
            if outdated {
                Label(
                    "This reading, its voice or the sound quality changed after its audiobook was made. Create it again to hear the changes.",
                    systemImage: "exclamationmark.circle"
                )
                .foregroundStyle(.orange)
            }
            Text(plan.texts.isEmpty ? "Choose at least one chapter." : listeningTime(plan))
                .font(.title3)
            chapterList(reading: reading, plan: plan)
            voiceList(reading)
            if !isWhole(plan, reading), let earlier = library.audiobookURL(for: readingID, whole: false),
                earlier.lastPathComponent != library.newAudiobookURL(for: readingID, named: fileName(plan)).lastPathComponent
            {
                Label(
                    "This replaces the earlier audiobook of some chapters, “\(earlier.deletingPathExtension().lastPathComponent)”. The audiobook of the whole reading is kept.",
                    systemImage: "info.circle")
            }
            if alreadySpoken > 0, alreadySpoken < plan.texts.count {
                Label(
                    "\(alreadySpoken) of \(plan.texts.count) parts were made before, so it will continue from there.",
                    systemImage: "arrow.clockwise")
            } else if !plan.texts.isEmpty, alreadySpoken == plan.texts.count {
                Label("Everything is already spoken, so this only takes a few seconds.", systemImage: "bolt")
            }
            startButton(
                alreadySpoken > 0 && alreadySpoken < plan.texts.count ? "Continue Creating Audiobook" : "Create Audiobook",
                plan: plan, cache: cache, signature: signature)
            Text("Your Mac stays awake until it is done. You can stop at any time and continue later, even after quitting.")
                .foregroundStyle(.secondary)
        }
    }

    private func chapterList(reading: Reading, plan: AudiobookPlan) -> some View {
        let marks = reading.chapterMarks
        let included = Set(plan.chapters.map(\.id))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(marks.count == 1 ? "1 chapter" : "Chapters: \(included.count) of \(marks.count) included")
                    .font(.headline)
                Spacer()
                if marks.count > 1, included.count < marks.count {
                    Button("Include All") {
                        library.undoable(readingID, "Include All", with: undoManager) {
                            library.update(readingID) { $0.excludedChapters = nil }
                        }
                    }
                    .controlSize(.small)
                }
            }
            ForEach(Array(marks.enumerated()), id: \.element.blockID) { index, mark in
                HStack(spacing: 8) {
                    if marks.count > 1 {
                        Toggle(
                            isOn: Binding(
                                get: { included.contains(mark.blockID) },
                                set: { value in
                                    library.undoable(
                                        readingID, value ? "Include Chapter" : "Leave Out Chapter", with: undoManager
                                    ) {
                                        library.update(readingID) { $0.setChapter(mark.blockID, included: value) }
                                    }
                                })
                        ) {
                            Text("\(index + 1). \(mark.title)")
                                .lineLimit(1)
                        }
                        .toggleStyle(.checkbox)
                    } else {
                        Text(mark.title)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Rename", systemImage: "pencil") {
                        newName = mark.title
                        renaming = mark
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Rename this chapter")
                }
            }
            Text(
                marks.first?.fromPages == true
                    ? "This reading has no headings, so a chapter starts every few pages. To choose your own, go back to Review, select where a chapter should start, and choose Start Chapter Here."
                    : "Chapters start at headings. To change them, go back to Review and select a block."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    private func voiceList(_ reading: Reading) -> some View {
        let chosen = Speech.voice(savedVoice)
        let sample = sampleText(reading)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Voice")
                .font(.headline)
            ForEach(Speech.voices) { voice in
                HStack(spacing: 10) {
                    Button {
                        savedVoice = voice.id
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: voice.id == chosen ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(voice.id == chosen ? Color.accentColor : .secondary)
                                .imageScale(.large)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(voice.name)
                                Text(voice.about)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(voice.id == chosen ? .isSelected : [])
                    listenButton(sample, voice: voice.id, key: "voice-\(voice.id)")
                }
                .padding(.vertical, 2)
            }
            if let error = preview.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("Listen reads the start of this reading. Click a voice to choose it.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    private func listenButton(_ text: String, voice: String, key: String) -> some View {
        Button {
            if preview.isActive(key) {
                preview.stop()
            } else {
                preview.play(text, voice: voice, lexicon: library.lexicon, key: key)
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
                Label("Listen", systemImage: "play.fill")
            }
        }
        .frame(minWidth: 90)
    }

    /// The first sentences of the reading's first paragraph: enough to judge a voice.
    private func sampleText(_ reading: Reading) -> String {
        let spoken = reading.spokenBlocks
        let text = (spoken.first { $0.block.kind == .paragraph } ?? spoken.first)?.text ?? reading.title
        var sample = ""
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, stop in
            guard let sentence else { return }
            if !sample.isEmpty && sample.count + sentence.count > 240 {
                stop = true
                return
            }
            sample += sentence
        }
        return sample.isEmpty ? String(text.prefix(240)) : sample
    }

    private func working(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Creating “\(reading.title)”")
                .font(.title2.bold())
            if job.stage == .saving {
                ProgressView()
                    .progressViewStyle(.linear)
                Text("Saving the audiobook…")
                    .foregroundStyle(.secondary)
            } else if let progress = job.progress, progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                Text("Part \(min(progress.done + 1, progress.total)) of \(progress.total)")
                Text(timeLeft(progress))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                Text("Getting the voice ready…")
                    .foregroundStyle(.secondary)
            }
            Button("Stop") { job.stop() }
                .controlSize(.large)
            Text("What is done so far is kept, so you can continue later.")
                .foregroundStyle(.secondary)
        }
    }

    private func finished(_ url: URL, other: URL?) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Your audiobook is ready", systemImage: "checkmark.circle.fill")
                .font(.largeTitle.bold())
                .foregroundStyle(.green)
            Text(url.lastPathComponent)
                .font(.title3)
            HStack(spacing: 12) {
                ShareLink(item: url) {
                    Label("Share or AirDrop…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            .controlSize(.extraLarge)
            Text("To listen on an iPhone, choose AirDrop, then open the file in BookPlayer.")
                .foregroundStyle(.secondary)
            Button("Choose Different Chapters…") { choosing = true }
                .buttonStyle(.link)
            if let other {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Also kept")
                        .font(.headline)
                    HStack {
                        Text(other.lastPathComponent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        ShareLink(item: other) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Button("Show in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([other])
                        }
                    }
                }
            }
        }
    }

    private func unspoken(_ texts: [String], plan: AudiobookPlan, cache: ChunkCache, signature: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            problem(
                title: texts.count == 1 ? "1 part couldn’t be read aloud" : "\(texts.count) parts couldn’t be read aloud",
                message: "Everything else is saved. Try again, or go back to Review and change or remove "
                    + (texts.count == 1 ? "this part." : "these parts."))
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(texts.prefix(10).enumerated()), id: \.offset) { _, text in
                    Text("“\(text.prefix(160))\(text.count > 160 ? "…" : "")”")
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
                }
                if texts.count > 10 {
                    Text("and \(texts.count - 10) more")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                startButton("Try Again", plan: plan, cache: cache, signature: signature)
                Button("Back to Review", action: onClose)
                    .controlSize(.extraLarge)
            }
        }
    }

    private func problem(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.title2.bold())
                .foregroundStyle(.orange)
            Text(message)
        }
    }

    private func startButton(_ title: String, plan: AudiobookPlan, cache: ChunkCache, signature: String) -> some View {
        Button(title) {
            let url = library.newAudiobookURL(for: readingID, named: fileName(plan))
            let whole = library.reading(readingID).map { isWhole(plan, $0) } ?? true
            choosing = false
            // Making the audiobook loads its own copy of the voice.
            preview.unload()
            // Speech for chapters left out this time is kept for the next audiobook.
            let everything = library.reading(readingID).map { AudiobookPlan(reading: $0, allChapters: true).texts } ?? []
            job.start(plan, keeping: everything, cache: cache, to: url, quality: SoundQuality(saved: savedQuality)) {
                library.recordAudiobook(readingID, at: url, signature: signature, whole: whole)
            }
        }
        .disabled(plan.texts.isEmpty)
        .buttonStyle(.borderedProminent)
        .controlSize(.extraLarge)
    }

    // MARK: - Wording

    private func isWhole(_ plan: AudiobookPlan, _ reading: Reading) -> Bool {
        plan.chapters.count == reading.chapterMarks.count || reading.chapterMarks.count <= 1
    }

    /// The reading's title, plus which chapters when only some are included.
    private func fileName(_ plan: AudiobookPlan) -> String {
        guard let reading = library.reading(readingID) else { return plan.title }
        let all = reading.chapterMarks.count
        if plan.chapters.count == all || all <= 1 { return plan.title }
        if plan.chapters.count == 1, let chapter = plan.chapters.first { return "\(plan.title) - \(chapter.title)" }
        return "\(plan.title) - \(plan.chapters.count) of \(all) chapters"
    }

    /// Kokoro reads at about 15 characters a second at normal speed.
    private func listeningTime(_ plan: AudiobookPlan) -> String {
        let speech = Double(plan.texts.reduce(0) { $0 + $1.count }) / 15
        let pauses = plan.chapters.flatMap(\.parts).reduce(0.0) { total, part in
            if case .pause(let seconds) = part { return total + seconds }
            return total
        }
        return "About \(duration(speech + pauses)) of listening"
    }

    private func timeLeft(_ progress: AudiobookMaker.Progress) -> String {
        guard let seconds = progress.secondsLeft else { return "Working out how long it will take…" }
        return seconds < 60 ? "Less than a minute left" : "About \(duration(seconds)) left"
    }

    private func duration(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        let hours = minutes / 60, rest = minutes % 60
        func unit(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
        if hours == 0 { return unit(minutes, "minute") }
        return rest == 0 ? unit(hours, "hour") : "\(unit(hours, "hour")) \(unit(rest, "minute"))"
    }
}
