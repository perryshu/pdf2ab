import PDFKit
import SwiftUI

/// The PDF beside its cleaned text. Everything removed stays visible and can be restored,
/// any block can be corrected, and problems are listed at the top to check or ignore.
struct ReviewView: View {
    @Environment(Library.self) private var library
    @Environment(SpeechPreview.self) private var preview
    @Environment(\.undoManager) private var undoManager
    let readingID: UUID
    var onClose: () -> Void
    var onCreate: () -> Void

    @AppStorage("showsPDF") private var showsPDF = true
    @State private var selection: UUID?
    /// Whether the block list takes the arrow, Delete, Return and Escape keys.
    @FocusState private var listFocused: Bool
    /// Set to scroll the text to a block; cleared once done.
    @State private var scrollTarget: UUID?
    @State private var pdfFocus: PDFFocus?
    @State private var pdfControls = PDFControls()
    @State private var wordLookup: Task<Void, Never>?
    /// The word last clicked on the PDF, found in its block's text.
    @State private var clickedWord: (block: UUID, word: String, range: NSRange)?
    @State private var editing: UUID?
    @State private var draft = ""
    /// The reading before "Add Text Below", so undoing the typed text also removes the paragraph.
    @State private var addedBefore: (block: UUID, reading: Reading)?
    @State private var checksExpanded = true
    @State private var showsIgnored = false
    /// The thing to check last shown, marked in the list.
    @State private var currentCheck: Reading.CheckItem.Source?
    @State private var renamingChapter: Reading.ChapterMark?
    @State private var chapterName = ""
    @State private var editingDictionary = false
    /// A word whose pronunciation is being changed.
    @State private var pronouncing: PronunciationRequest?
    /// False until the saved position is back, so the PDF's first layout does not overwrite it.
    @State private var positionRestored = false
    @State private var showsFind = false
    @State private var findQuery = ""
    @State private var findMatches: [Find.Match] = []
    @State private var findIndex: Int?
    @FocusState private var findFocused: Bool

