import Foundation
import PDFKit
import Testing

@testable import ReadingAudiobook

private func blocks(_ url: URL) async throws -> [Block] {
    Cleaner.blocks(from: try await PDFExtractor.extract(from: url))
}

private func spoken(_ blocks: [Block]) -> String {
    Cleaner.spokenText(of: blocks)
}

@Suite struct ExtractionTests {
    @Test func repeatedHeadersFootersAndPageNumbersAreRemoved() async throws {
        var pages: [[TextRun]] = []
        var bodies: [String] = []
        for index in 0..<4 {
            let n = index + 1
            let lines = [
                "This is page \(n), whose body text talks about sociology and",
                "research methods in a long sentence that continues on",
                "the next line and ends here on page number \(n).",
            ]
            bodies.append(lines.joined(separator: " "))
            // Left and right pages carry different running heads, as in a printed book.
            let header =
                index.isMultiple(of: 2)
                ? TextRun(text: "Introduction to Sociology", x: 72, y: 750, size: 9)
                : TextRun(text: "Chapter 2: Research Methods", x: 420, y: 750, size: 9)
            pages.append(
                [header]
                    + TestPDF.lines(lines, top: 690)
                    + [
                        TextRun(text: "SOC 101 Course Reader, Spring 2026, sheet \(n + 11)", x: 72, y: 40, size: 9),
                        TextRun(text: "\(n)", x: 520, y: 40, size: 9),
                    ])
        }
        let result = try await blocks(try TestPDF.make(pages, name: "headers"))
        let text = spoken(result)

        for body in bodies { #expect(text.contains(body)) }
        #expect(!text.contains("Introduction to Sociology"))
        #expect(!text.contains("Research Methods\n"))
        #expect(!text.contains("Chapter 2"))
        #expect(!text.contains("SOC 101"))
        let removals = Set(result.compactMap(\.removal))
        #expect(removals == [.header, .footer, .pageNumber])
        #expect(result.filter { $0.removal == .pageNumber }.count == 4)
    }

    @Test func romanNumeralPageNumbersAreRemoved() async throws {
        let pages = ["i", "ii", "iii"].map { numeral in
            TestPDF.lines(["A preface paragraph that is long enough to count as text."], top: 690)
                + [TextRun(text: numeral, x: 300, y: 40, size: 9)]
        }
        let result = try await blocks(try TestPDF.make(pages, name: "roman"))
        #expect(result.filter { $0.removal == .pageNumber }.map(\.text) == ["i", "ii", "iii"])
    }

    @Test func marginTextOnOnePageIsKeptAndFlagged() async throws {
        let page =
            [TextRun(text: "Draft, do not cite", x: 72, y: 750, size: 9)]
            + TestPDF.lines(["The only page of this reading has a paragraph of real body text."], top: 690)
        let result = try await blocks(try TestPDF.make([page], name: "single-margin"))
        let draft = try #require(result.first { $0.text == "Draft, do not cite" })
        #expect(!draft.isRemoved)
        #expect(draft.flag != nil)
    }

    @Test func footnotesAndTheirMarkersAreRemoved() async throws {
        let lastLine = "were treated as strong evidence."
        let lastWidth = TestPDF.width(of: lastLine)
        let page =
            TestPDF.lines(
                [
                    "Researchers have long argued about the role of schools, and",
                    "the early surveys of rural districts in the region",
                    lastLine,
                ], top: 690)
            + [
                TextRun(text: "1", x: 72 + lastWidth + 0.5, y: 690 - 28 + 4, size: 7),
                TextRun(text: "1 Smith, J. (2019). Methods of Social Research. Oxford University Press.", x: 72, y: 110, size: 8),
                TextRun(text: "2 A second note about the sampling frame.", x: 72, y: 100, size: 8),
            ]
        let result = try await blocks(try TestPDF.make([page], name: "footnotes"))
        let text = spoken(result)

        #expect(text.contains("in the region were treated as strong evidence."))
        #expect(!text.contains("evidence.1"))
        #expect(!text.contains("Oxford"))
        let notes = result.filter { $0.removal == .footnote }
        #expect(notes.count == 2)
        #expect(notes.first?.text.hasPrefix("1 Smith") == true)
    }

    @Test func twoColumnsAreReadLeftThenRight() async throws {
        let left = [
            "Left column opens the argument with",
            "a claim about how cities grew during",
            "the nineteenth century and how the",
            "railways changed where people could",
            "live, work, and trade with each other,",
            "and the argument",
        ]
        let right = [
            "continues in the right column with",
            "evidence from census records that",
            "show steady growth in every town",
            "near a station and a slow decline",
            "in towns the lines passed by, which",
            "is where the section ends.",
        ]
        let page =
            [TextRun(text: "Two Column Reading Title Example", x: 72, y: 720, size: 18, bold: true)]
            + TestPDF.lines(left, x: 72, top: 680) + TestPDF.lines(right, x: 320, top: 680)
        let result = try await blocks(try TestPDF.make([page], name: "two-columns"))
        let kept = result.filter { !$0.isRemoved }

        #expect(kept.first?.kind == .title)
        #expect(kept.count == 2)
        #expect(spoken(result) == "Two Column Reading Title Example\n\n" + (left + right).joined(separator: " "))
    }

    @Test func hyphenatedLineBreaksAreRepaired() async throws {
        let page = TestPDF.lines(
            [
                "The study collected infor-",
                "mation about how well-",
                "known authors wrote. A well-known example is common.",
            ], top: 690)
        let result = try await blocks(try TestPDF.make([page], name: "hyphens"))
        #expect(
            spoken(result)
                == "The study collected information about how well-known authors wrote. A well-known example is common.")
    }

