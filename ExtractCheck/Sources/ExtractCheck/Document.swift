import CoreGraphics
import Foundation

/// A piece of a reading in reading order: a heading, paragraph, list item and so on.
struct Block: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case title, heading, paragraph, listItem, quote
    }

    /// Why a block is left out of the audio by default. Every removal can be undone in Review.
    enum Removal: String, Codable, Sendable {
        case header, footer, pageNumber, footnote, table, figure

        var reason: String {
            switch self {
            case .header: return "Repeated page header"
            case .footer: return "Repeated page footer"
            case .pageNumber: return "Page number"
            case .footnote: return "Footnote"
            case .table: return "Table"
            case .figure: return "Figure caption"
            }
        }
    }

    var id = UUID()
    /// Zero-based index of the page the block starts on.
    var page: Int
    /// Position on `page`, in PDF points with the origin at the bottom left.
    var bounds: CGRect
    var fontSize: Double
    var text: String
    var kind: Kind
    var removal: Removal?
    /// Set when the cleaner kept a block it was unsure about, shown in Review.
    var flag: String?
    /// True when the page had no text layer and was read with OCR.
    var fromOCR = false

    var isRemoved: Bool { removal != nil }
}
