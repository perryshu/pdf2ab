import SwiftUI

// MARK: - Chapters

struct ChaptersHelp: View {
    var body: some View {
        HelpPage(
            topic: .chapters,
            summary: "Chapters let you skip around the audiobook in the player. The app makes them for you, and you can change them."
        ) {
            HelpSection(title: "Where chapters start") {
                HelpText("A new chapter starts at each heading in the reading. If the reading has no headings, a chapter starts every few pages instead, named after its pages, such as “Pages 1–5”.")
                HelpText("Everything before the first heading becomes a chapter named after the reading.")
            }
            HelpSection(title: "Changing chapters in Review") {
                HelpPoint("bookmark", "Click a paragraph, then click **Start Chapter Here** to begin a new chapter with it.")
                HelpPoint("bookmark.slash", "Click the first paragraph of a chapter, then click **Remove Chapter Break** to join it to the chapter before.")
                HelpPoint("pencil", "Click a chapter’s first paragraph, then click **Rename Chapter…** to give a chapter a better name. The name shows in the audiobook player. What is read aloud does not change.")
                HelpPoint("list.bullet", "Click **Chapters** at the top of the window to jump straight to any chapter.")
                HelpText("Each chapter’s first paragraph has a bookmark above it, such as “Chapter 2: Early Life”.")
            }
            HelpSection(title: "Choosing chapters for the audiobook") {
                HelpText("On the **Create Audiobook** screen, every chapter has a tick box. Untick a chapter to leave it out of the audiobook. **Include All** ticks them all again. The pencil button beside a chapter renames it.")
                HelpText("When only some chapters are included, the file name says which, such as “History of Rome - 3 of 8 chapters”. An audiobook of some chapters is kept apart from the one of the whole reading, so making one never replaces the other. Making a new one of some chapters replaces the earlier one of some chapters.")
            }
            HelpTip("Leaving a chapter out of the audiobook does not remove its text from the reading. Tick it again at any time to put it back.")
            ChaptersTryIt()
            HStack(spacing: 16) {
                HelpLink(.review)
                HelpLink(.creating)
            }
        }
    }
}

/// A small outline that works like Review and the chapter list on Create Audiobook.
private struct ChaptersTryIt: View {
    private struct Paragraph {
        let text: String
        let isHeading: Bool
    }

    private let paragraphs = [
        Paragraph(text: "The Garden in Spring", isHeading: true),
        Paragraph(text: "Most seeds can go into the ground once the frosts have passed.", isHeading: false),
        Paragraph(text: "Water them lightly every morning until the first leaves show.", isHeading: false),
        Paragraph(text: "The Garden in Summer", isHeading: true),
        Paragraph(text: "In hot weather, water in the evening so less of it dries up.", isHeading: false),
    ]

    /// Which paragraphs start a chapter. The first one always does.
    @State private var starts: Set<Int> = [0, 3]
    @State private var leftOut: Set<Int> = []
    @State private var selected: Int?

    private var chapters: [Int] { starts.union([0]).sorted() }

