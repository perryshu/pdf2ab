// Step 3 extraction check: prints the cleaned blocks of a PDF, page by page.
//
// Usage: swift run -c release ExtractCheck <file.pdf> [--spoken] [--no-citations]
//   --spoken        print only the text that would be read aloud
//   --no-citations  also remove (Author, 2020) and [12] citations from that text

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments.dropFirst()
guard let path = arguments.first(where: { !$0.hasPrefix("--") }) else {
    print("Usage: ExtractCheck <file.pdf> [--spoken] [--no-citations]")
    exit(64)
}

do {
    let start = Date()
    let pages = try await PDFExtractor.extract(from: URL(fileURLWithPath: path))
    let blocks = Cleaner.blocks(from: pages)

    let issues = Quality.issues(pages: pages, wordCounts: await Quality.wordCounts(of: blocks))

    if arguments.contains("--spoken") {
        print(Cleaner.spokenText(of: blocks, removingCitations: arguments.contains("--no-citations")))
        for issue in issues { FileHandle.standardError.write(Data("Problem: \(issue.message)\n".utf8)) }
        exit(0)
    }

    var page = -1
    for block in blocks {
        if block.page != page {
            page = block.page
            let ocr = pages.first { $0.index == page }?.usedOCR == true ? " (scanned, read with OCR)" : ""
            print("\n===== Page \(page + 1)\(ocr) =====")
        }
        let status = block.removal.map { "REMOVED: \($0.reason)" } ?? block.kind.rawValue
        print("\n[\(status)] \(String(format: "%.1f", block.fontSize)) pt")
        if let flag = block.flag { print("  ! \(flag)") }
        print(block.text)
    }

    let removed = blocks.filter(\.isRemoved)
    print("\n----- \(pages.count) pages, \(blocks.count) blocks, \(removed.count) removed, "
        + "\(blocks.count(where: { $0.flag != nil })) flagged, "
        + "\(pages.count(where: \.usedOCR)) scanned, "
        + String(format: "%.1f s", Date().timeIntervalSince(start)))
    for issue in issues { print("Problem: \(issue.message)") }
} catch {
    print("Could not read the PDF: \(error.localizedDescription)")
    exit(1)
}
