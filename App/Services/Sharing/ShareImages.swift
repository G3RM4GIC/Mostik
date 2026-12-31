import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

enum QRCode {
    /// Draws a QR code with sharp edges in any size.
    static func image(for text: String, size: CGFloat = 720) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, output.extent.width > 0 else { return nil }
        let scale = size / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let image = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// The picture that is shared as "screenshot" of a translation: only the text, without buttons.
struct ShareCard: View {
    let original: String
    let translation: String
    let source: Language
    let target: Language

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            block(original, language: source, color: Color(uiColor: UIColor(rgb: 0x1F4E9E)), size: 26, weight: .regular)
            Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1)
            block(translation, language: target, color: Color(uiColor: UIColor(rgb: 0xA33B12)), size: 38, weight: .semibold)
        }
        .padding(40)
        .frame(width: 600, alignment: .leading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func block(_ text: String, language: Language, color: Color, size: CGFloat, weight: Font.Weight) -> some View {
        VStack(alignment: language.isRightToLeft ? .trailing : .leading, spacing: 8) {
            Text(verbatim: language.nativeName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.6))
            Text(verbatim: text)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(color)
                .multilineTextAlignment(language.isRightToLeft ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: language.isRightToLeft ? .trailing : .leading)
    }

    /// Renders the card and returns a PNG file for the share sheet.
    @MainActor
    func pngFile() -> URL? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 2
        guard let data = renderer.uiImage?.pngData() else { return nil }
        TranscriptExporter.deleteExports()
        let folder = TranscriptExporter.exportFolder
        let url = folder.appending(path: "Translation.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            return nil
        }
    }
}
