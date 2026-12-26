import Foundation
import Testing

@testable import ReadingAudiobook

@MainActor private func issues(_ url: URL) async throws -> [Quality.Issue] {
    let pages = try await PDFExtractor.extract(from: url)
    return Quality.issues(pages: pages, wordCounts: Quality.wordCounts(of: Cleaner.blocks(from: pages)))
}

private let clean = [
    "Researchers have long argued about the role of schools in rural districts, and the",
    "early surveys of the region were treated as strong evidence for the claim that",
    "attendance rose whenever a railway station opened nearby, although later work",
    "questioned both the sampling and the interpretation of those records. The debate",
    "continued for many years without any clear answer from either side of the argument.",
]

/// The same text with words split and letters swapped, as from a damaged text layer.
private let damaged = [
    "Researchers have lo ng argu ed about the ro le of scho ols in rur al districts, and the",
    "ear ly surv eys of the reg ion were trea ted as str ong evid ence for the cla im that",
    "atte ndance ro se when ever a rail way stat ion ope ned nearby, alth ough la ter work",
    "ques tioned bo th the samp ling and the inter pretation of tho se rec ords. The deb ate",
    "cont inued for ma ny yea rs with out any cle ar ans wer from eit her si de of the argu ment.",
]

@Suite struct QualityTests {
    @MainActor @Test func cleanPDFHasNoIssues() async throws {
        let pages = (0..<3).map { _ in TestPDF.lines(clean, top: 690) }
        #expect(try await issues(try TestPDF.make(pages, name: "quality-clean")).isEmpty)
    }

    @MainActor @Test func damagedTextIsReportedForTheWholeDocument() async throws {
        let pages = (0..<3).map { _ in TestPDF.lines(damaged, top: 690) }
        let found = try await issues(try TestPDF.make(pages, name: "quality-damaged"))
        #expect(found.count == 1)
        #expect(found.first?.pages == [])
        #expect(found.first?.message.hasPrefix("About 1 word in") == true)
    }

    @MainActor @Test func oneBadPageIsNamed() async throws {
        let pages = [clean, clean, damaged, clean, clean, clean, clean, clean].map { TestPDF.lines($0, top: 690) }
        let found = try await issues(try TestPDF.make(pages, name: "quality-one-page"))
        #expect(found.map(\.pages) == [[2]])
        #expect(found.first?.message.hasPrefix("Page 3 has many words") == true)
    }