    var body: some View {
        if let reading = library.reading(readingID) {
            HSplitView {
                if showsPDF {
                    VStack(spacing: 0) {
                        PDFPane(url: library.pdfURL(for: readingID), focus: pdfFocus, controls: pdfControls) {
                            page, point in
                            selectBlock(at: point, onPage: page, in: reading)
                        }
                        Divider()
                        PDFControlBar(controls: pdfControls)
                    }
                    .frame(minWidth: 320, idealWidth: 560)
                }
                textPane(reading)
                    .frame(minWidth: 420, idealWidth: 640)
            }
            .navigationTitle(reading.title)
            .task { await restorePosition(selectingBlock: true) }
            .onChange(of: showsPDF) { _, shows in
                if shows { Task { await restorePosition(selectingBlock: false) } }
            }
            .onChange(of: selection) { savePosition() }
            .onChange(of: pdfControls.page) { savePosition() }
            .onChange(of: pdfControls.scale) { savePosition() }
            .onChange(of: pdfControls.fitsWidth) { savePosition() }
            .onDisappear {
                savePosition()
                preview.stop()
            }
            .onChange(of: findQuery) {
                refreshFind(reading)
                goToMatch(0, in: reading)
            }
            .onChange(of: reading.blocks) { refreshFind(reading) }
            .sheet(isPresented: $editingDictionary) { DictionaryView() }
            .sheet(item: $pronouncing) { PronunciationView(startingWord: $0.word) }
            .alert(
                "Rename Chapter",
                isPresented: Binding(get: { renamingChapter != nil }, set: { if !$0 { renamingChapter = nil } }),
                presenting: renamingChapter
            ) { mark in
                TextField("Chapter name", text: $chapterName)
                Button("Rename") {
                    change("Rename Chapter") {
                        library.update(readingID) { $0.renameChapter(chapterName, block: mark.blockID) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The name shows in the audiobook player. What is read aloud does not change.")
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        library.forgetUndo(readingID, in: undoManager)
                        onClose()
                    } label: {
                        Label("Library", systemImage: "chevron.left")
                    }
                    .help("Back to your readings")
                }
                ToolbarItem {
                    Button {
                        showsFind = true
                        refreshFind(reading)
                        // Once the bar is on screen, or the focus has nowhere to go.
                        Task { findFocused = true }
                    } label: {
                        Label("Find", systemImage: "magnifyingglass")
                    }
                    .keyboardShortcut("f")
                    .help("Find words in the text (⌘F)")
                }
                ToolbarItem {
                    Toggle(isOn: $showsPDF) {
                        Label("Show PDF", systemImage: "sidebar.left")
                    }
                    .help(showsPDF ? "Hide the PDF" : "Show the PDF")
                }
                ToolbarItem {
                    Menu {
                        ForEach(Array(reading.chapterMarks.enumerated()), id: \.element.blockID) { index, mark in
                            Button("\(index + 1). \(mark.title)") { jump(to: mark.blockID, in: reading) }
                        }
                    } label: {
                        Label("Chapters", systemImage: "list.bullet")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("Jump to a chapter")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: onCreate) {
                        Label("Create Audiobook", systemImage: "waveform")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Turn this reading into an audiobook")
                }
            }
        }
    }

    // MARK: - Text side

    private func textPane(_ reading: Reading) -> some View {
        VStack(spacing: 0) {
            if showsFind {
                FindBar(
                    query: $findQuery, isFocused: $findFocused, count: findMatches.count, current: findIndex,
                    currentIsLeftOut: currentMatchIsLeftOut(reading),
                    onNext: { goToMatch((findIndex ?? -1) + 1, in: reading) },
                    onPrevious: { goToMatch((findIndex ?? 0) - 1, in: reading) },
                    onClose: {
                        showsFind = false
                        findIndex = nil
                        refreshFind(reading)
                    })
                Divider()
            }
            ChecksPanel(
                items: checkItems(reading), current: currentCheck, isExpanded: $checksExpanded,
                showsIgnored: $showsIgnored,
                onShow: { item in
                    currentCheck = item.id
                    show(item, in: reading)
                },
                onChangeWord: { item, word, replacement in
                    showNextCheck(after: item) {
                        change("Change Word") {
                            let pages = library.update(readingID) { $0.replaceScannedWord(word, with: replacement) } ?? []
                            for page in pages { library.recheck(readingID, page: page) }
                        }
                    }
                },
                onSpelledRight: { item, word in
                    showNextCheck(after: item) {
                        change("Spelled Right") {
                            library.addToDictionary([word])
                            for page in reading.scannedPages { library.recheck(readingID, page: page) }
                        }
                    }
                },
                onIgnore: { item, ignored in
                    let ignore: () -> Void = {
                        change(ignored ? "Ignore" : "Check Again") {
                            library.update(readingID) { $0.setIgnored(ignored, check: item.id) }
                        }
                    }
                    if ignored { showNextCheck(after: item, ignore) } else { ignore() }
                },
                onIgnoreAll: { items in
                    change("Ignore All") {
                        library.update(readingID) { reading in
                            for item in items { reading.setIgnored(true, check: item.id) }
                        }
                    }
                },
                onCheckAllAgain: { items in
                    change("Check All Again") {
                        library.update(readingID) { reading in
                            for item in items { reading.setIgnored(false, check: item.id) }
                        }
                    }
                })
            Divider()
            blockList(reading)
            Divider()
            Toggle(
                "Skip citations such as (Smith, 2020) and [12]",
                isOn: Binding(
                    get: { reading.removesCitations },
                    set: { value in change("Skip Citations") { library.update(readingID) { $0.removesCitations = value } } }))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The reading's problems, then words on scanned pages that may be misread. Once there
    /// are words to check, the general note that the PDF is a scan says nothing more.
    private func checkItems(_ reading: Reading) -> [Reading.CheckItem] {
        reading.allCheckItems(known: library.dictionary)
    }

    private func blockList(_ reading: Reading) -> some View {
        let byPage = Dictionary(grouping: reading.blocks, by: \.page)
        let underlined = reading.underlinedPages
        let scanned = Set(reading.scannedPages)
        let marks = reading.chapterMarks
        let chapters = Dictionary(
            marks.enumerated().map { ($0.element.blockID, ChapterBadge(number: $0.offset + 1, mark: $0.element)) },
            uniquingKeysWith: { first, _ in first })
        let found = Dictionary(grouping: findMatches, by: \.blockID).mapValues { $0.map(\.range) }
        let current = findIndex.flatMap { findMatches.indices.contains($0) ? findMatches[$0] : nil }
        return ScrollViewReader { proxy in
            let list = ScrollView {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                    ForEach(byPage.keys.sorted(), id: \.self) { page in
                        Section {
                            ForEach(byPage[page] ?? []) { block in
                                row(
                                    block, underlined: underlined.contains(page), chapter: chapters[block.id],
                                    found: found[block.id] ?? [],
                                    currentFound: current?.blockID == block.id ? current?.range : nil)
                                    .id(block.id)
                            }
                        } header: {
                            pageHeader(page, scanned: scanned.contains(page))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            keyCommands(list, in: reading).onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                scrollTarget = nil
                // The list only estimates the height of rows it has not drawn, so a long jump
                // lands short. Scrolling again once the rows near the target are drawn lands on it.
                proxy.scrollTo(target, anchor: .center)
                Task {
                    for _ in 0..<2 {
                        try? await Task.sleep(for: .milliseconds(80))
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
            }
        }
    }

    /// Arrow keys move between blocks, Delete removes or restores one, Return edits it and
    /// Escape clears the selection. Only while the list has the keyboard, so never while typing.
    private func keyCommands(_ list: some View, in reading: Reading) -> some View {
        list
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                // Arrow keys always carry the number pad and function flags, so only real
                // modifier keys count.
                guard editing == nil, press.modifiers.isDisjoint(with: [.command, .option, .control, .shift])
                else { return .ignored }
                moveSelection(by: press.key == .downArrow ? 1 : -1, in: reading)
                return .handled
            }
            // AppKit turns Delete and Escape into commands before onKeyPress sees them.
            .onDeleteCommand {
                guard editing == nil, let block = selectedBlock(in: reading) else { return }
                toggleRemoved(block)
            }
            .onKeyPress(.return, phases: .down) { _ in
                guard editing == nil, let block = selectedBlock(in: reading) else { return .ignored }
                startEditing(block)
                return .handled
            }
            .onExitCommand {
                guard editing == nil else { return }
                selection = nil
            }
    }

    private func pageHeader(_ page: Int, scanned: Bool) -> some View {
        HStack {
            Text("Page \(page + 1)")
                .font(.subheadline.bold())
            if scanned {
                Text("scanned")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(.bar)
    }

    private func spokenText(_ block: Block) -> String? {
        guard !block.isRemoved else { return nil }
        let removesCitations = library.reading(readingID)?.removesCitations ?? false
        return removesCitations ? Cleaner.removingCitations(from: block.currentText) : block.currentText
    }

    private func row(
        _ block: Block, underlined: Bool, chapter: ChapterBadge?, found: [NSRange], currentFound: NSRange?
    ) -> some View {
        BlockRow(
            block: block, isSelected: selection == block.id, isEditing: editing == block.id, draft: $draft,
            markedWord: markedWord(in: block),
            underlinesUnknownWords: underlined, knownWords: library.dictionary, lexicon: library.lexicon,
            chapter: chapter,
            found: found, currentFound: currentFound,
            spokenText: spokenText(block),
            onSelect: {
                select(block, movingPDF: true)
                // So the arrow keys work straight after a click. Not while a block is being
                // edited, which would take the keyboard away from its editor.
                if editing == nil { listFocused = true }
            },
            onSetKind: { kind in change("Change Type") { library.update(readingID) { $0.setKind(kind, block: block.id) } } },
            onSetChapterStart: { starts in
                change(starts ? "Start Chapter" : "Remove Chapter Break") {
                    library.update(readingID) { $0.setChapterStart(starts, block: block.id) }
                }
            },
            onRenameChapter: {
                guard let chapter else { return }
                chapterName = chapter.mark.title
                renamingChapter = chapter.mark
            },
            onAddToDictionary: { words in
                change("Add to Dictionary") {
                    library.addToDictionary(words)
                    library.recheck(readingID, page: block.page)
                }
            },
            onShowWord: { word, occurrence in showWord(word, occurrence: occurrence, in: block) },
            onReplaceWord: { range, word in
                let text = block.currentText as NSString
                guard NSMaxRange(range) <= text.length else { return }
                change("Change Word") {
                    library.update(readingID) {
                        $0.setText(text.replacingCharacters(in: range, with: word), block: block.id)
                    }
                    library.recheck(readingID, page: block.page)
                }
            },
            onEditDictionary: { editingDictionary = true },
            onPronounce: { pronouncing = PronunciationRequest(word: $0) },
            onToggleRemoved: { toggleRemoved(block) },
            onEdit: { startEditing(block) },
            onRevert: {
                change("Go Back to Original Text") {
                    library.update(readingID) { $0.revertText(block: block.id) }
                    library.recheck(readingID, page: block.page)
                }
            },
            onAddBelow: {
                // Recorded as a step only once text is typed in; cancelled, nothing is left to undo.
                let before = library.reading(readingID)
                guard let id = library.update(readingID, { $0.addBlock(after: block.id) }) ?? nil,
                    let added = library.reading(readingID)?.blocks.first(where: { $0.id == id })
                else { return }
                select(added, movingPDF: false)
                startEditing(added)
                if let before { addedBefore = (id, before) }
            },
            onDelete: { deleteAdded(block) },
            onDismissFlag: {
                change("Looks Fine") { library.update(readingID) { $0.setIgnored(true, check: .flag(block.id)) } }
            },
            onCommit: { commit(block) },
            onCancel: { cancelEditing(block) })
    }

    // MARK: - Actions

    /// Returns to where this reading was left. The PDF only keeps a page it is sent to once
    /// it has been laid out, hence the short wait.
    private func restorePosition(selectingBlock: Bool) async {
        positionRestored = false
        let saved = ReviewPosition.load(for: readingID)
        if selectingBlock, let id = saved?.blockID,
            let block = library.reading(readingID)?.blocks.first(where: { $0.id == id })
        {
            select(block, movingPDF: false)
            scrollTarget = block.id
        }
        try? await Task.sleep(for: .milliseconds(100))
        if let saved { pdfControls.restore(page: saved.pdfPage, scale: saved.pdfScale.map { CGFloat($0) }) }
        positionRestored = true
    }

    private func savePosition() {
        guard positionRestored else { return }
        var position = ReviewPosition.load(for: readingID) ?? ReviewPosition(blockID: nil, pdfPage: 0)
        position.blockID = selection
        // While the PDF is hidden its page and zoom are unknown, so the saved ones stay.
        if pdfControls.view != nil {
            position.pdfPage = pdfControls.page
            position.pdfScale = pdfControls.fitsWidth ? nil : Double(pdfControls.scale)
        }
        position.save(for: readingID)
    }

    private func jump(to blockID: UUID, in reading: Reading) {
        guard let block = reading.blocks.first(where: { $0.id == blockID }) else { return }
        select(block, movingPDF: true)
        scrollTarget = block.id
    }

    private func selectedBlock(in reading: Reading) -> Block? {
        selection.flatMap { id in reading.blocks.first { $0.id == id } }
    }

    /// Selects the next or previous block, scrolling the text and the PDF to it.
    private func moveSelection(by step: Int, in reading: Reading) {
        guard let id = reading.blockID(movingFrom: selection, by: step),
            let block = reading.blocks.first(where: { $0.id == id })
        else { return }
        select(block, movingPDF: true)
        scrollTarget = id
    }

    /// What the block's Remove, Restore or, for added text, Delete button does.
    private func toggleRemoved(_ block: Block) {
        if block.addedByUser {
            deleteAdded(block)
            return
        }
        change(block.isRemoved ? "Restore" : "Remove") {
            library.update(readingID) { $0.setRemoved(!block.isRemoved, block: block.id) }
            library.recheck(readingID, page: block.page)
        }
    }

    private func deleteAdded(_ block: Block) {
        change("Delete") { library.update(readingID) { $0.deleteAddedBlock(block.id) } }
    }

    private func select(_ block: Block, movingPDF: Bool) {
        selection = block.id
        clickedWord = nil
        wordLookup?.cancel()
        // Added text has no place on the PDF; it borrows the position of the block above it
        // only to sort, so outlining that would point at the wrong text.
        pdfFocus = PDFFocus(page: block.page, rect: block.addedByUser ? nil : block.bounds, movesView: movingPDF)
    }

    /// A click on the PDF selects the smallest block under it, including the part of a
    /// paragraph that continues from the page before, and scrolls the text there.
    private func selectBlock(at point: CGPoint, onPage page: Int, in reading: Reading) {
        let hits = reading.blocks.filter { !$0.addedByUser }.flatMap { block in
            block.regions
                .filter { $0.page == page && $0.bounds.insetBy(dx: -4, dy: -4).contains(point) }
                .map { (block: block, region: $0) }
        }
        guard
            let hit = hits.min(by: {
                $0.region.bounds.width * $0.region.bounds.height < $1.region.bounds.width * $1.region.bounds.height
            })
        else { return }
        selection = hit.block.id
        pdfFocus = PDFFocus(page: page, rect: hit.region.bounds, movesView: false)
        scrollTarget = hit.block.id
        clickedWord = nil
        findClickedWord(at: point, in: hit.block, region: hit.region, scanned: reading.scannedPages.contains(page))
    }

    /// Outlines the clicked word on the PDF and marks it in the block's text. Finding it on a
    /// scanned page reads the area again, so it happens in the background after the block is
    /// selected, and a newer click replaces an older one.
    private func findClickedWord(at point: CGPoint, in block: Block, region: Block.Region, scanned: Bool) {
        wordLookup?.cancel()
        guard let index = block.regions.firstIndex(of: region) else { return }
        let regions = Array(block.regions[...index])
        let url = library.pdfURL(for: readingID)
        wordLookup = Task {
            let found = await PDFExtractor.word(at: point, in: regions, scanned: scanned, of: url)
            guard let found, !Task.isCancelled, selection == block.id else { return }
            pdfFocus = PDFFocus(page: region.page, rect: found.bounds, movesView: false)
            let text = library.reading(readingID)?.blocks.first { $0.id == block.id }?.currentText ?? block.currentText
            if let range = PDFExtractor.range(ofWord: found.word, occurrence: found.occurrence, in: text) {
                clickedWord = (block.id, (text as NSString).substring(with: range), range)
            }
        }
    }

    /// The clicked word's place in a block, unless the text has changed under it since.
    private func markedWord(in block: Block) -> NSRange? {
        guard let clickedWord, clickedWord.block == block.id else { return nil }
        let text = block.currentText as NSString
        guard NSMaxRange(clickedWord.range) <= text.length, text.substring(with: clickedWord.range) == clickedWord.word
        else { return nil }
        return clickedWord.range
    }

    private func show(_ item: Reading.CheckItem, in reading: Reading) {
        if let region = item.region {
            selection = nil
            clickedWord = nil
            pdfFocus = PDFFocus(page: region.page, rect: region.bounds, movesView: true)
            return
        }
        let block =
            item.blockID.flatMap { id in reading.blocks.first { $0.id == id } }
            ?? reading.blocks.first { $0.page == (item.page ?? 0) }
        if let block {
            select(block, movingPDF: true)
            scrollTarget = block.id
            if let word = item.word { showWord(word, occurrence: 0, in: block) }
        } else if let page = item.page {
            // A page with no text at all, such as an unreadable scan.
            pdfFocus = PDFFocus(page: page, rect: nil, movesView: true)
        }
    }

    /// Deals with a thing to check, then shows the one that takes its place in the list.
    private func showNextCheck(after item: Reading.CheckItem, _ body: () -> Void) {
        let before = library.reading(readingID).map(checkItems)?.filter { !$0.isIgnored }.map(\.id) ?? []
        body()
        guard let reading = library.reading(readingID),
            let next = Reading.CheckItem.next(
                after: item.id, in: before, now: checkItems(reading).filter { !$0.isIgnored })
        else {
            currentCheck = nil
            return
        }
        currentCheck = next.id
        show(next, in: reading)
    }

    /// Outlines one word on the PDF. Finding it on a scanned page reads the area again, so it
    /// happens in the background and a newer request replaces an older one.
    private func showWord(_ word: String, occurrence: Int, in block: Block) {
        guard !block.addedByUser else { return }
        let url = library.pdfURL(for: readingID)
        wordLookup?.cancel()
        wordLookup = Task {
            let found = await PDFExtractor.locateWord(word, occurrence: occurrence, in: block.regions, of: url)
            guard let found, !Task.isCancelled, selection == block.id else { return }
            pdfFocus = PDFFocus(page: found.page, rect: found.bounds, movesView: true)
        }
    }

    /// Finds the text again after the search or the reading changes; nothing while the bar is closed.
    private func refreshFind(_ reading: Reading) {
        findMatches = showsFind ? Find.matches(of: findQuery, in: reading.blocks) : []
        if let index = findIndex, !findMatches.indices.contains(index) { findIndex = nil }
    }

    private func currentMatchIsLeftOut(_ reading: Reading) -> Bool {
        guard let index = findIndex, findMatches.indices.contains(index) else { return false }
        return reading.blocks.first { $0.id == findMatches[index].blockID }?.isRemoved ?? false
    }

    /// Shows a match from the find bar, wrapping around at either end. A single word is
    /// outlined on the PDF itself; for a phrase, its block is.
    private func goToMatch(_ index: Int, in reading: Reading) {
        guard !findMatches.isEmpty else {
            findIndex = nil
            return
        }
        let index = (index % findMatches.count + findMatches.count) % findMatches.count
        findIndex = index
        let match = findMatches[index]
        guard let block = reading.blocks.first(where: { $0.id == match.blockID }) else { return }
        select(block, movingPDF: true)
        scrollTarget = block.id
        let text = block.currentText
        guard NSMaxRange(match.range) <= (text as NSString).length else { return }
        let word = (text as NSString).substring(with: match.range)
        // Part of a longer word, such as "art" in "earth", cannot be found as a word on the PDF.
        guard !word.contains(where: \.isWhitespace),
            let occurrence = PDFExtractor.wholeWordRanges(of: word, in: text).firstIndex(of: match.range)
        else { return }
        showWord(word, occurrence: occurrence, in: block)
    }

    /// Makes a change that ⌘Z and the Edit menu can undo.
    @discardableResult
    private func change<Result>(_ name: String, from before: Reading? = nil, _ body: () -> Result) -> Result {
        library.undoable(readingID, name, with: undoManager, from: before, body)
    }

    private func startEditing(_ block: Block) {
        draft = block.currentText
        editing = block.id
    }

    private func commit(_ block: Block) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = addedBefore?.block == block.id ? addedBefore?.reading : nil
        editing = nil
        addedBefore = nil
        listFocused = true
        if block.addedByUser && text.isEmpty {
            library.update(readingID) { $0.deleteAddedBlock(block.id) }
            return
        }
        change(before == nil ? "Edit Text" : "Add Text", from: before) {
            library.update(readingID) { $0.setText(text, block: block.id) }
            library.recheck(readingID, page: block.page)
        }
    }

    private func cancelEditing(_ block: Block) {
        editing = nil
        addedBefore = nil
        listFocused = true
        if block.addedByUser && block.text.isEmpty {
            library.update(readingID) { $0.deleteAddedBlock(block.id) }
        }
    }
}

extension Reading {
    /// The block `step` places from `current` in the order Review lists them, page by page.
    /// With nothing selected, or a block that is gone, moving down starts at the first block
    /// and moving up at the last. Nil past either end.
    func blockID(movingFrom current: UUID?, by step: Int) -> UUID? {
        let ordered = blocks.enumerated()
            .sorted { ($0.element.page, $0.offset) < ($1.element.page, $1.offset) }
            .map(\.element.id)
        guard let current, let index = ordered.firstIndex(of: current) else {
            return step > 0 ? ordered.first : ordered.last
        }
        let target = index + step
        return ordered.indices.contains(target) ? ordered[target] : nil
    }
}

// MARK: - Things to check

private struct ChecksPanel: View {
    let items: [Reading.CheckItem]
    let current: Reading.CheckItem.Source?
    @Binding var isExpanded: Bool
    @Binding var showsIgnored: Bool
    var onShow: (Reading.CheckItem) -> Void
    var onChangeWord: (_ item: Reading.CheckItem, _ word: String, _ replacement: String) -> Void
    var onSpelledRight: (_ item: Reading.CheckItem, _ word: String) -> Void
    var onIgnore: (Reading.CheckItem, Bool) -> Void
    var onIgnoreAll: ([Reading.CheckItem]) -> Void
    var onCheckAllAgain: ([Reading.CheckItem]) -> Void

    var body: some View {
        let open = items.filter { !$0.isIgnored }
        let ignored = items.filter(\.isIgnored)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if open.isEmpty {
                    Label("Nothing to check", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        isExpanded.toggle()
                    } label: {
                        Label(
                            open.count == 1 ? "1 thing to check" : "\(open.count) things to check",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.headline)
                        .foregroundStyle(.orange)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if open.count > 1 && isExpanded {
                    Button("Ignore All") { onIgnoreAll(open) }
                }
                if showsIgnored && !ignored.isEmpty {
                    Button("Check All Again") { onCheckAllAgain(ignored) }
                        .help("Put everything you ignored back on the list")
                }
                if !ignored.isEmpty {
                    Button(showsIgnored ? "Hide Ignored" : "Show Ignored (\(ignored.count))") { showsIgnored.toggle() }
                        .buttonStyle(.link)
                }
            }
            let shown = (isExpanded ? open : []) + (showsIgnored ? ignored : [])
            if !shown.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(shown) { item in
                                itemRow(item)
                                    .id(item.id)
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: current) { _, current in
                        guard let current else { return }
                        withAnimation { proxy.scrollTo(current) }
                    }
                }
            }
        }
        .padding(12)
    }

    private func itemRow(_ item: Reading.CheckItem) -> some View {
        // A word has more buttons than fit beside its message.
        let layout = item.word == nil
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            Text(item.message)
                .foregroundStyle(item.isIgnored ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 8)
                if let word = item.word, !item.isIgnored {
                    if let suggestion = item.suggestion {
                        Button("Change to “\(suggestion)”") { onChangeWord(item, word, suggestion) }
                            .help("Change every “\(word)” on the scanned pages")
                    }
                    Button("Spelled Right") { onSpelledRight(item, word) }
                        .help("Add “\(word)” to your dictionary so it is not marked again")
                }
                Button("Show Me") { onShow(item) }
                Button(item.isIgnored ? "Check Again" : "Ignore") { onIgnore(item, !item.isIgnored) }
            }
            .fixedSize(horizontal: item.word == nil, vertical: false)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if item.id == current && !item.isIgnored {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.15))
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6))
            }
        }
    }
}