    @Test func paragraphSplitAcrossPagesIsJoined() async throws {
        let first =
            TestPDF.lines(
                [
                    "The survey reached every household in the district, and",
                    "the results of the survey were",
                ], top: 690) + [TextRun(text: "1", x: 300, y: 40, size: 9)]
        let second =
            TestPDF.lines(["consistent with the earlier findings from the census."], top: 690)
            + [TextRun(text: "2", x: 300, y: 40, size: 9)]
        let result = try await blocks(try TestPDF.make([first, second], name: "across-pages"))
        #expect(
            spoken(result)
                == "The survey reached every household in the district, and the results of the survey were consistent with the earlier findings from the census."
        )
    }

    @Test func headingsListsAndQuotesAreKept() async throws {
        var runs = [TextRun(text: "Background", x: 72, y: 700, size: 14, bold: true)]
        runs += TestPDF.lines(["The project began with three questions about local history."], top: 676)
        runs += TestPDF.lines(["• Who settled the valley first?", "• Why did the mill close?"], top: 650)
        runs += TestPDF.lines(
            [
                "We remember the river as it was, not as it is, and",
                "we tell the story the way our parents told it.",
            ], x: 120, top: 610)
        runs += TestPDF.lines(["The answers came from letters and interviews."], top: 570)
        let result = try await blocks(try TestPDF.make([runs], name: "kinds"))

        #expect(result.map(\.kind) == [.heading, .paragraph, .listItem, .listItem, .quote, .paragraph])
        #expect(result.allSatisfy { !$0.isRemoved })
    }

    @Test func tablesAndCaptionsAreRemovedButBodyIsKept() async throws {
        var runs = TestPDF.lines(["Table 1: Survey responses by group."], top: 700)
        for (index, row) in [["Group", "Mean", "Count"], ["Rural", "4.2", "118"], ["Urban", "3.9", "240"]].enumerated() {
            let y = 680 - Double(index) * 14
            runs += [
                TextRun(text: row[0], x: 72, y: y), TextRun(text: row[1], x: 250, y: y),
                TextRun(text: row[2], x: 400, y: y),
            ]
        }
        runs += TestPDF.lines(["Rural respondents rated the service slightly higher overall."], top: 620)
        let result = try await blocks(try TestPDF.make([runs], name: "table"))

        #expect(spoken(result) == "Rural respondents rated the service slightly higher overall.")
        #expect(result.first?.removal == .table)
        #expect(result.contains { $0.removal == .table && $0.text.contains("Urban") })
    }

    /// Printed lines missing from what was read are found on the page image; a fully read
    /// scan has none.
    @Test func unreadLinesOnAScanAreFound() async throws {
        let runs = TestPDF.lines(
            [
                "The first line of this scanned page is read without trouble.",
                "A second line follows it with more of the same ordinary prose.",
                "The third line is the one we pretend the recognizer skipped.",
                "A fourth line closes the paragraph and the page as a whole.",
            ], top: 690, size: 12, leading: 18)
        let url = try TestPDF.makeScan(runs, name: "unread-scan")
        let pages = try await PDFExtractor.extract(from: url)
        #expect(pages.first?.unreadRegions == [])

        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        let image = try #require(
            page.thumbnail(of: CGSize(width: box.width * 4, height: box.height * 4), for: .mediaBox)
                .cgImage(forProposedRect: nil, context: nil, hints: nil))
        let read = try #require(pages.first?.lines).filter { !$0.text.contains("third") }.map(\.bounds)
        let unread = PDFExtractor.unreadTextRegions(in: image, pageSize: box.size, read: read)
        let third = runs[2]
        #expect(unread.count == 1)
        #expect(unread.first.map { $0.minY < third.y + 6 && $0.maxY > third.y } == true)
    }

    /// A scan that OCR software already gave a hidden text layer is still a scan: its text
    /// is kept, but its words may be misread like any other scan.
    @Test func scanWithHiddenTextCountsAsScanned() async throws {
        let runs = TestPDF.lines(
            [
                "This page was scanned and then read by other software.",
                "Its words sit invisibly over the picture of the page.",
            ], top: 690)
        let scan = try await PDFExtractor.extract(from: try TestPDF.makeScan(runs, name: "ocr-layer", hiddenText: true))
        #expect(scan.first?.usedOCR == false)
        #expect(scan.first?.isScan == true)
        #expect(scan.first?.lines.first?.text.hasPrefix("This page was scanned") == true)

        // A text page with a figure on it is not a scan, even a large figure, because the text is beside it.
        let figure = try await PDFExtractor.extract(
            from: try TestPDF.makeScan(runs, name: "figure", hiddenText: true, imageSize: CGSize(width: 200, height: 150)))
        #expect(figure.first?.isScan == false)
        let besideText = TestPDF.lines(
            [
                "The body of this page is printed below a large figure,",
                "so its words are beside the picture and not on top of it.",
            ], top: 150)
        let largeFigure = try await PDFExtractor.extract(
            from: try TestPDF.makeScan(
                besideText, name: "large-figure", hiddenText: true, imageSize: CGSize(width: 468, height: 520)))
        #expect(largeFigure.first?.isScan == false)
        let text = try await PDFExtractor.extract(from: try TestPDF.make([runs], name: "plain-text"))
        #expect(text.first?.isScan == false)
    }

    @Test func scannedPageIsReadWithOCR() async throws {
        let runs = TestPDF.lines(
            [
                "This page was scanned from a printed book.",
                "Optical character recognition reads it aloud.",
            ], top: 690, size: 14, leading: 20)
        let result = try await blocks(try TestPDF.makeScan(runs, name: "scan"))
        let text = spoken(result).lowercased()

        #expect(result.allSatisfy { $0.fromOCR })
        #expect(text.contains("scanned from a printed book"))
        #expect(text.contains("optical character recognition"))
    }

    /// A web page printed from a browser: the header sits close above the first body line,
    /// which is itself inside the top margin.
    @Test func browserHeaderAboveBodyInMarginIsRemoved() async throws {
        func page(_ n: Int, _ body: [String]) -> [TextRun] {
            [
                TextRun(text: "The Glory of the Coming Lord | Online Library", x: 18, y: 768, size: 7),
                TextRun(text: "10/2/17, 1:01 PM", x: 538, y: 768, size: 7),
            ]
                + TestPDF.lines(body, x: 46, top: 733, size: 15, leading: 22)
                + [
                    TextRun(text: "http://example.org/the-glory-of-the-coming-lord/", x: 18, y: 20, size: 7),
                    TextRun(text: "Page \(n) of 2", x: 545, y: 20, size: 7),
                ]
        }
        let first = ["On the first Easter morning they needed to know more", "than the fact of the"]
        let second = ["empty tomb and of the angels reported by the women.", "‘I will be their God and David will be prince.’ (Ez 34:24)."]
        let result = try await blocks(try TestPDF.make([page(1, first), page(2, second)], name: "browser"))

        #expect(spoken(result) == (first + [second[0]]).joined(separator: " ") + " " + second[1])
        #expect(result.filter { $0.removal == .header }.count == 4)
        #expect(result.filter { $0.removal == .footer }.count == 2)
        #expect(result.filter { $0.removal == .pageNumber }.count == 2)
    }

    @Test func browserSuperscriptMarkersAreRemoved() async throws {
        let line = "Jacob stood beside him (the reading in the margin)."
        let page =
            TestPDF.lines([line + "     Because the Lord stood there."], top: 690, size: 15) + [
                TextRun(text: "1", x: 72 + TestPDF.width(of: line, size: 15) + 0.3, y: 696, size: 12.5)
            ]
        let result = try await blocks(try TestPDF.make([page], name: "browser-sup"))
        #expect(!spoken(result).contains("margin).1"))
    }

    @Test func hyphensThatAreDashesOrBeforeCapitalsAreKept() async throws {
        let page = TestPDF.lines(
            [
                "They asked God to go with a sinful people-",
                "yet not to destroy them. The people waited for a Priest-",
                "King, and yet they did not know him.",
            ], top: 690)
        let result = try await blocks(try TestPDF.make([page], name: "dash-hyphens"))
        #expect(
            spoken(result)
                == "They asked God to go with a sinful people-yet not to destroy them. The people waited for a Priest-King, and yet they did not know him."
        )
    }

    @Test func wrappedTitleStaysOneBlock() async throws {
        let page =
            TestPDF.lines(
                ["The Glory of the Coming Lord:", "Discovering Christ by Edmund P.", "Clowney"], top: 700, size: 30,
                leading: 36)
            + TestPDF.lines(
                [
                    "In southern California, where snow may be seen only on the",
                    "peaks of the distant mountains, Santa rides a sleigh across",
                    "the roof tiles of a Spanish hacienda every December night.",
                ], top: 580, size: 15, leading: 22)
        let result = try await blocks(try TestPDF.make([page], name: "wrapped-title"))
        #expect(result.first?.kind == .title)
        #expect(result.first?.text == "The Glory of the Coming Lord: Discovering Christ by Edmund P. Clowney")
        #expect(result.count == 2)
    }

    @Test func numberedNoteKeepsItsNumber() async throws {
        let page =
            [TextRun(text: "1.", x: 72, y: 690, size: 15)]
            + TestPDF.lines(
                ["The word for dwell is really tented, an allusion to the", "tabernacle in the passage John cites."],
                x: 110, top: 690, size: 15, leading: 22)
        let result = try await blocks(try TestPDF.make([page], name: "numbered-note"))
        #expect(
            spoken(result) == "1. The word for dwell is really tented, an allusion to the tabernacle in the passage John cites.")
        #expect(result.first?.kind == .listItem)
    }

    /// Body lines with and without descenders, scanned slightly crooked, stay one paragraph.
    @Test func tiltedScanKeepsParagraphsTogether() async throws {
        let body = [
            "The prophets looked for a day when the Lord would gather",
            "His people from every nation under heaven and bring them",
            "home to the land He had promised to their fathers. Then",
            "the nations would come to the light of the mountain of",
            "the Lord and learn His ways, and walk in His paths for",
            "ever, as the word of the Lord went out from Jerusalem.",
        ]
        let runs =
            [TextRun(text: "The Hope of the Prophets", x: 72, y: 700, size: 22)]
            + TestPDF.lines(body, top: 650, size: 14, leading: 19)
        let result = try await blocks(try TestPDF.makeScan(runs, name: "tilted-scan", tilt: 0.9))
        let kept = result.filter { !$0.isRemoved }

        #expect(kept.count == 2)
        #expect(kept.first?.kind == .heading || kept.first?.kind == .title)
        #expect(kept.last?.kind == .paragraph)
        #expect(kept.last?.text.lowercased().hasSuffix("went out from jerusalem.") == true)
    }

    /// A scanned book's text layer printed at a smaller scale on one page is still body text.
    @Test func pageAtSmallerScaleKeepsItsBody() async throws {
        let sentence = "The kingdom of God is one of the most central concepts in the history of revelation"
        func page(size: Double) -> [TextRun] {
            TestPDF.lines((0..<14).map { "\(sentence) \($0)" }, top: 690, size: size, leading: size * 1.25)
        }
        let result = try await blocks(try TestPDF.make([page(size: 11), page(size: 9.5)], name: "page-scales"))
        #expect(!result.contains { $0.removal == .footnote })
        #expect(spoken(result).components(separatedBy: sentence).count == 29)
    }

    /// A scan's heading sized close to the body, with no gap before the indented first line
    /// of the next paragraph, is still its own heading.
    @Test func closeSizedHeadingAboveIndentedParagraphIsSplitOff() async throws {
        let before = [
            "examine these four themes in the Primary History and how they are interpreted",
            "in the New Testament, which is the subject of the remainder of this paper.",
        ]
        let after = [
            "Genesis sometimes uses the metaphor of seed for human offspring. Fundamental",
            "to that metaphor is the notion of reproduction after its kind, so that just as",
            "the seed of plants and trees produce according to their kind, human seed grows.",
        ]
        var runs = TestPDF.lines(before, top: 700)
        runs.append(TextRun(text: "First Motif: The People of God's Kingdom", x: 72, y: 670, size: 12))
        runs += TestPDF.lines(after, top: 657)
        runs[runs.count - 3].x = 84
        let result = try await blocks(try TestPDF.make([runs], name: "close-heading"))
        #expect(result.map(\.text).contains("First Motif: The People of God's Kingdom"))
        #expect(result.first { $0.text.hasPrefix("First Motif") }?.kind == .heading)
        #expect(result.contains { $0.text.hasPrefix("Genesis sometimes") && $0.kind == .paragraph })
    }

    /// Notes a scan sizes close to the document's body are still notes when they are
    /// clearly smaller than the text above them on the page.
    @Test func notesSmallerThanTheTextAboveAreRemoved() async throws {
        let sentence = "The kingdom of God is one of the most central concepts in revelation"
        var runs = TestPDF.lines((0..<8).map { "\(sentence) \($0)." }, top: 500, size: 11)
        runs += TestPDF.lines((0..<6).map { "\(sentence) part \($0)." }, top: 384, size: 13, leading: 16)
        runs += TestPDF.lines([
            "11. Bruce Waltke, Theonomy in Relation to Dispensational Theologies,",
            "in A Reformed Critique of Theonomy, Grand Rapids: Academic, 1990.",
        ], top: 270, size: 10.8)
        let result = try await blocks(try TestPDF.make([runs], name: "noisy-notes"))
        #expect(result.contains { $0.text.hasPrefix("11. Bruce Waltke") && $0.removal == .footnote })
        #expect(spoken(result).contains("part 5."))
    }

    /// Only lines with every main word capitalized count as title case.
    @Test func titleCaseIsRecognized() {
        #expect(Cleaner.isTitleCase("First Motif: The People of God's Kingdom"))
        #expect(Cleaner.isTitleCase("Reformed Theological Seminary and Regent College"))
        #expect(!Cleaner.isTitleCase("the remainder of the paper I will examine"))
        #expect(!Cleaner.isTitleCase("Genesis sometimes uses the metaphor"))
        #expect(!Cleaner.isTitleCase("Amen"))
    }

    /// OCR text layers vary sizes line to line; a sentence running on is the same block.
    @Test func sizeJitterInsideASentenceStaysOneBlock() async throws {
        let page = [
            TextRun(text: "It cannot be said with the same stress that in the", x: 72, y: 690, size: 10),
            TextRun(text: "consciousness of the Church the concept of the Kingdom", x: 72, y: 676, size: 11.5),
            TextRun(text: "has always held such a central place in its teaching.", x: 72, y: 662, size: 10),
        ]
        let result = try await blocks(try TestPDF.make([page], name: "size-jitter"))
        #expect(result.count == 1)
        #expect(result.first?.kind == .paragraph)
    }

    /// OCR text layers mark lines bold at random; a bold line in the middle of a sentence
    /// stays in its paragraph, while a short bold line on its own is still a heading.
    @Test func randomBoldLineStaysInParagraph() async throws {
        let body = [
            "This view is defended with great determination by the Swedish Bishop",
            "Anders Nygren in his very valuable commentary on the Epistle to the",
            "Romans, and it has been followed by many other writers since then.",
        ]
        var runs = [TextRun(text: "A Short Heading", x: 72, y: 700, size: 11, bold: true)]
        for (index, text) in body.enumerated() {
            runs.append(TextRun(text: text, x: 72, y: 670 - Double(index) * 14, size: 11, bold: index == 1))
        }
        let result = try await blocks(try TestPDF.make([runs], name: "random-bold"))

        #expect(result.map(\.kind) == [.heading, .paragraph])
        #expect(result.last?.text.hasSuffix("many other writers since then.") == true)
    }

    /// A running head is found when a scan misreads a letter of it or fuses the page number
    /// onto it.
    @Test func runningHeadVariantsOnScansAreRemoved() async throws {
        let heads = [
            [TextRun(text: "KINGDOM OF GOD ACCORDING TO THE GOSPELS", x: 180, y: 740, size: 8)],
            [TextRun(text: "KINGDOM OF GOD ACCORDING TO THE GOSPELS", x: 180, y: 740, size: 8)],
            [TextRun(text: "KINODOM OF GOD ACCORDING TO THE GOSPELS", x: 180, y: 740, size: 8)],
            [TextRun(text: "KINGDOM OF GOD ACCORDING TO THE GOSPELS 19", x: 180, y: 740, size: 8)],
        ]
        let body = TestPDF.lines(
            [
                "The parables speak of a seed that is very small at first, but the tree",
                "becomes very great, and the birds lodge in its branches and people seek",
                "shelter under its leaves, for the Kingdom does not keep aloof from the world.",
            ], top: 700, size: 11)
        let result = try await blocks(try TestPDF.make(heads.map { $0 + body }, name: "running-head-variants"))

        #expect(result.filter { $0.text.contains("ACCORDING") }.allSatisfy { $0.removal == .header })
        #expect(result.filter { !$0.isRemoved }.count == 4)
    }

    /// A scan's page number read with a speck ("'73") on a page that starts mid-sentence:
    /// the number is left out and the sentence continues the paragraph on the page before.
    @Test func speckledPageNumberDoesNotSwallowContinuedParagraph() async throws {
        let first = TestPDF.lines(
            [
                "The law in its relationship with the Cross and the Spirit is not",
                "treated in the same way by every writer, as if the law represents the",
            ], top: 200, size: 12, leading: 16)
        let second =
            [TextRun(text: "'73", x: 500, y: 730, size: 7)]
            + TestPDF.lines(
                [
                    "condemnation of the former aeon, the age of the world and of the",
                    "flesh. If we read the Old Testament we notice that the law rests",
                    "on the foundation of grace as the principle of the covenant.",
                ], top: 690, size: 12, leading: 16)
        let result = try await blocks(try TestPDF.make([first, second], name: "speckled-page-number"))
        let kept = result.filter { !$0.isRemoved }

        #expect(result.contains { $0.removal == .pageNumber && $0.text == "'73" })
        #expect(kept.count == 1)
        #expect(kept.first?.text.contains("represents the condemnation of the former aeon") == true)
        // The part on the second page can be clicked too.
        #expect(kept.first?.continuations?.map(\.page) == [1])
    }

    @Test func listItemContinuesOnNextPageAndTightMarkerIsAList() async throws {
        let first = TestPDF.lines(
            [
                "1. God's People. We have seen that this theme begins with Adam,",
                "not Israel, and that in Eden God dwelt with His people while",
            ], top: 150, size: 12, leading: 16)
        let second = TestPDF.lines(
            [
                "they lived in His presence and obeyed His word.",
                "2.God's Place. Israel's hope was to return to Zion.",
            ], top: 690, size: 12, leading: 16)
        let result = try await blocks(try TestPDF.make([first, second], name: "list-across-pages"))
        #expect(result.map(\.kind) == [.listItem, .listItem])
        #expect(result.first?.text.hasSuffix("obeyed His word.") == true)
    }

    /// Notes under a gap, one of them measured at body size as OCR sometimes does.
    @Test func numberedNotesBelowAGapAreFootnotes() async throws {
        let body = (0..<20).map { "Body text line \($0) continues the argument of the chapter at some length" }
        let page =
            TestPDF.lines(body, top: 690, size: 12, leading: 15)
            + [
                TextRun(text: "1. Ps. 22:29; 103:19; 145:11-13; Obad. 21; Dan. 2:44.", x: 72, y: 340, size: 9.5),
                TextRun(text: "2. Paul Drake, The Kingdom of God in the Old Testament,", x: 72, y: 327, size: 12),
                TextRun(text: "ed. Wendell Willis (Peabody: Hendrickson, 1987), 67-79.", x: 72, y: 314, size: 9.5),
                TextRun(text: "3. Ibid., 71.", x: 72, y: 301, size: 9.5),
            ]
        let result = try await blocks(try TestPDF.make([page], name: "notes-below-gap"))
        #expect(!spoken(result).contains("Ibid"))
        #expect(!spoken(result).contains("Drake"))
        #expect(spoken(result).contains("line 19 continues"))
    }

    /// Text wrapped beside a picture is indented, but it is the paragraph from the page before.
    @Test func textWrappedBesidePictureJoinsItsParagraph() async throws {
        let first = TestPDF.lines(
            ["God's Messiah could not be contained in Jewry alone, for had"], top: 150, size: 12, leading: 16)
        let second =
            TestPDF.lines(
                ["not God said that in", "Abraham's seed all families", "of the earth would be", "blessed? Israel's table"],
                x: 330, top: 690, size: 12, leading: 16)
            + TestPDF.lines(["would overflow with more than crumbs for the Gentile dogs."], top: 626, size: 12, leading: 16)
        let result = try await blocks(try TestPDF.make([first, second], name: "wrapped-beside-picture"))
        #expect(result.count == 1)
        #expect(result.first?.text.contains("for had not God said") == true)
    }

    @Test func unreadableFileThrowsPlainError() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-pdf.pdf")
        try Data("hello".utf8).write(to: url)
        await #expect(throws: ExtractionError.self) { try await PDFExtractor.extract(from: url) }
    }
}

