import SwiftUI

// Replaced page by page; each page is written in full on its own branch.

struct LibraryHelp: View {
    var body: some View {
        HelpPage(topic: .library, summary: "") {}
    }
}

struct ReviewHelp: View {
    var body: some View {
        HelpPage(topic: .review, summary: "") {}
    }
}

struct ChecksHelp: View {
    var body: some View {
        HelpPage(topic: .checks, summary: "") {}
    }
}

struct FixingWordsHelp: View {
    var body: some View {
        HelpPage(topic: .fixingWords, summary: "") {}
    }
}