    var body: some View {
        TryIt(instructions: "Click a paragraph, then click Start Chapter Here or Remove Chapter Break. Watch the chapter list change, then untick a chapter to leave it out.") {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(paragraphs.indices, id: \.self) { index in
                        row(index)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chapterList
                    .frame(width: 230, alignment: .leading)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let paragraph = paragraphs[index]
        let number = chapters.firstIndex(of: index)
        return VStack(alignment: .leading, spacing: 4) {
            if let number {
                Label("Chapter \(number + 1): \(title(of: index))", systemImage: "bookmark.fill")
                    .font(.caption.bold())
                    .foregroundStyle(Color.accentColor)
            }
            Text(paragraph.text)
                .font(paragraph.isHeading ? .headline : .body)
                .fixedSize(horizontal: false, vertical: true)
            if selected == index {
                HStack {
                    if let number {
                        if number > 0 {
                            Button("Remove Chapter Break") {
                                starts.remove(index)
                                leftOut.remove(index)
                            }
                        }
                    } else {
                        Button("Start Chapter Here") { starts.insert(index) }
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected == index ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { selected = index }
    }

    private var chapterList: some View {
        let included = chapters.filter { !leftOut.contains($0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(chapters.count == 1 ? "1 chapter" : "Chapters: \(included.count) of \(chapters.count) included")
                .font(.headline)
            ForEach(Array(chapters.enumerated()), id: \.element) { number, start in
                if chapters.count > 1 {
                    Toggle(
                        isOn: Binding(
                            get: { !leftOut.contains(start) },
                            set: { include in
                                if include { leftOut.remove(start) } else { leftOut.insert(start) }
                            })
                    ) {
                        Text("\(number + 1). \(title(of: start))")
                            .lineLimit(1)
                    }
                    .toggleStyle(.checkbox)
                } else {
                    Text(title(of: start))
                        .lineLimit(1)
                }
            }
            if chapters.count > 1, included.count < chapters.count {
                Button("Include All") { leftOut = [] }
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    /// Like the real app: a heading names its chapter, and a paragraph lends its first words.
    private func title(of index: Int) -> String {
        let paragraph = paragraphs[index]
        if paragraph.isHeading { return paragraph.text }
        let words = paragraph.text.split(separator: " ")
        return words.count <= 4 ? paragraph.text : words.prefix(4).joined(separator: " ") + "…"
    }
}

// MARK: - Creating the Audiobook

struct CreatingHelp: View {
    var body: some View {
        HelpPage(
            topic: .creating,
            summary: "Click Create Audiobook at the top of Review to turn the reading into an audiobook file. You can stop at any time and pick up where you left off."
        ) {
            HelpSection(title: "Before you start") {
                HelpText("The **Create Audiobook** screen shows about how long the audiobook will take to listen to. Below that you can choose which chapters to include and which voice reads them. Click **Listen** beside a voice to hear it read the start of your reading.")
                HelpText("When you are ready, click **Create Audiobook**.")
            }
            HelpSection(title: "While it is being made") {
                HelpPoint("chart.bar.fill", "A bar shows the progress, with the part being made, such as “Part 12 of 140”, and about how much time is left.")
                HelpPoint("moon.zzz", "Your Mac stays awake until it is done, so you can leave it running.")
                HelpPoint("stop.circle", "Click **Stop** at any time. What is done so far is kept.")
                HelpText("Next time, the screen says how many parts were made before, such as “40 of 140 parts were made before”, and the button says **Continue Creating Audiobook**. It carries on from there, even after you quit the app or restart your Mac.")
                HelpText("If you change some of the text before you continue, only the parts you changed are made again.")
            }
            HelpSection(title: "If some parts couldn’t be read aloud") {
                HelpText("Now and then the voice can’t read a piece of text, even after trying twice. The screen then says, for example, “2 parts couldn’t be read aloud” and shows the text of each one. Everything else is saved.")
                HelpText("Click **Try Again**. If the same parts fail again, click **Back to Review** and change or remove them, for example a line of odd symbols. Then create the audiobook again.")
            }
            HelpSection(title: "When it is finished") {
                HelpText("You will see **Your audiobook is ready** with the file’s name. The file is an audiobook (.m4b) with a chapter marker at the start of each chapter, so a player can skip between them.")
                HelpText("Click **Share or AirDrop…** to send it to your iPhone, or **Show in Finder** to see the file. **Choose Different Chapters…** takes you back to the choices to make it again.")
                HelpText("If you change the reading, its names or the voice afterwards, the screen says “This reading or its voice changed after its audiobook was made.” Click **Create Audiobook** to make it again with your changes. Only the changed parts are spoken again, so it is quick. A new voice means every part is spoken again.")
            }
            HelpTip("A long reading can take a while to make. Let it run while you do something else, or click **Stop** and continue later. Nothing is lost.")
            CreatingTryIt()
            HStack(spacing: 16) {
                HelpLink(.chapters)
                HelpLink(.voice)
                HelpLink(.sharing)
            }
        }
    }
}

/// A pretend progress bar, to show how Stop and Continue work. Nothing is spoken or saved.
private struct CreatingTryIt: View {
    private let total = 10
    /// Pretend seconds of work each part takes, so the time left looks like the real screen.
    private let secondsPerPart = 12.0

    @State private var done = 0
    @State private var task: Task<Void, Never>?

    private var isRunning: Bool { task != nil }

    var body: some View {
        TryIt(instructions: "Click Start Practice, then Stop part way through. See how Continue picks up where it stopped.") {
            VStack(alignment: .leading, spacing: 10) {
                if isRunning {
                    ProgressView(value: Double(done), total: Double(total))
                    Text("Part \(min(done + 1, total)) of \(total)")
                    Text(timeLeft)
                        .foregroundStyle(.secondary)
                    Button("Stop") { stop() }
                } else if done == total {
                    Label("Your practice audiobook is ready", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                    Button("Start Over") {
                        done = 0
                        start()
                    }
                } else if done > 0 {
                    Label(
                        "\(done) of \(total) parts were made before, so it will continue from there.",
                        systemImage: "arrow.clockwise")
                    Button("Continue Creating Audiobook") { start() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Start Practice") { start() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .onDisappear { stop() }
    }

    private var timeLeft: String {
        let seconds = Double(total - done) * secondsPerPart
        if seconds < 60 { return "Less than a minute left" }
        let minutes = Int((seconds / 60).rounded())
        return minutes == 1 ? "About 1 minute left" : "About \(minutes) minutes left"
    }

    private func start() {
        guard task == nil else { return }
        task = Task {
            while done < total {
                try? await Task.sleep(for: .milliseconds(800))
                if Task.isCancelled { return }
                done += 1
            }
            task = nil
        }
    }

    private func stop() {
        task?.cancel()
        task = nil
    }
}

// MARK: - Listening on an iPhone

struct SharingHelp: View {
    var body: some View {
        HelpPage(
            topic: .sharing,
            summary: "Send the finished audiobook to your iPhone with AirDrop, then listen to it in BookPlayer."
        ) {
            HelpSection(title: "Sending it with AirDrop") {
                HelpPoint("1.circle.fill", "When the audiobook is ready, click **Share or AirDrop…**, then click **AirDrop**.")
                HelpPoint("2.circle.fill", "Click your iPhone in the list.")
                HelpPoint("3.circle.fill", "On the iPhone, open the file in **BookPlayer**, a free app from the App Store.")
                HelpText("BookPlayer shows the chapters, so you can skip between them, and it remembers where you stopped listening.")
            }
            HelpSection(title: "Finding the file on this Mac") {
                HelpText("Click **Show in Finder** on the finished screen to see the file. Audiobooks are kept in the app’s own folder on this Mac, beside the reading they were made from. To keep a copy somewhere else, drag it from that Finder window to another folder.")
            }
            HelpSection(title: "If your iPhone doesn’t show up") {
                HelpPoint("iphone", "Keep the iPhone close to the Mac, and unlock it.")
                HelpPoint("wifi", "Turn on Wi-Fi and Bluetooth on both the Mac and the iPhone.")
                HelpPoint("person.2", "On the iPhone, open **Settings**, then **General**, then **AirDrop**, and choose **Contacts Only** or **Everyone for 10 Minutes**.")
            }
            HelpTip("Install BookPlayer on the iPhone before you send the first audiobook, so the iPhone knows what to open it with.")
            HStack(spacing: 16) {
                HelpLink(.creating)
                HelpLink(.problems)
            }
        }
    }
}

// MARK: - Keyboard Shortcuts

struct KeyboardHelp: View {
    var body: some View {
        HelpPage(
            topic: .keyboard,
            summary: "You can do everything with the mouse. These keys are quicker once you know them."
        ) {
            HelpSection(title: "In the Review text") {
                HelpText("Click a paragraph first, then:")
                shortcuts([
                    ("↑  ↓", "Move to the paragraph above or below"),
                    ("Delete", "Leave the paragraph out, or restore it"),
                    ("Return", "Edit the paragraph’s text"),
                    ("Esc", "Unselect the paragraph"),
                ])
            }
            HelpSection(title: "While editing a paragraph") {
                shortcuts([
                    ("Return", "Finish editing"),
                    ("Esc", "Cancel, keeping the text as it was"),
                ])
            }
            HelpSection(title: "Finding words") {
                shortcuts([
                    ("⌘F", "Open the find bar"),
                    ("Return", "Next match, while typing in the find bar"),
                    ("⇧Return", "Previous match, while typing in the find bar"),
                    ("⌘G", "Next match"),
                    ("⇧⌘G", "Previous match"),
                    ("Esc", "Close the find bar, while typing in it"),
                ])
            }
            HelpSection(title: "The PDF") {
                shortcuts([
                    ("⌘=", "Zoom in (the key with + on it)"),
                    ("⌘-", "Zoom out"),
                    ("⌘0", "Fit the page to the width"),
                ])
            }
            HelpSection(title: "Anywhere") {
                shortcuts([
                    ("⌘Z", "Undo the last change"),
                    ("⇧⌘Z", "Redo it"),
                    ("⌘?", "Open this help"),
                    ("⌘,", "Open Settings"),
                ])
            }
            HelpTip("The arrow keys, Delete and Return only work after you click a paragraph in the text. If they do nothing, click a paragraph and try again. Double-clicking a paragraph also edits it.")
            KeyboardTryIt()
            HStack(spacing: 16) {
                HelpLink(.review)
                HelpLink(.finding)
            }
        }
    }

    /// ⌘ is Command, ⇧ is Shift.
    private func shortcuts(_ rows: [(keys: String, action: String)]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(rows, id: \.keys) { row in
                GridRow {
                    KeyCap(row.keys)
                    Text(row.action)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Four practice paragraphs that answer the same keys as the Review text.
private struct KeyboardTryIt: View {
    private let paragraphs = [
        "Chapter One",
        "The library opened its doors at nine every morning.",
        "Page 12",
        "Visitors could borrow up to five books at a time.",
    ]

    @State private var selected: Int?
    @State private var leftOut: Set<Int> = []
    @State private var editing: Int?
    @FocusState private var focused: Bool

    var body: some View {
        TryIt(instructions: "Click a paragraph below first. Then press ↑ and ↓ to move, Delete to leave one out or restore it, Return to edit, and Esc to unselect.") {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(paragraphs.indices, id: \.self) { index in
                    row(index)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(.background))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(focused ? Color.accentColor : Color.secondary.opacity(0.3))
            )
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                // Arrow keys always carry the number pad and function flags, so only real
                // modifier keys count.
                guard editing == nil, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
                else { return .ignored }
                let step = press.key == .downArrow ? 1 : -1
                if let current = selected {
                    selected = min(max(current + step, 0), paragraphs.count - 1)
                } else {
                    selected = step > 0 ? 0 : paragraphs.count - 1
                }
                return .handled
            }
            // AppKit turns Delete into a command before onKeyPress sees it.
            .onDeleteCommand {
                guard editing == nil, let selected else { return }
                if leftOut.contains(selected) { leftOut.remove(selected) } else { leftOut.insert(selected) }
            }
            .onKeyPress(.return, phases: .down) { _ in
                if editing != nil {
                    editing = nil
                    return .handled
                }
                guard let selected else { return .ignored }
                editing = selected
                return .handled
            }
            .onExitCommand {
                if editing != nil { editing = nil } else { selected = nil }
            }
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ index: Int) -> some View {
        let isLeftOut = leftOut.contains(index)
        return VStack(alignment: .leading, spacing: 4) {
            if isLeftOut {
                Text("Left out")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(paragraphs[index])
                .foregroundStyle(isLeftOut ? .tertiary : .primary)
                .padding(editing == index ? 6 : 0)
                .overlay {
                    if editing == index {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor)
                    }
                }
            if editing == index {
                Text("Editing. In the real app you would type here. Press Return to finish or Esc to cancel.")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected == index ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selected = index
            focused = true
        }
    }

    private var status: String {
        guard focused else { return "Click a paragraph to start." }
        guard let selected else { return "No paragraph selected. Press ↓ to select the first one." }
        if editing != nil { return "Editing paragraph \(selected + 1)." }
        return "Paragraph \(selected + 1) of \(paragraphs.count) selected."
    }
}

// MARK: - If Something Goes Wrong

struct ProblemsHelp: View {
    var body: some View {
        HelpPage(
            topic: .problems,
            summary: "Most problems have a quick fix. Find yours below."
        ) {
            HelpSection(title: "Opening the app") {
                Problem(
                    "The Mac says the app can’t be opened the first time",
                    "On a Mac that has not run the app before, macOS may block it. Open **System Settings**, click **Privacy & Security**, scroll down, and click **Open Anyway** beside Reading Audiobook. You only need to do this once.")
                Problem(
                    "“The voice could not be loaded”",
                    "The first time you hear a voice or make an audiobook, the voice needs the internet to download. Connect to Wi-Fi and try again. After that, it works without the internet.")
            }
            HelpSection(title: "Adding a PDF") {
                Problem(
                    "“This file could not be opened as a PDF”",
                    "The file may be damaged or not really a PDF. Open it in another app, export or save it as a PDF again, then add the new file.",
                    link: .library)
                Problem(
                    "“This PDF is password protected”",
                    "Open it in Preview, remove the password, save it, and add it again.",
                    link: .library)
                Problem(
                    "“No text was found in this PDF”",
                    "The app could not find any words in it, even by reading it as a scan. Try a clearer copy of the PDF.",
                    link: .library)
            }
            HelpSection(title: "The text") {
                Problem(
                    "Words on a scanned page are wrong",
                    "Scanned pages are read from a picture, so some words can come out wrong. Words that may be misread are listed in **Things to check** at the top of Review. Go through them and fix each one.",
                    link: .checks)
                Problem(
                    "Some text is missing",
                    "The app may have left it out, for example as a footnote or a header. Left-out text is still shown in gray with the reason. Click it, then click **Restore**. If the text isn’t there at all, click the paragraph before it and click **Add Text Below** to type it in.",
                    link: .review)
                Problem(
                    "A page header or page number would be read aloud",
                    "Click it in Review and click **Remove**, or press Delete.",
                    link: .review)
                Problem(
                    "A word or name is said wrong",
                    "Right-click the word in Review and choose **Change How “word” Is Said…**, or click **Names…** in the Library. The change is used in every reading.",
                    link: .names)
            }
            HelpSection(title: "The audiobook") {
                Problem(
                    "The audiobook stopped part way",
                    "Everything made so far is kept, even if the app was quit or the Mac restarted. Open the reading, click **Create Audiobook**, then click **Continue Creating Audiobook**.",
                    link: .creating)
                Problem(
                    "“Parts couldn’t be read aloud”",
                    "Click **Try Again**. If the same parts fail again, click **Back to Review** and change or remove the text shown, then create the audiobook again.",
                    link: .creating)
                Problem(
                    "“Choose at least one chapter.”",
                    "Every chapter is unticked on the Create Audiobook screen. Tick the chapters you want, or click **Include All**.",
                    link: .chapters)
                Problem(
                    "“Your changes could not be saved”",
                    "Your Mac may be short of space. Free up some space, for example by emptying the Trash, then try again.")
            }
            HelpSection(title: "On the iPhone") {
                Problem(
                    "The iPhone doesn’t appear in AirDrop, or the file doesn’t arrive",
                    "Keep the iPhone close and unlocked, with Wi-Fi and Bluetooth on. On the iPhone, set AirDrop to **Contacts Only** or **Everyone for 10 Minutes** in Settings > General > AirDrop.",
                    link: .sharing)
            }
            HelpTip("Most screens say what went wrong and what to do next. If you see a message, read it first. It usually has the answer.")
            HStack(spacing: 16) {
                HelpLink(.welcome)
                HelpLink(.keyboard)
            }
        }
    }
}

/// One problem: what you see, what to do, and where to read more.
private struct Problem: View {
    let title: LocalizedStringKey
    let answer: LocalizedStringKey
    var link: HelpTopic?

    init(_ title: LocalizedStringKey, _ answer: LocalizedStringKey, link: HelpTopic? = nil) {
        self.title = title
        self.answer = answer
        self.link = link
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            HelpText(answer)
            if let link {
                HelpLink(link)
            }
        }
        .padding(.bottom, 6)
    }
}
