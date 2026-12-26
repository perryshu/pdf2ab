import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Adding PDFs and opening one added before.
struct LibraryView: View {
    @Environment(Library.self) private var library
    var onOpen: (UUID) -> Void

    @State private var choosingFile = false
    @State private var importTask: Task<Void, Never>?
    @State private var importingTitle: String?
    /// PDFs waiting to be added after the current one.
    @State private var queue: [URL] = []
    @State private var importNumber = 0
    @State private var importCount = 0
    @State private var pagesDone = 0
    @State private var pageTotal = 0
    @State private var errorTitle = ""
    @State private var errorMessage: String?
    @State private var isDropTargeted = false
    @State private var searchText = ""
    @State private var renaming: Reading?
    @State private var newTitle = ""
    @State private var trashing: Reading?
    @State private var duplicate: Duplicate?
    @State private var editingDictionary = false
    @State private var editingPronunciations = false
    /// Things left to check in each reading, worked out after the row appears because spell
    /// checking a long scan can take a moment.
    @State private var checkCounts: [UUID: Int] = [:]

    /// What the number of things to check depends on, so it is worked out again only when one changes.
    private struct CheckCountInputs: Equatable {
        var blocks: [Block]
        var issues: [Quality.Issue]
        var scannedPages: [Int]
        var ignoredWords: Set<String>?
        var dictionary: Set<String>
    }

    /// A PDF being added that matches a reading already in the list, waiting for a choice.
    private struct Duplicate {
        var existing: Reading
        var answer: CheckedContinuation<DuplicateChoice, Never>
    }

    private enum DuplicateChoice { case replace, keepBoth, skip }

    var body: some View {
        VStack(spacing: 24) {
            if let title = importingTitle {
                importing(title)
            } else {
                addArea
            }
            if !library.readings.isEmpty {
                readingList
            }
            ForEach(library.loadProblems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: 720, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .navigationTitle("Reading Audiobook")
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.pdf], allowsMultipleSelection: true) {
            result in
            if case .success(let urls) = result { add(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            guard !pdfs.isEmpty else { return false }
            add(pdfs)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .alert(
            errorTitle,
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .sheet(isPresented: $editingDictionary) { DictionaryView() }
        .sheet(isPresented: $editingPronunciations) { PronunciationView() }
        .alert(
            "Rename Reading",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
            presenting: renaming
        ) { reading in
            TextField("Title", text: $newTitle)
            Button("Rename") { library.rename(reading.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Move “\(trashing?.title ?? "")” to the Trash?",
            isPresented: Binding(get: { trashing != nil }, set: { if !$0 { trashing = nil } }),
            presenting: trashing
        ) { reading in
            Button("Move to Trash", role: .destructive) { moveToTrash(reading) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It will be removed from this list along with your changes to it. Your original PDF file is not affected.")
        }
        .alert(
            "“\(duplicate?.existing.title ?? "")” is already in your readings",
            isPresented: Binding(
                get: { duplicate != nil },
                set: { if !$0 { answerDuplicate(.skip) } })
        ) {
            Button("Replace") { answerDuplicate(.replace) }
            Button("Keep Both") { answerDuplicate(.keepBoth) }
            Button("Don’t Add", role: .cancel) { answerDuplicate(.skip) }
        } message: {
            Text("Replace reads the PDF again and moves the old reading, with your changes to it, to the Trash. Keep Both adds this one with a number after its name.")
        }
    }

    /// Answers the waiting question once, however the alert was closed.
    private func answerDuplicate(_ choice: DuplicateChoice) {
        guard let waiting = duplicate else { return }
        duplicate = nil
        waiting.answer.resume(returning: choice)
    }

    private var addArea: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Button("Add PDFs…") { choosingFile = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
            Text("or drag PDFs here")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.4))
        )
    }

    private func importing(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(importCount > 1 ? "Adding \(importNumber) of \(importCount): “\(title)”" : "Reading “\(title)”")
                .font(.headline)
            if pageTotal > 0 {
                ProgressView(value: Double(pagesDone), total: Double(pageTotal))
                Text("Page \(min(pagesDone + 1, pageTotal)) of \(pageTotal)")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            Button(importCount > 1 ? "Cancel All" : "Cancel") {
                queue = []
                importTask?.cancel()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary))
    }

    /// Newest first, narrowed to titles containing the search text.
    private var shownReadings: [Reading] {
        let search = searchText.trimmingCharacters(in: .whitespaces)
        return search.isEmpty ? library.readings : library.readings.filter { $0.title.localizedStandardContains(search) }
    }

    private var readingList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your readings")
                    .font(.title3.bold())
                Spacer()
                Button("Names…") { editingPronunciations = true }
                    .help("Change how the voice says names and other words")
                Button("Dictionary…") { editingDictionary = true }
                    .help("Words that should not be marked as misspelled")
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search readings", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button("Clear Search", systemImage: "xmark.circle.fill") { searchText = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(width: 240)
                .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary))
            }
            if shownReadings.isEmpty {
                Text("No readings match “\(searchText)”.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                // Keeps the page from jumping to the middle when the list disappears.
                Spacer()
            } else {
                readingRows
            }
        }
    }