@Suite struct CitationTests {
    @Test(arguments: [
        ("This is known (Smith, 2020).", "This is known."),
        ("Studies agree (Smith & Jones, 2019; Lee et al., 2021, p. 4).", "Studies agree."),
        ("As shown before [12], and again [3, 4] and [1–3].", "As shown before, and again and."),
        ("Smith (2020) argues the point.", "Smith argues the point."),
        ("Keep this (see below) and this (in 2020).", "Keep this (see below) and this (in 2020)."),
        ("Keep ordinary parentheses (like these) too.", "Keep ordinary parentheses (like these) too."),
    ])
    func citations(input: String, expected: String) {
        #expect(Cleaner.removingCitations(from: input) == expected)
    }

    @Test(arguments: [
        ("Jacob stood there (in the margin).1 Because the Lord", "Jacob stood there (in the margin). Because the Lord"),
        ("full of grace and truth (Jn 1:14 NKJV).2 We have", "full of grace and truth (Jn 1:14 NKJV). We have"),
        ("as the record says.’3 Then", "as the record says.’ Then"),
        ("the end of the chapter.12", "the end of the chapter."),
        ("See section 3.1 The method", "See section 3.1 The method"),
        ("It was built in 1990.2 Thousands came.", "It was built in 1990.2 Thousands came."),
        ("Read verses 1. 2 and 3.", "Read verses 1. 2 and 3."),
    ])
    func inlineNoteMarkers(input: String, expected: String) {
        #expect(Cleaner.removingInlineNoteMarkers(from: input) == expected)
    }

    @Test func citationsStayByDefault() {
        let block = Block(
            page: 0, bounds: .zero, fontSize: 11, text: "Known (Smith, 2020).", kind: .paragraph)
        #expect(Cleaner.spokenText(of: [block]) == "Known (Smith, 2020).")
        #expect(Cleaner.spokenText(of: [block], removingCitations: true) == "Known.")
    }
}
