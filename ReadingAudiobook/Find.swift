import SwiftUI

/// Finding words in a reading's text, for the find bar in Review.
enum Find {
    struct Match: Equatable {
        var blockID: UUID
        /// Where it is in the block's current text, in UTF-16 offsets.
        var range: NSRange
    }

    /// Every copy of `query` in the blocks' current text, in reading order, ignoring case
    /// and accents. Left-out blocks are searched too, since Review shows them.
    static func matches(of query: String, in blocks: [Block]) -> [Match] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        // The same order Review lists them in: by page, then as stored.
        let ordered = blocks.enumerated().sorted { ($0.element.page, $0.offset) < ($1.element.page, $1.offset) }
        var found: [Match] = []
        for (_, block) in ordered {
            let text = block.currentText as NSString
            var start = 0
            while start < text.length {
                let range = text.range(
                    of: query, options: [.caseInsensitive, .diacriticInsensitive],
                    range: NSRange(location: start, length: text.length - start))
                guard range.location != NSNotFound, range.length > 0 else { break }
                found.append(Match(blockID: block.id, range: range))
                start = NSMaxRange(range)
            }
        }
        return found
    }
}

/// The bar above Review's text for finding words. Return goes to the next match,
/// Shift-Return to the one before, and Escape closes it.
struct FindBar: View {
    @Binding var query: String
    var isFocused: FocusState<Bool>.Binding
    let count: Int
    let current: Int?
    let currentIsLeftOut: Bool
    var onNext: () -> Void
    var onPrevious: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Find in the text", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused(isFocused)
                .onSubmit {
                    if NSEvent.modifierFlags.contains(.shift) { onPrevious() } else { onNext() }
                }
                .onExitCommand(perform: onClose)
            Text(status)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Button(action: onPrevious) { Image(systemName: "chevron.up") }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(count == 0)
                .help("Previous match (⇧⌘G)")
            Button(action: onNext) { Image(systemName: "chevron.down") }
                .keyboardShortcut("g")
                .disabled(count == 0)
                .help("Next match (⌘G)")
            Button("Done", action: onClose)
                .help("Close the find bar")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var status: String {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        guard count > 0 else { return "Not found" }
        guard let current else { return count == 1 ? "1 found" : "\(count) found" }
        return "\(current + 1) of \(count)" + (currentIsLeftOut ? " · left out" : "")
    }
}
