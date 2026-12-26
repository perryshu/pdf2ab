import SwiftUI
import UniformTypeIdentifiers

/// Adding a PDF and opening one added before.
struct LibraryView: View {
    @Environment(Library.self) private var library
    var onOpen: (UUID) -> Void

    @State private var choosingFile = false
    @State private var importTask: Task<Void, Never>?
    @State private var importingTitle: String?
    @State private var pagesDone = 0
    @State private var pageTotal = 0
    @State private var errorMessage: String?
    @State private var isDropTargeted = false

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
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result { startImport(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard importingTitle == nil, let url = urls.first(where: { $0.pathExtension.lowercased() == "pdf" })
            else { return false }
            startImport(url)
            return true
        } isTargeted: {
            isDropTargeted = $0
        }
        .alert(
            "Couldn’t add the PDF",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var addArea: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Button("Add PDF…") { choosingFile = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
            Text("or drag a PDF here")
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
            Text("Reading “\(title)”")
                .font(.headline)
            if pageTotal > 0 {
                ProgressView(value: Double(pagesDone), total: Double(pageTotal))
                Text("Page \(min(pagesDone + 1, pageTotal)) of \(pageTotal)")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }
            Button("Cancel") { importTask?.cancel() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary))
    }

    private var readingList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your readings")
                .font(.title3.bold())
            List(library.readings) { reading in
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
                            Text("\(reading.pageCount) pages · added \(reading.added.formatted(date: .abbreviated, time: .omitted))")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func startImport(_ url: URL) {
        importingTitle = Reading.title(fromFileName: url.deletingPathExtension().lastPathComponent)
        pagesDone = 0
        pageTotal = 0
        importTask = Task {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let id = try await library.importPDF(at: url) { done, total in
                    pagesDone = done
                    pageTotal = total
                }
                importingTitle = nil
                onOpen(id)
            } catch is CancellationError {
                importingTitle = nil
            } catch {
                importingTitle = nil
                errorMessage = error.localizedDescription
            }
        }
    }
}