// MARK: - One block

/// Shown above a block that starts a chapter.
private struct ChapterBadge {
    var number: Int
    var mark: Reading.ChapterMark
}

private struct BlockRow: View {
    let block: Block
    let isSelected: Bool
    let isEditing: Bool
    @Binding var draft: String
    let markedWord: NSRange?
    let underlinesUnknownWords: Bool
    let knownWords: Set<String>
    /// How words are said, for Listen.
    let lexicon: [String: String]
    let chapter: ChapterBadge?
    let found: [NSRange]
    let currentFound: NSRange?
    /// What the audiobook says for this block, or nil when it is left out.
    let spokenText: String?
    var onSelect: () -> Void
    var onSetKind: (Block.Kind) -> Void
    var onSetChapterStart: (Bool) -> Void
    var onRenameChapter: () -> Void
    var onAddToDictionary: ([String]) -> Void
    /// Outlines a word on the PDF: the word, and which copy of it in the block, from 0.
    var onShowWord: (String, Int) -> Void
    var onReplaceWord: (NSRange, String) -> Void
    var onEditDictionary: () -> Void
    var onPronounce: (String) -> Void
    @AppStorage(TextSize.key) private var textSize = 1.0
    var onToggleRemoved: () -> Void
    var onEdit: () -> Void
    var onRevert: () -> Void
    var onAddBelow: () -> Void
    var onDelete: () -> Void
    var onDismissFlag: () -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void

