import SwiftUI

// Replaced page by page; each page is written in full on its own branch.

struct ChaptersHelp: View {
    var body: some View {
        HelpPage(topic: .chapters, summary: "") {}
    }
}

struct CreatingHelp: View {
    var body: some View {
        HelpPage(topic: .creating, summary: "") {}
    }
}

struct SharingHelp: View {
    var body: some View {
        HelpPage(topic: .sharing, summary: "") {}
    }
}

struct KeyboardHelp: View {
    var body: some View {
        HelpPage(topic: .keyboard, summary: "") {}
    }
}

struct ProblemsHelp: View {
    var body: some View {
        HelpPage(topic: .problems, summary: "") {}
    }
}
