// Step 2 audiobook check: a text file to an .m4b with chapters.
//
// Lines starting with "# " start a chapter and are read aloud as its heading.
// Paragraphs are separated by blank lines.
//
// Usage: swift run -c release AudiobookCheck <input.txt> <output.m4b> [title]

import AVFoundation
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let voice = "af_heart"
let paragraphPause = 0.6
let beforeHeadingPause = 1.5
let afterHeadingPause = 0.8

struct Section {
    var heading: String
    var paragraphs: [String]
}

func sections(from text: String, defaultHeading: String) -> [Section] {
    var result: [Section] = []
    var paragraph: [String] = []

    func endParagraph() {
        guard !paragraph.isEmpty else { return }
        if result.isEmpty { result.append(Section(heading: defaultHeading, paragraphs: [])) }
        result[result.count - 1].paragraphs.append(paragraph.joined(separator: " "))
        paragraph = []
    }

    for rawLine in text.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("# ") {
            endParagraph()
            result.append(Section(heading: String(line.dropFirst(2)), paragraphs: []))
        } else if line.isEmpty {
            endParagraph()
        } else {
            paragraph.append(line)
        }
    }
    endParagraph()
    return result
}

func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * Double(Speech.sampleRate)))
}

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("Usage: AudiobookCheck <input.txt> <output.m4b> [title]")
    exit(64)
}
let inputURL = URL(fileURLWithPath: arguments[1])
let outputURL = URL(fileURLWithPath: arguments[2])
let title = arguments.count > 3 ? arguments[3] : inputURL.deletingPathExtension().lastPathComponent

guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
else {
    print("Could not find the Application Support folder.")
    exit(1)
}
let modelsFolder = appSupport.appendingPathComponent("ReadingAudiobook/Models", isDirectory: true)

// Keep the Mac awake while generating.
let activity = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .idleSystemSleepDisabled], reason: "Creating an audiobook")
defer { ProcessInfo.processInfo.endActivity(activity) }

do {
    let text = try String(contentsOf: inputURL, encoding: .utf8)
    let parts = sections(from: text, defaultHeading: title)
    guard !parts.isEmpty else {
        print("The text file is empty. Add some text and try again.")
        exit(1)
    }

    try FileManager.default.createDirectory(at: modelsFolder, withIntermediateDirectories: true)
    let speech = Speech(modelsFolder: modelsFolder, voice: voice)
    try await speech.load()

    // Each chapter is a list of clips (speech and silence). Kept in memory for
    // this check; the app will cache clips on disk so generation can resume.
    var chapterClips: [[[Float]]] = []
    var failures: [String] = []
    let start = Date()
    let total = parts.reduce(0) { $0 + 1 + $1.paragraphs.count }
    var done = 0

    for (index, part) in parts.enumerated() {
        var clips: [[Float]] = []
        for (paragraphIndex, line) in ([part.heading] + part.paragraphs).enumerated() {
            let isHeading = paragraphIndex == 0
            if isHeading, index > 0 { clips.append(silence(beforeHeadingPause)) }
            // Retry once, then report; never skip a failed chunk silently.
            var samples: [Float]?
            for attempt in 1...2 {
                do {
                    samples = try await speech.samples(for: line)
                    break
                } catch {
                    print("Attempt \(attempt) failed for \"\(line.prefix(60))\": \(error.localizedDescription)")
                }
            }
            if let samples { clips.append(samples) } else { failures.append(line) }
            clips.append(silence(isHeading ? afterHeadingPause : paragraphPause))
            done += 1
            print("Spoke \(done) of \(total)")
        }
        chapterClips.append(clips)
    }

    guard failures.isEmpty else {
        print("These parts could not be read aloud, so no audiobook was saved:")
        failures.forEach { print("  - \($0)") }
        exit(1)
    }
    print("Speech took \(String(format: "%.1f", Date().timeIntervalSince(start))) s")

    let chapters = zip(parts, chapterClips).map { part, clips in
        AudiobookWriter.Chapter(title: part.heading, sampleCount: clips.reduce(0) { $0 + $1.count })
    }
    let writer = try AudiobookWriter(
        url: outputURL, title: title, author: "Reading Audiobook", sampleRate: Speech.sampleRate, chapters: chapters)
    do {
        for clip in chapterClips.joined() { try await writer.append(clip) }
        try await writer.finish()
    } catch {
        writer.cancel()
        throw error
    }

    // Read the file back the way a player would.
    let asset = AVURLAsset(url: outputURL)
    let duration = try await asset.load(.duration)
    let tracks = try await asset.load(.tracks)
    let locales = try await asset.load(.availableChapterLocales)
    var groups: [AVTimedMetadataGroup] = []
    if let locale = locales.first {
        groups = try await asset.loadChapterMetadataGroups(withTitleLocale: locale, containingItemsWithCommonKeys: [])
    }
    let metadata = try await asset.load(.commonMetadata)
    let assetTitle = try await AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierTitle)
        .first?.load(.stringValue)

    print("Wrote \(outputURL.path)")
    print("Title: \(assetTitle ?? "(none)")")
    print(String(format: "Duration: %.1f s", duration.seconds))
    for track in tracks {
        let rate = try await track.load(.estimatedDataRate)
        print("Track \(track.trackID): \(track.mediaType.rawValue), \(Int(rate / 1000)) kbps")
    }
    print("Chapter locales: \(locales.map(\.identifier))")
    for group in groups {
        let name = try await AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle)
            .first?.load(.stringValue)
        print(String(format: "Chapter at %7.2f s: %@", group.timeRange.start.seconds, name ?? "(untitled)"))
    }
    guard groups.count == parts.count else {
        print("FAIL: expected \(parts.count) chapters, found \(groups.count).")
        exit(2)
    }
    print("OK")
} catch {
    print("Could not create the audiobook: \(error.localizedDescription)")
    exit(1)
}
