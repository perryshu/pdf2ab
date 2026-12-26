import SwiftUI
import UniformTypeIdentifiers

/// Words the person has told the app are spelled right. They are never underlined, and never
/// make a scanned line look misread.
struct DictionaryView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var newWords = ""
    @State private var searchText = ""
    @State private var choosingFile = false
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Dictionary")
                .font(.title2.bold())
            Text("Words here are never underlined as misspelled. Add names, foreign words and terms your readings use.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TextField("Type or paste words, separated by spaces or commas", text: $newWords)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addTyped)
                Button("Add", action: addTyped)
                    .disabled(Library.dictionaryWords(in: newWords).isEmpty)
            }
            HStack {
                Button("Add Words from a File…") { choosingFile = true }
                    .help("Adds every word in a text file, such as a list of names")
                if let note {
                    Text(note)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                Text(library.dictionary.count == 1 ? "1 word" : "\(library.dictionary.count) words")
                    .font(.headline)
                Spacer()
                TextField("Search", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }
            if library.dictionary.isEmpty {
                Text("No words yet. Select a paragraph in a reading and choose Add to Dictionary, or add words above.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shownWords, id: \.self) { word in
                    HStack {
                        Text(word)
                        Spacer()
                        Button("Remove \(word)", systemImage: "minus.circle") {
                            library.removeFromDictionary([word])
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Remove from the dictionary")
                    }
                }
                .listStyle(.bordered)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520, height: 560)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.plainText, .text]) { result in
            guard case .success(let url) = result else { return }
            addWords(fromFile: url)
        }
    }

    private var shownWords: [String] {
        let words = library.dictionary.sorted()
        let search = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return search.isEmpty ? words : words.filter { $0.contains(search) }
    }

    private func addTyped() {
        let added = library.addToDictionary([newWords])
        note = added == 0 ? "Those words are already in the dictionary." : "Added \(added) \(added == 1 ? "word" : "words")."
        newWords = ""
    }

    private func addWords(fromFile url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            note = "That file could not be read. Save it as plain text and try again."
            return
        }
        let added = library.addToDictionary([text])
        note = added == 0 ? "No new words were found in that file." : "Added \(added) \(added == 1 ? "word" : "words")."
    }
}
