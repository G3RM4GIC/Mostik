import Foundation
import UIKit

/// Turns a conversation into a text file or a PDF for sharing.
@MainActor
enum TranscriptExporter {

    enum Format: String, CaseIterable, Identifiable {
        case text, pdf

        var id: String { rawValue }

        var title: String {
            switch self {
            case .text: String(localized: "Text")
            case .pdf: "PDF"
            }
        }

        var symbol: String {
            switch self {
            case .text: "doc.plaintext"
            case .pdf: "doc.richtext"
            }
        }
    }

    /// Temporary files for the share sheet, texts as well as pictures.
    static var exportFolder: URL {
        FileManager.default.temporaryDirectory.appending(path: "Export", directoryHint: .isDirectory)
    }

    static func deleteExports() {
        try? FileManager.default.removeItem(at: exportFolder)
    }

    /// Writes a temporary file and returns its address for the share sheet.
    static func file(for conversation: Conversation, format: Format, languages: LanguageCatalog) throws -> URL {
        let name = fileName(for: conversation)
        deleteExports()          // Do not collect old exports.
        let folder = exportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(name).\(format == .text ? "txt" : "pdf")")
        let data = format == .text
            ? Data(plainText(of: conversation, languages: languages).utf8)
            : pdf(of: conversation, languages: languages)
        try data.write(to: url, options: .completeFileProtection)
        return url
    }

    // MARK: Text

    static func plainText(of conversation: Conversation, languages: LanguageCatalog) -> String {
        var lines = [conversation.displayTitle, subtitle(of: conversation, languages: languages), ""]
        if !conversation.notes.trimmed.isEmpty {
            lines += [String(localized: "Notes") + ":", conversation.notes, ""]
        }
        for utterance in conversation.sortedUtterances {
            lines.append(header(of: utterance, in: conversation, languages: languages))
            lines.append(utterance.originalText)
            if !utterance.translatedText.isEmpty { lines.append("→ " + utterance.translatedText) }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: PDF

    static func pdf(of conversation: Conversation, languages: LanguageCatalog) -> Data {
        let content = attributedText(of: conversation, languages: languages)
        return PageRenderer(content).makePDF(title: conversation.displayTitle)
    }

    private static func attributedText(of conversation: Conversation, languages: LanguageCatalog) -> NSAttributedString {
        let result = NSMutableAttributedString()

        func add(_ text: String, size: CGFloat, weight: UIFont.Weight = .regular, color: UIColor = .black, spacing: CGFloat, isRightToLeft: Bool = false) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = spacing
            paragraph.lineSpacing = 2
            paragraph.baseWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
            paragraph.alignment = isRightToLeft ? .right : .left
            result.append(NSAttributedString(string: text + "\n", attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]))
        }

        // Fixed colours, because a printed page is always light.
        let original = UIColor(rgb: 0x1F4E9E)
        let translation = UIColor(rgb: 0xA33B12)

        add(conversation.displayTitle, size: 20, weight: .bold, spacing: 4)
        add(subtitle(of: conversation, languages: languages), size: 10, color: .darkGray, spacing: 16)
        if !conversation.notes.trimmed.isEmpty {
            add(String(localized: "Notes"), size: 11, weight: .semibold, spacing: 2)
            add(conversation.notes, size: 11, spacing: 16)
        }
        for utterance in conversation.sortedUtterances {
            add(header(of: utterance, in: conversation, languages: languages), size: 8, color: .gray, spacing: 2)
            let source = languages.language(utterance.sourceLanguage)
            let hasTranslation = !utterance.translatedText.isEmpty
            add(utterance.originalText, size: 12, color: original, spacing: hasTranslation ? 2 : 12, isRightToLeft: source.isRightToLeft)
            if hasTranslation {
                let target = languages.language(utterance.targetLanguage)
                add(utterance.translatedText, size: 12, color: translation, spacing: 12, isRightToLeft: target.isRightToLeft)
            }
        }
        return result
    }

    // MARK: Parts

    private static func subtitle(of conversation: Conversation, languages: LanguageCatalog) -> String {
        let pair = languages.language(conversation.firstLanguage).name + " – " + languages.language(conversation.secondLanguage).name
        let date = conversation.startedAt.formatted(date: .long, time: .shortened)
        return "\(date) · \(pair) · \(conversation.mode.title)"
    }

    private static func header(of utterance: Utterance, in conversation: Conversation, languages: LanguageCatalog) -> String {
        var parts = [utterance.createdAt.formatted(date: .omitted, time: .standard)]
        if let author = utterance.author {
            parts.append(author)
        } else if let index = utterance.speakerIndex {
            parts.append(conversation.speakerName(index))
        }
        parts.append(languages.language(utterance.sourceLanguage).name)
        if utterance.isFavorite { parts.append("★") }
        return parts.joined(separator: " · ")
    }

    private static func fileName(for conversation: Conversation) -> String {
        let date = conversation.startedAt.formatted(.iso8601.year().month().day())
        let title = conversation.displayTitle
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_")).inverted)
            .joined()
            .trimmed
        return "\(date) \(title.prefix(40))".trimmed
    }
}

/// Lays out a text on A4 pages and adds page numbers.
@MainActor
private final class PageRenderer: UIPrintPageRenderer {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let margins = UIEdgeInsets(top: 44, left: 52, bottom: 44, right: 52)

    override var paperRect: CGRect { Self.page }
    override var printableRect: CGRect { Self.page.inset(by: Self.margins) }

    init(_ text: NSAttributedString) {
        super.init()
        footerHeight = 28
        let formatter = UISimpleTextPrintFormatter(attributedText: text)
        // Measured from the edge of the page. The bottom leaves room for the page number.
        var insets = Self.margins
        insets.bottom += footerHeight
        formatter.perPageContentInsets = insets
        addPrintFormatter(formatter, startingAtPageAt: 0)
    }

    func makePDF(title: String) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title]
        let renderer = UIGraphicsPDFRenderer(bounds: Self.page, format: format)
        return renderer.pdfData { context in
            let count = max(1, numberOfPages)
            prepare(forDrawingPages: NSRange(location: 0, length: count))
            for index in 0..<count {
                context.beginPage()
                drawPage(at: index, in: printableRect)
            }
        }
    }

    override func drawFooterForPage(at pageIndex: Int, in footerRect: CGRect) {
        let text = "\(pageIndex + 1) / \(max(1, numberOfPages))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: footerRect.midX - size.width / 2, y: footerRect.maxY - size.height), withAttributes: attributes)
    }
}