    @State private var wordEdit: WordEdit?
    @State private var wordDraft = ""
    @Environment(SpeechPreview.self) private var preview
    @AppStorage("voice") private var savedVoice = Speech.defaultVoice

    /// One word being changed on its own, from a click or right-click.
    private struct WordEdit: Identifiable {
        let id = UUID()
        var range: NSRange
        var word: String
        /// Where the word sits in the text, for pointing the popover at it.
        var rect: CGRect
        var guesses: [String]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let chapter {
                Label("Chapter \(chapter.number): \(chapter.mark.title)", systemImage: "bookmark.fill")
                    .font(.caption.bold())
                    .lineLimit(1)
                    .foregroundStyle(Color.accentColor)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if block.isRemoved {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    kindMenu
                }
                if block.editedText != nil {
                    Text("Edited")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                if !block.addedByUser {
                    Button(block.isRemoved ? "Restore" : "Remove", action: onToggleRemoved)
                        .controlSize(.small)
                        .help(block.isRemoved ? "Read this aloud" : "Leave this out of the audiobook")
                }
            }

            if let flag = block.flag, !block.flagDismissed, !block.isRemoved {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(flag)
                        .font(.callout)
                    Button("Looks Fine", action: onDismissFlag)
                        .controlSize(.small)
                }
            }

