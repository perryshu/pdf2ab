import SwiftUI

@main
struct ReadingAudiobookApp: App {
    @State private var library = Library()
    @State private var preview = SpeechPreview()
    @State private var help = HelpCenter()

    var body: some Scene {
        // One window: there is only ever one thing to look at.
        Window("Reading Audiobook", id: "main") {
            ContentView()
                .environment(library)
                .environment(preview)
                .environment(help)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { HelpCommands() }

        Window("Reading Audiobook Help", id: "help") {
            HelpView()
                .environment(library)
                .environment(preview)
                .environment(help)
        }
        .defaultSize(width: 1000, height: 720)

        Settings {
            SettingsView()
                .environment(library)
        }
    }
}

struct ContentView: View {
    @Environment(Library.self) private var library
    @State private var openReading: UUID?
    @State private var exporting = false

    var body: some View {
        @Bindable var library = library
        Group {
            if let id = openReading, library.reading(id) != nil {
                if exporting {
                    ExportView(readingID: id) { exporting = false }
                } else {
                    ReviewView(readingID: id, onClose: { openReading = nil }, onCreate: { exporting = true })
                }
            } else {
                LibraryView {
                    exporting = false
                    openReading = $0
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                CornerSettingsButton()
                HelpButton(topic: helpTopic)
            }
            .padding(10)
        }
        .alert(
            "Couldn’t save",
            isPresented: Binding(get: { library.saveError != nil }, set: { if !$0 { library.saveError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(library.saveError ?? "")
        }
    }

    /// The help topic for the screen showing.
    private var helpTopic: HelpTopic {
        guard let id = openReading, library.reading(id) != nil else { return .welcome }
        return exporting ? .creating : .review
    }
}
