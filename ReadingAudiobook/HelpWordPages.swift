import SwiftUI

// Replaced page by page; each page is written in full on its own branch.

struct DictionaryHelp: View {
    var body: some View {
        HelpPage(topic: .dictionary, summary: "") {}
    }
}

struct NamesHelp: View {
    var body: some View {
        HelpPage(topic: .names, summary: "") {}
    }
}

struct FindingHelp: View {
    var body: some View {
        HelpPage(topic: .finding, summary: "") {}
    }
}

struct VoiceHelp: View {
    var body: some View {
        HelpPage(topic: .voice, summary: "") {}
    }
}