            if isEditing {
                // Grows with the text so a whole paragraph is visible while editing.
                BlockEditor(
                    text: $draft, font: nsFont, knownWords: knownWords, onCommit: onCommit, onCancel: onCancel,
                    onAddToDictionary: { onAddToDictionary([$0]) }
                )
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor))
                HStack {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Done", action: onCommit)
                        .buttonStyle(.borderedProminent)
                    Text("Return to finish")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                BlockText(
                    text: block.currentText.isEmpty ? "(empty)" : block.currentText, font: nsFont,
                    color: block.isRemoved ? .tertiaryLabelColor : .labelColor, underlined: underlinedRanges,
                    found: found, currentFound: currentFound,
                    markedWord: markedWord,
                    knownWords: knownWords, onClick: onSelect, onDoubleClick: onEdit,
                    onEditWord: { range, rect in startWordEdit(range, rect) },
                    onReplaceWord: onReplaceWord, onAddToDictionary: { onAddToDictionary([$0]) },
                    onPronounce: onPronounce
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .popover(
                    item: $wordEdit, attachmentAnchor: .rect(.rect(wordEdit?.rect ?? .zero)), arrowEdge: .bottom
                ) { edit in
                    wordEditor(edit)
                }
            }

            if isSelected && !isEditing {
                HStack {
                    if let spokenText {
                        listenButton(spokenText)
                    }
                    Button("Edit Text", action: onEdit)
                    if block.editedText != nil {
                        Button("Undo Edit", action: onRevert)
                    }
                    Button("Add Text Below", action: onAddBelow)
                        .help("Type in text the PDF reading missed")
                    if let chapter {
                        Button("Rename Chapter…", action: onRenameChapter)
                        if chapter.number > 1 {
                            Button("Remove Chapter Break") { onSetChapterStart(false) }
                                .help("Join this to the chapter before")
                        }
                    } else if !block.isRemoved {
                        Button("Start Chapter Here") { onSetChapterStart(true) }
                            .help("Make a new chapter in the audiobook begin with this")
                    }
                    if block.addedByUser {
                        Button("Delete", role: .destructive, action: onDelete)
                    }
                    if underlinesUnknownWords && !block.isRemoved && !unknownWords.isEmpty {
                        dictionaryMenu
                    }
                }
                .controlSize(.small)
                if let error = preview.error, preview.state == .idle {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { if !isEditing { onSelect() } }
    }

    /// Reads this block aloud in the chosen voice, or stops it.
    private func listenButton(_ text: String) -> some View {
        let key = "block-\(block.id)"
        return Button {
            if preview.isActive(key) {
                preview.stop()
            } else {
                preview.play(text, voice: Speech.voice(savedVoice), lexicon: lexicon, key: key)
            }
        } label: {
            if preview.state == .preparing(key: key) {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Stop")
                }
            } else if preview.state == .playing(key: key) {
                Label("Stop", systemImage: "stop.fill")
            } else {
                Label("Listen", systemImage: "play.fill")
            }
        }
        .help("Hear this read aloud in the audiobook’s voice")
    }

    /// The underlined words in this block, each once, in reading order.
    private var unknownWords: [String] {
        let text = block.currentText as NSString
        var seen = Set<String>()
        return Quality.unknownWordRanges(in: block.currentText, known: knownWords, includingCapitalized: true)
            .map { text.substring(with: $0) }
            .filter { seen.insert($0.lowercased()).inserted }
    }

    /// Underlined words that are spelled right can be added so they are no longer marked.
    private var dictionaryMenu: some View {
        let words = unknownWords
        return Menu("Add to Dictionary") {
            Section("Mark as spelled right") {
                ForEach(words, id: \.self) { word in
                    Button(word) { onAddToDictionary([word]) }
                }
            }
            if words.count > 1 {
                Button("All \(words.count) Words") { onAddToDictionary(words) }
            }
            Divider()
            Button("Edit Dictionary…", action: onEditDictionary)
        }
        .fixedSize()
        .help("Words underlined in red are not in the dictionary. Add ones that are spelled right.")
    }

    /// What kind of text this is. Changing it changes how it looks, the pauses around it,
    /// and whether it starts a chapter.
    private var kindMenu: some View {
        Menu {
            ForEach(Block.Kind.allCases, id: \.self) { kind in
                Button {
                    onSetKind(kind)
                } label: {
                    if kind == block.kind {
                        Label(kind.label, systemImage: "checkmark")
                    } else {
                        Text(kind.label)
                    }
                }
            }
        } label: {
            Text(block.addedByUser ? "Added by you, not in the PDF · \(block.kind.label)" : block.kind.label)
                .font(.caption)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize()
        .help("Change what kind of text this is")
    }

    private var label: String {
        if let reason = block.removalReason { return "Left out: \(reason)" }
        if block.addedByUser { return "Added by you" }
        return block.kind.label
    }

    private var underlinedRanges: [NSRange] {
        guard underlinesUnknownWords, !block.isRemoved, !block.currentText.isEmpty else { return [] }
        return Quality.unknownWordRanges(in: block.currentText, known: knownWords, includingCapitalized: true)
    }

    private var nsFont: NSFont {
        let manager = NSFontManager.shared
        let font: NSFont
        switch block.kind {
        case .title: font = manager.convert(.preferredFont(forTextStyle: .title2), toHaveTrait: .boldFontMask)
        case .heading: font = manager.convert(.preferredFont(forTextStyle: .title3), toHaveTrait: .boldFontMask)
        case .quote: font = manager.convert(.preferredFont(forTextStyle: .body), toHaveTrait: .italicFontMask)
        case .paragraph, .listItem: font = .preferredFont(forTextStyle: .body)
        }
        return TextSize.scaled(font, by: textSize)
    }

    private func startWordEdit(_ range: NSRange, _ rect: CGRect) {
        let text = block.currentText as NSString
        guard NSMaxRange(range) <= text.length else { return }
        let word = text.substring(with: range)
        let guesses =
            NSSpellChecker.shared.guesses(
                forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word, language: "en",
                inSpellDocumentWithTag: 0) ?? []
        wordDraft = word
        wordEdit = WordEdit(range: range, word: word, rect: rect, guesses: Array(guesses.prefix(5)))
        onSelect()
        let earlier = PDFExtractor.wholeWordRanges(of: word, in: block.currentText).filter { $0.location < range.location }
        onShowWord(word, earlier.count)
    }

    private func wordEditor(_ edit: WordEdit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Change “\(edit.word)” to:")
                .font(.headline)
            TextField("Word", text: $wordDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { applyWordEdit(edit) }
            if !edit.guesses.isEmpty {
                Text("Suggestions")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(edit.guesses, id: \.self) { guess in
                        Button(guess) {
                            wordDraft = guess
                            applyWordEdit(edit)
                        }
                        .buttonStyle(.link)
                    }
                }
            }
            HStack {
                Button("Add to Dictionary") {
                    onAddToDictionary([edit.word])
                    wordEdit = nil
                }
                .help("“\(edit.word)” is spelled right; stop underlining it")
                Spacer()
                Button("Cancel") { wordEdit = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Change") { applyWordEdit(edit) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(wordDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func applyWordEdit(_ edit: WordEdit) {
        let word = wordDraft.trimmingCharacters(in: .whitespaces)
        wordEdit = nil
        guard !word.isEmpty, word != edit.word else { return }
        onReplaceWord(edit.range, word)
    }
}

// MARK: - PDF side

/// Where the PDF should show: a block's box, or just a page.
struct PDFFocus: Equatable {
    var page: Int
    var rect: CGRect?
    /// False when the person clicked the PDF themselves, so it should not jump.
    var movesView: Bool
    private var id = UUID()

    init(page: Int, rect: CGRect?, movesView: Bool) {
        self.page = page
        self.rect = rect
        self.movesView = movesView
    }
}

/// The page showing and the zoom, shared between the PDF and the bar below it.
@MainActor @Observable final class PDFControls {
    @ObservationIgnored weak var view: PDFView?
    var page = 0
    var pageCount = 0
    var fitsWidth = true
    var scale: CGFloat = 1

    func update() {
        guard let view, let document = view.document else { return }
        pageCount = document.pageCount
        if let current = view.currentPage { page = document.index(for: current) }
        fitsWidth = view.autoScales
        scale = view.scaleFactor
    }

    /// Returns to a page and zoom saved earlier. A nil scale fits the width.
    func restore(page index: Int, scale: CGFloat?) {
        guard let view else { return }
        if let scale {
            view.autoScales = false
            view.scaleFactor = scale
        } else {
            view.autoScales = true
        }
        go(toPage: index)
        update()
    }

    func go(toPage index: Int) {
        guard let view, let page = view.document?.page(at: min(max(index, 0), pageCount - 1)) else { return }
        view.go(to: page)
    }

    func zoomIn() { view?.zoomIn(nil) }
    func zoomOut() { view?.zoomOut(nil) }
    func fitWidth() { view?.autoScales = true; update() }
}

private struct PDFControlBar: View {
    let controls: PDFControls
    @State private var pageText = ""
    @FocusState private var typingPage: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button { controls.go(toPage: controls.page - 1) } label: { Image(systemName: "chevron.up") }
                .disabled(controls.page == 0)
                .help("Previous page")
            Button { controls.go(toPage: controls.page + 1) } label: { Image(systemName: "chevron.down") }
                .disabled(controls.page >= controls.pageCount - 1)
                .help("Next page")
            Text("Page")
            TextField("", text: $pageText)
                .frame(width: 40)
                .multilineTextAlignment(.center)
                .focused($typingPage)
                .onSubmit {
                    if let number = Int(pageText.trimmingCharacters(in: .whitespaces)) {
                        controls.go(toPage: number - 1)
                    }
                    pageText = "\(controls.page + 1)"
                }
                .help("Type a page number and press Return")
            Text("of \(controls.pageCount)")
            Spacer()
            Button(action: controls.zoomOut) { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-")
                .help("Zoom out (⌘−)")
            Button("Fit", action: controls.fitWidth)
                .keyboardShortcut("0")
                .disabled(controls.fitsWidth)
                .help("Fit the page to the width (⌘0)")
            Button(action: controls.zoomIn) { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=")
                .help("Zoom in (⌘+)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .onAppear { pageText = "\(controls.page + 1)" }
        .onChange(of: controls.page) { _, page in
            if !typingPage { pageText = "\(page + 1)" }
        }
    }
}

private struct PDFPane: NSViewRepresentable {
    let url: URL
    let focus: PDFFocus?
    let controls: PDFControls
    var onClick: (_ page: Int, _ point: CGPoint) -> Void

    final class Coordinator: NSObject, PDFViewDelegate {
        var lastFocus: PDFFocus?
        var highlight: PDFAnnotation?
        var observers: [NSObjectProtocol] = []

        // Links in readings would open a web browser; documents stay on the Mac.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ClickablePDFView {
        let view = ClickablePDFView()
        view.document = PDFDocument(url: url)
        view.delegate = context.coordinator
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        controls.view = view
        let controls = controls
        context.coordinator.observers = [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged].map { name in
            NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { _ in
                MainActor.assumeIsolated { controls.update() }
            }
        }
        controls.update()
        return view
    }

    func updateNSView(_ view: ClickablePDFView, context: Context) {
        view.onClick = onClick
        let coordinator = context.coordinator
        guard focus != coordinator.lastFocus else { return }
        coordinator.lastFocus = focus

        if let old = coordinator.highlight {
            old.page?.removeAnnotation(old)
            coordinator.highlight = nil
        }
        guard let focus, let page = view.document?.page(at: focus.page) else { return }
        if let rect = focus.rect, rect.width > 0, rect.height > 0 {
            let annotation = PDFAnnotation(bounds: rect.insetBy(dx: -4, dy: -3), forType: .square, withProperties: nil)
            annotation.color = .controlAccentColor
            annotation.interiorColor = NSColor.controlAccentColor.withAlphaComponent(0.12)
            let border = PDFBorder()
            border.lineWidth = 2
            annotation.border = border
            page.addAnnotation(annotation)
            coordinator.highlight = annotation
            if focus.movesView { view.go(to: rect.insetBy(dx: 0, dy: -80), on: page) }
        } else if focus.movesView {
            view.go(to: page)
        }
    }
}

private final class ClickablePDFView: PDFView {
    var onClick: ((Int, CGPoint) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let page = page(for: point, nearest: false), let index = document?.index(for: page) {
            onClick?(index, convert(point, to: page))
        }
        super.mouseDown(with: event)
    }
}

private struct PronunciationRequest: Identifiable {
    let id = UUID()
    let word: String
}
