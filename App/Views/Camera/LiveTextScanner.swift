import SwiftUI
import UIKit
import VisionKit

/// Apple's live text scanner with translated labels on top of the found text.
struct LiveTextScanner: UIViewControllerRepresentable {
    let source: Language
    let target: Language
    let isActive: Bool
    let translator: CameraTranslator

    func makeCoordinator() -> Coordinator {
        Coordinator(source: source, target: target, translator: translator)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        // Only languages that the scanner knows may be passed; an empty list means automatic.
        let languages = DataScannerViewController.supportedTextRecognitionLanguages.filter { id in
            let code = id.split(separator: "-").first.map(String.init)
            return code == source.code || code == target.code
        }
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text(languages: languages)],
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: false
        )
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.update(source: source, target: target)
        if isActive, !scanner.isScanning {
            context.coordinator.removeAll()
            do {
                try scanner.startScanning()
            } catch {
                let translator = self.translator
                Task { @MainActor in translator.problem = error.localizedDescription }
            }
        } else if !isActive, scanner.isScanning {
            scanner.stopScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
        coordinator.removeAll()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private var source: Language
        private var target: Language
        private let translator: CameraTranslator
        private var labels: [RecognizedItem.ID: TranslationLabel] = [:]

        init(source: Language, target: Language, translator: CameraTranslator) {
            self.source = source
            self.target = target
            self.translator = translator
        }

        func update(source: Language, target: Language) {
            guard source != self.source || target != self.target else { return }
            self.source = source
            self.target = target
            removeAll()
        }

        func removeAll() {
            labels.values.forEach { $0.removeFromSuperview() }
            labels.removeAll()
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems { show(item, in: dataScanner) }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in updatedItems { show(item, in: dataScanner) }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in removedItems { labels.removeValue(forKey: item.id)?.removeFromSuperview() }
        }

        private func show(_ item: RecognizedItem, in scanner: DataScannerViewController) {
            guard case .text(let text) = item else { return }
            let label: TranslationLabel
            if let known = labels[item.id] {
                label = known
            } else {
                label = TranslationLabel()
                labels[item.id] = label
                scanner.overlayContainerView.addSubview(label)
            }
            label.frame = Self.frame(of: text.bounds).insetBy(dx: -4, dy: -2)

            guard label.sourceText != text.transcript else { return }
            label.sourceText = text.transcript
            translator.liveTranslation(of: text.transcript, from: source, to: target) { [weak label] translation in
                guard let label, label.sourceText == text.transcript else { return }
                label.show(translation)
            }
        }

        private static func frame(of bounds: RecognizedItem.Bounds) -> CGRect {
            let points = [bounds.topLeft, bounds.topRight, bounds.bottomLeft, bounds.bottomRight]
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            let left = xs.min() ?? 0
            let top = ys.min() ?? 0
            return CGRect(x: left, y: top, width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - top)
        }
    }
}

/// A dark label that covers the original text in the camera picture.
private final class TranslationLabel: UILabel {
    var sourceText = ""
    private var fittedText = ""
    private var fittedSize = CGSize.zero

    init() {
        super.init(frame: .zero)
        numberOfLines = 0
        textAlignment = .center
        textColor = .white
        font = .systemFont(ofSize: 17, weight: .semibold)
        layer.cornerRadius = 6
        layer.masksToBounds = true
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("This view is only created in code.")
    }

    func show(_ translation: String) {
        text = translation
        setNeedsLayout()
        backgroundColor = UIColor.black.withAlphaComponent(0.78)
        isHidden = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitFont()
    }

    /// Finds the largest font that fits into the place of the original text.
    private func fitFont() {
        guard let text, bounds.width > 10, bounds.height > 8 else { return }
        // The camera reports tiny movements all the time; ignore them.
        let hasMoved = abs(bounds.width - fittedSize.width) > 6 || abs(bounds.height - fittedSize.height) > 4
        guard hasMoved || text != fittedText else { return }
        fittedText = text
        fittedSize = bounds.size

        let width = bounds.width - 8
        var size: CGFloat = 36
        while size > 9 {
            let needed = (text as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)],
                context: nil
            )
            if needed.height <= bounds.height, needed.width <= width { break }
            size -= 1.5
        }
        font = .systemFont(ofSize: size, weight: .semibold)
    }
}