    @MainActor @Test func unreadTextIsReportedWithItsArea() {
        let area = CGRect(x: 72, y: 300, width: 400, height: 40)
        var pages = (0..<3).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: true) }
        pages[1].unreadRegions = [area]
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.kind) == [.unreadText, .scanned(wholeDocument: true)])
        #expect(found.first?.regions == [Block.Region(page: 1, bounds: area)])
        #expect(found.first?.message.hasPrefix("Page 2 has printed text that could not be read") == true)
    }

    @MainActor @Test func scansGetANote() {
        var pages = (0..<3).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: false) }
        pages[2].usedOCR = true
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.kind) == [.scanned(wholeDocument: false)])
        #expect(found.first?.message.hasPrefix("Page 3 is a scan, so the words") == true)

        let allScanned = pages.map { page in
            var page = page
            page.usedOCR = true
            return page
        }
        #expect(
            Quality.issues(pages: allScanned, wordCounts: [:]).first?.message.hasPrefix("This PDF is a scan") == true)
    }

    /// Lines Vision was unsure of are listed only when they also read as nonsense; short
    /// unsure lines such as page numbers and names are not.
    @MainActor @Test func doubtfulScanLinesAreListedAndClearedWhenFixed() {
        func scanned(_ text: String, _ confidence: Double, y: Double) -> ExtractedLine {
            ExtractedLine(
                text: text, bounds: CGRect(x: 72, y: y, width: 400, height: 12), fontSize: 12, isBold: false, row: 0,
                confidence: confidence)
        }
        let garbled = scanned("hey diesely che loythe arus lighs as frith thomdis an inherent", 0.16, y: 600)
        let nonsense = scanned("rome must noty prefore, himit the extent prophe validity", 0.41, y: 580)
        #expect(Quality.isDoubtful(garbled))
        #expect(Quality.isDoubtful(nonsense))
        #expect(!Quality.isDoubtful(scanned("BRUCE WALTKE", 0.39, y: 0)))
        #expect(!Quality.isDoubtful(scanned("24", 0.2, y: 0)))
        #expect(!Quality.isDoubtful(scanned("the Psalms restify to their influence upon Israel", 0.6, y: 0)))
        #expect(!Quality.isDoubtful(line))

        let page = ExtractedPage(
            index: 0, bounds: CGRect(x: 0, y: 0, width: 612, height: 792), lines: [nonsense, garbled], usedOCR: true)
        let found = Quality.issues(pages: [page], wordCounts: [:]).filter {
            if case .doubtfulLine = $0.kind { return true }
            return false
        }
        // Top of the page first.
        #expect(found.map { $0.kind } == [.doubtfulLine(text: garbled.text), .doubtfulLine(text: nonsense.text)])
        #expect(found.first?.regions?.first?.bounds == garbled.bounds)
        #expect(found.first?.message.hasPrefix("Page 1: this line was hard to read") == true)

        var reading = Reading(
            title: "Scan", pageCount: 1, scannedPages: [0],
            blocks: [
                Block(page: 0, bounds: .zero, fontSize: 12, text: garbled.text, kind: .paragraph),
                Block(page: 0, bounds: .zero, fontSize: 12, text: nonsense.text, kind: .paragraph),
            ],
            issues: found)
        reading.setText("They decided to live as faithful people.", block: reading.blocks[0].id)
        reading.recheck(page: 0, count: Quality.PageCount())
        #expect(reading.issues.map { $0.status } == [.fixed, .open])
        reading.setRemoved(true, block: reading.blocks[1].id)
        reading.recheck(page: 0, count: Quality.PageCount())
        #expect(reading.issues.map { $0.status } == [.fixed, .fixed])
        reading.setRemoved(false, block: reading.blocks[1].id)
        reading.recheck(page: 0, count: Quality.PageCount())
        #expect(reading.issues.map { $0.status } == [.fixed, .open])
    }

    @MainActor @Test func misreadWordsOnScannedPagesAreListedOnceAndFixedEverywhere() {
        var reading = Reading(
            title: "Scan", pageCount: 2, scannedPages: [1],
            blocks: [
                Block(page: 0, bounds: .zero, fontSize: 12, text: "The carth was made.", kind: .paragraph),
                Block(page: 1, bounds: .zero, fontSize: 12, text: "In the carth and the berween.", kind: .paragraph),
                Block(page: 1, bounds: .zero, fontSize: 12, text: "All the carth's people, and mcarth.", kind: .paragraph),
            ],
            issues: [Quality.Issue(kind: .scanned(wholeDocument: false), pages: [1])])
        func checks() -> [Quality.WordCheck] {
            Quality.wordChecks(in: reading.blocks, scannedPages: Set(reading.scannedPages), known: [])
        }

        // Page 0 has a real text layer, so its words are not listed.
        let found = checks()
        #expect(found.map(\.word) == ["carth", "berween", "carth's", "mcarth"])
        #expect(found.first?.page == 1)
        #expect(found.prefix(2).map(\.suggestion) == ["earth", "between"])
        let items = reading.checkItems(for: found)
        #expect(items.first?.message == "Page 2: “carth” may be misread. Did you mean “earth”?")
        #expect(reading.checkItems.first?.isScanNote == true)

        // Changed on scanned pages only, with its endings, but not inside another word.
        #expect(reading.replaceScannedWord("carth", with: "earth") == [1])
        #expect(reading.blocks.map(\.currentText) == [
            "The carth was made.", "In the earth and the berween.", "All the earth's people, and mcarth.",
        ])
        reading.setText("All the earth's people.", block: reading.blocks[2].id)
        #expect(checks().map(\.word) == ["berween"])

        reading.setIgnored(true, check: .word("berween"))
        #expect(reading.checkItems(for: checks()).map(\.isIgnored) == [true])
        #expect(Quality.wordChecks(in: reading.blocks, scannedPages: [1], known: ["berween"]).isEmpty)
    }

    @MainActor @Test func thingsToCheckCombineProblemsAndMisreadWords() {
        var reading = Reading(
            title: "Scan", pageCount: 2, scannedPages: [1],
            blocks: [
                Block(page: 0, bounds: .zero, fontSize: 12, text: "The carth was made.", kind: .paragraph),
                Block(page: 1, bounds: .zero, fontSize: 12, text: "In the carth and the berween.", kind: .paragraph),
            ],
            issues: [
                Quality.Issue(kind: .scanned(wholeDocument: false), pages: [1]),
                Quality.Issue(kind: .damagedPages, pages: [0]),
            ])
        func open(known: Set<String> = []) -> [Reading.CheckItem] {
            reading.allCheckItems(known: known).filter { !$0.isIgnored }
        }

        // The scan note is hidden while there are words to check.
        #expect(open().count == 3)
        #expect(open().allSatisfy { !$0.isScanNote })

        reading.setIgnored(true, check: .word("carth"))
        #expect(open().map(\.word) == [nil, "berween"])

        // With no words left to check, the scan note comes back.
        #expect(open(known: ["berween"]).count == 2)
        #expect(open(known: ["berween"]).first?.isScanNote == true)
    }

    @MainActor @Test func suggestionsOnlyLookLikeMisreadings() {
        #expect(Quality.editDistance(Array("carth"), Array("earth")) == 1)
        #expect(Quality.editDistance(Array("ro"), Array("or")) == 1)
        #expect(Quality.editDistance(Array("choughr"), Array("chugger")) > 2)
        #expect(Quality.suggestion(for: "facher") == "father")
        #expect(Quality.suggestion(for: "choughr") == nil)
    }

    @MainActor @Test func rulesUseThresholdsAndMinimums() {
        let pages = (0..<4).map { ExtractedPage(index: $0, bounds: .zero, lines: [line], usedOCR: false) }
        func count(_ words: Int, _ unknown: Int) -> Quality.PageCount { .init(words: words, unknown: unknown) }

        // A short page full of unusual words, such as an index or a Latin phrase, is not reported.
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(30, 10)]).isEmpty)
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(100, 10)]).map(\.pages) == [[1]])
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 3), 1: count(100, 7)]).isEmpty)
        // A damaged document is reported once, not page by page.
        #expect(Quality.issues(pages: pages, wordCounts: [0: count(300, 30), 1: count(100, 10)]).map(\.pages) == [[]])
    }

    @MainActor @Test func mostlyEmptyScanIsReported() {
        let pages = (0..<5).map { ExtractedPage(index: $0, bounds: .zero, lines: $0 < 2 ? [line] : [], usedOCR: true) }
        let found = Quality.issues(pages: pages, wordCounts: [:])
        #expect(found.map(\.pages) == [[2, 3, 4]])
        #expect(found.first?.message.hasPrefix("Only 2 of 5 pages") == true)
    }

    @Test func pageListsReadNaturally() {
        #expect(Quality.pageList([2]) == "Page 3")
        #expect(Quality.pageList([2, 6]) == "Pages 3 and 7")
        #expect(Quality.pageList([2, 6, 11]) == "Pages 3, 7 and 12")
    }
}

private let line = ExtractedLine(text: "text", bounds: .zero, fontSize: 11, isBold: false, row: 0)
