import CoreGraphics
import CoreText
import Foundation

/// A piece of text drawn at a baseline position, in PDF points from the bottom left.
struct TextRun {
    var text: String
    var x: Double
    var y: Double
    var size: Double = 11
    var bold = false
}

/// Generates small PDFs for tests with exact control over layout.
enum TestPDF {
    static let pageSize = CGSize(width: 612, height: 792)

    static func font(size: Double, bold: Bool) -> CTFont {
        CTFontCreateWithName((bold ? "Times-Bold" : "Times-Roman") as CFString, size, nil)
    }

    static func width(of text: String, size: Double = 11, bold: Bool = false) -> Double {
        let line = makeLine(text, size: size, bold: bold)
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    /// Body lines laid out downwards from the first baseline.
    static func lines(_ texts: [String], x: Double = 72, top: Double, size: Double = 11, leading: Double = 14)
        -> [TextRun]
    {
        texts.enumerated().map { index, text in
            TextRun(text: text, x: x, y: top - Double(index) * leading, size: size)
        }
    }

    /// Writes one page per element and returns the file URL.
    static func make(_ pages: [[TextRun]], name: String) throws -> URL {
        let url = try outputURL(name)
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw TestPDFError.cannotCreate }
        for runs in pages {
            context.beginPDFPage(nil)
            for run in runs {
                context.textPosition = CGPoint(x: run.x, y: run.y)
                CTLineDraw(makeLine(run.text, size: run.size, bold: run.bold), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// A page that is only an image, as from a scanner. `tilt` rotates the text by that many
    /// degrees about the page centre, like a sheet placed slightly crooked. With `hiddenText`
    /// the same text is also laid invisibly over the picture, as OCR software does.
    /// `imageSize` draws the picture smaller, at the top left, like a figure.
    static func makeScan(
        _ runs: [TextRun], name: String, tilt: Double = 0, hiddenText: Bool = false, imageSize: CGSize? = nil
    ) throws -> URL {
        let scale = 3.0
        let width = Int(pageSize.width * scale)
        let height = Int(pageSize.height * scale)
        guard
            let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw TestPDFError.cannotCreate }
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.translateBy(x: pageSize.width / 2, y: pageSize.height / 2)
        bitmap.rotate(by: tilt * .pi / 180)
        bitmap.translateBy(x: -pageSize.width / 2, y: -pageSize.height / 2)
        for run in runs {
            bitmap.textPosition = CGPoint(x: run.x, y: run.y)
            CTLineDraw(makeLine(run.text, size: run.size, bold: run.bold), bitmap)
        }
        guard let image = bitmap.makeImage() else { throw TestPDFError.cannotCreate }

        let url = try outputURL(name)
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw TestPDFError.cannotCreate }
        context.beginPDFPage(nil)
        if let imageSize {
            context.draw(image, in: CGRect(x: 72, y: pageSize.height - 72 - imageSize.height, width: imageSize.width, height: imageSize.height))
        } else {
            context.draw(image, in: box)
        }
        if hiddenText {
            context.setTextDrawingMode(.invisible)
            for run in runs {
                context.textPosition = CGPoint(x: run.x, y: run.y)
                CTLineDraw(makeLine(run.text, size: run.size, bold: run.bold), context)
            }
        }
        context.endPDFPage()
        context.closePDF()
        return url
    }

    private static func makeLine(_ text: String, size: Double, bold: Bool) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(size: size, bold: bold)
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    private static func outputURL(_ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ExtractCheckTests", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(name).pdf")
    }
}

enum TestPDFError: Error {
    case cannotCreate
}
