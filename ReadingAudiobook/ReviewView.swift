import PDFKit
import SwiftUI

/// The PDF beside its cleaned text. Everything removed stays visible and can be restored,
/// any block can be corrected, and problems are listed at the top to check or ignore.
struct ReviewView: View {
    @Environment(Library.self) private var library
    let readingID: UUID
    var onClose: () -> Void
    var onCreate: () -> Void

    @AppStorage("showsPDF") private var showsPDF = true
    @State private var selection: UUID?
    /// Set to scroll the text to a block; cleared once done.
    @State private var scrollTarget: UUID?
    @State private var pdfFocus: PDFFocus?
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var checksExpanded = true
    @State private var showsIgnored = false

    var body: some View {
        if let reading = library.reading(readingID) {
            HSplitView {
                if showsPDF {
                    PDFPane(url: library.pdfURL(for: readingID), focus: pdfFocus) { page, point in
                        selectBlock(at: point, onPage: page, in: reading)
                    }
                    .frame(minWidth: 320, idealWidth: 560)
                }
                textPane(reading)
                    .frame(minWidth: 420, idealWidth: 640)
            }
            .navigationTitle(reading.title)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button(action: onClose) {
                        Label("Library", systemImage: "chevron.left")
                    }
                    .help("Back to your readings")
                }
                ToolbarItem {
                    Toggle(isOn: $showsPDF) {
                        Label("Show PDF", systemImage: "sidebar.left")
                    }
                    .help(showsPDF ? "Hide the PDF" : "Show the PDF")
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
            ChecksPanel(
                items: reading.checkItems, isExpanded: $checksExpanded, showsIgnored: $showsIgnored,
                onShow: { show($0, in: reading) },
                onIgnore: { item, ignored in library.update(readingID) { $0.setIgnored(ignored, check: item.id) } },
                onIgnoreAll: { items in
                    library.update(readingID) { reading in
                        for item in items { reading.setIgnored(true, check: item.id) }
                    }
                })
            Divider()
            blockList(reading)
            Divider()
            Toggle(
                "Skip citations such as (Smith, 2020) and [12]",
                isOn: Binding(
                    get: { reading.removesCitations },
                    set: { value in library.update(readingID) { $0.removesCitations = value } }))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func blockList(_ reading: Reading) -> some View {
        let byPage = Dictionary(grouping: reading.blocks, by: \.page)
        let underlined = reading.underlinedPages
        let scanned = Set(reading.scannedPages)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                    ForEach(byPage.keys.sorted(), id: \.self) { page in
                        Section {
                            ForEach(byPage[page] ?? []) { block in
                                row(block, underlined: underlined.contains(page))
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
            .onChange(of: scrollTarget) { _, target in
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

    private func row(_ block: Block, underlined: Bool) -> some View {
        BlockRow(
            block: block, isSelected: selection == block.id, isEditing: editing == block.id, draft: $draft,
            underlinesUnknownWords: underlined,
            onSelect: { select(block, movingPDF: true) },
            onToggleRemoved: { library.update(readingID) { $0.setRemoved(!block.isRemoved, block: block.id) } },
            onEdit: { startEditing(block) },
            onRevert: {
                library.update(readingID) { $0.revertText(block: block.id) }
                library.recheck(readingID, page: block.page)
            },
            onAddBelow: {
                guard let id = library.update(readingID, { $0.addBlock(after: block.id) }) ?? nil,
                    let added = library.reading(readingID)?.blocks.first(where: { $0.id == id })
                else { return }
                select(added, movingPDF: false)
                startEditing(added)
            },
            onDelete: { library.update(readingID) { $0.deleteAddedBlock(block.id) } },
            onDismissFlag: { library.update(readingID) { $0.setIgnored(true, check: .flag(block.id)) } },
            onCommit: { commit(block) },
            onCancel: { cancelEditing(block) })
    }

    // MARK: - Actions

    private func select(_ block: Block, movingPDF: Bool) {
        selection = block.id
        pdfFocus = PDFFocus(page: block.page, rect: block.bounds, movesView: movingPDF)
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
    }

    private func show(_ item: Reading.CheckItem, in reading: Reading) {
        if let region = item.region {
            selection = nil
            pdfFocus = PDFFocus(page: region.page, rect: region.bounds, movesView: true)
            return
        }
        let block =
            item.blockID.flatMap { id in reading.blocks.first { $0.id == id } }
            ?? reading.blocks.first { $0.page == (item.page ?? 0) }
        if let block {
            select(block, movingPDF: true)
            scrollTarget = block.id
        } else if let page = item.page {
            // A page with no text at all, such as an unreadable scan.
            pdfFocus = PDFFocus(page: page, rect: nil, movesView: true)
        }
    }

    private func startEditing(_ block: Block) {
        draft = block.currentText
        editing = block.id
    }

    private func commit(_ block: Block) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        editing = nil
        if block.addedByUser && text.isEmpty {
            library.update(readingID) { $0.deleteAddedBlock(block.id) }
            return
        }
        library.update(readingID) { $0.setText(text, block: block.id) }
        library.recheck(readingID, page: block.page)
    }

    private func cancelEditing(_ block: Block) {
        editing = nil
        if block.addedByUser && block.text.isEmpty {
            library.update(readingID) { $0.deleteAddedBlock(block.id) }
        }
    }
}

// MARK: - Things to check

private struct ChecksPanel: View {
    let items: [Reading.CheckItem]
    @Binding var isExpanded: Bool
    @Binding var showsIgnored: Bool
    var onShow: (Reading.CheckItem) -> Void
    var onIgnore: (Reading.CheckItem, Bool) -> Void
    var onIgnoreAll: ([Reading.CheckItem]) -> Void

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
                if !ignored.isEmpty {
                    Button(showsIgnored ? "Hide Ignored" : "Show Ignored (\(ignored.count))") { showsIgnored.toggle() }
                        .buttonStyle(.link)
                }
            }
            let shown = (isExpanded ? open : []) + (showsIgnored ? ignored : [])
            if !shown.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(shown) { item in
                            itemRow(item)
                        }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
    }

    private func itemRow(_ item: Reading.CheckItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.message)
                .foregroundStyle(item.isIgnored ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Show Me") { onShow(item) }
            Button(item.isIgnored ? "Check Again" : "Ignore") { onIgnore(item, !item.isIgnored) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))
    }
}

// MARK: - One block

private struct BlockRow: View {
    let block: Block
    let isSelected: Bool
    let isEditing: Bool
    @Binding var draft: String
    let underlinesUnknownWords: Bool
    var onSelect: () -> Void
    var onToggleRemoved: () -> Void
    var onEdit: () -> Void
    var onRevert: () -> Void
    var onAddBelow: () -> Void
    var onDelete: () -> Void
    var onDismissFlag: () -> Void
    var onCommit: () -> Void
    var onCancel: () -> Void

    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                TextField("Type the text to read aloud", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(font)
                    .lineLimit(2...30)
                    .focused($editorFocused)
                    .onSubmit(onCommit)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor))
                    .onAppear { editorFocused = true }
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
                Text(displayText)
                    .font(font)
                    .foregroundStyle(block.isRemoved ? .tertiary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isSelected && !isEditing {
                HStack {
                    Button("Edit Text", action: onEdit)
                    if block.editedText != nil {
                        Button("Undo Edit", action: onRevert)
                    }
                    Button("Add Text Below", action: onAddBelow)
                        .help("Type in text the PDF reading missed")
                    if block.addedByUser {
                        Button("Delete", role: .destructive, action: onDelete)
                    }
                }
                .controlSize(.small)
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

    private var label: String {
        if let reason = block.removalReason { return "Left out: \(reason)" }
        if block.addedByUser { return "Added by you" }
        return block.kind.label
    }

    private var font: Font {
        switch block.kind {
        case .title: return .title2.bold()
        case .heading: return .title3.bold()
        case .quote: return .body.italic()
        case .paragraph, .listItem: return .body
        }
    }

    private var displayText: AttributedString {
        let text = block.currentText
        if text.isEmpty { return AttributedString("(empty)") }
        var attributed = AttributedString(text)
        guard underlinesUnknownWords, !block.isRemoved else { return attributed }
        for range in Quality.unknownWordRanges(in: text) {
            guard let stringRange = Range(range, in: text),
                let attributedRange = Range(stringRange, in: attributed)
            else { continue }
            attributed[attributedRange].underlineStyle = Text.LineStyle(pattern: .solid, color: .red)
        }
        return attributed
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

private struct PDFPane: NSViewRepresentable {
    let url: URL
    let focus: PDFFocus?
    var onClick: (_ page: Int, _ point: CGPoint) -> Void

    final class Coordinator: NSObject, PDFViewDelegate {
        var lastFocus: PDFFocus?
        var highlight: PDFAnnotation?

        // Links in readings would open a web browser; documents stay on the Mac.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ClickablePDFView {
        let view = ClickablePDFView()
        view.document = PDFDocument(url: url)
        view.delegate = context.coordinator
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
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