    private var readingRows: some View {
        List(shownReadings) { reading in
            HStack(spacing: 10) {
                openButton(reading)
                Menu {
                    actions(for: reading)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Rename, show in Finder, or move to the Trash")
                .accessibilityLabel("More for “\(reading.title)”")
            }
            .contextMenu { actions(for: reading) }
        }
        .listStyle(.inset)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func actions(for reading: Reading) -> some View {
        Button("Rename…", systemImage: "pencil") {
            newTitle = reading.title
            renaming = reading
        }
        Button("Show PDF in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([library.pdfToShow(for: reading.id)])
        }
        Divider()
        Button("Move to Trash…", systemImage: "trash", role: .destructive) { trashing = reading }
    }

    private func moveToTrash(_ reading: Reading) {
        do {
            try library.moveToTrash(reading.id)
        } catch {
            errorTitle = "Couldn’t move “\(reading.title)” to the Trash"
            errorMessage = error.localizedDescription
        }
    }

    private func openButton(_ reading: Reading) -> some View {
        Button {
            onOpen(reading.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.title)
                        .font(.headline)
                    HStack(spacing: 0) {
                        Text("\(reading.pageCount) pages · added \(reading.added.formatted(date: .abbreviated, time: .omitted))")
                            .foregroundStyle(.secondary)
                        if let count = checkCounts[reading.id], count > 0 {
                            Text(" · ")
                                .foregroundStyle(.secondary)
                            Text(count == 1 ? "1 thing to check" : "\(count) things to check")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(
            id: CheckCountInputs(
                blocks: reading.blocks, issues: reading.issues, scannedPages: reading.scannedPages,
                ignoredWords: reading.ignoredWords, dictionary: library.dictionary)
        ) {
            checkCounts[reading.id] = reading.allCheckItems(known: library.dictionary).count { !$0.isIgnored }
        }
    }

    /// Adds PDFs one after another. PDFs dropped while others are being added join the queue.
    /// A single PDF opens in Review when done; several stay here so the list shows them all.
    private func add(_ urls: [URL]) {
        queue += urls
        importCount += urls.count
        guard importTask == nil else { return }
        importTask = Task {
            var failures: [String] = []
            var lastID: UUID?
            while !queue.isEmpty, !Task.isCancelled {
                let url = queue.removeFirst()
                var title = Reading.title(fromFileName: url.deletingPathExtension().lastPathComponent)
                importNumber += 1
                // Shown before any question about this PDF, so the progress names the right one.
                importingTitle = title
                pagesDone = 0
                pageTotal = 0
                var replacing: Reading?
                if let existing = library.existingReading(for: url, title: title) {
                    let choice = await withCheckedContinuation { duplicate = Duplicate(existing: existing, answer: $0) }
                    switch choice {
                    case .replace: replacing = existing
                    case .keepBoth: title = library.unusedTitle(like: title)
                    case .skip: continue
                    }
                }
                importingTitle = title
                let accessing = url.startAccessingSecurityScopedResource()
                do {
                    lastID = try await library.importPDF(at: url, title: title) { done, total in
                        pagesDone = done
                        pageTotal = total
                    }
                    // Only once the new copy is safely added, so a failure keeps the old one.
                    if let replacing {
                        do {
                            try library.moveToTrash(replacing.id)
                        } catch {
                            failures.append("“\(replacing.title)”: the new copy was added, but the old one could not be moved to the Trash. Move it yourself with the ••• button.")
                        }
                    }
                } catch is CancellationError {
                } catch {
                    failures.append("“\(title)”: \(error.localizedDescription)")
                }
                if accessing { url.stopAccessingSecurityScopedResource() }
            }
            let openWhenDone = importCount == 1 && !Task.isCancelled ? lastID : nil
            queue = []
            importingTitle = nil
            importNumber = 0
            importCount = 0
            importTask = nil
            if !failures.isEmpty {
                errorTitle = failures.count == 1 ? "Couldn’t add a PDF" : "Couldn’t add \(failures.count) PDFs"
                errorMessage = failures.joined(separator: "\n\n")
            }
            if let openWhenDone { onOpen(openWhenDone) }
        }
    }
}
