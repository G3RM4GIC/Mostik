import Foundation
import Observation
import UIKit
import Vision

/// A paragraph found in a picture.
struct RecognizedBlock: Identifiable, Equatable, Sendable {
    let id = UUID()
    var text: String
    /// Position in the picture from 0 to 1, counted from the top left corner.
    var box: CGRect
    var translation: String?
}

/// Reads text in pictures with Apple's Vision framework, on the device.
enum TextRecognizer {

    /// Handwriting works for clearly written text; the result depends on language and writing.
    static func blocks(in image: CGImage, languages: [Language]) async throws -> [RecognizedBlock] {
        let wanted = languages.map(\.code)
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            let matching = supported.filter { id in
                wanted.contains(id.split(separator: "-").first.map(String.init) ?? id)
            }
            if !matching.isEmpty { request.recognitionLanguages = matching }

            try VNImageRequestHandler(cgImage: image).perform([request])
            let lines = (request.results ?? []).compactMap { observation -> RecognizedBlock? in
                guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                let box = observation.boundingBox           // Vision counts from the bottom left corner.
                return RecognizedBlock(
                    text: text, box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                )
            }
            return TextRecognizer.paragraphs(from: lines)
        }.value
    }

    /// Joins lines that belong together, because whole sentences translate much better.
    static func paragraphs(from lines: [RecognizedBlock]) -> [RecognizedBlock] {
        var result: [RecognizedBlock] = []
        var lastLine: [UUID: CGRect] = [:]
        for line in lines.sorted(by: { $0.box.minY < $1.box.minY }) {
            let index = result.firstIndex { block in
                guard let last = lastLine[block.id] else { return false }
                let gap = line.box.minY - last.maxY
                let overlap = min(line.box.maxX, block.box.maxX) - max(line.box.minX, block.box.minX)
                let isSimilarHeight = abs(line.box.height - last.height) < 0.4 * max(line.box.height, last.height)
                return gap < line.box.height * 0.7 && gap > -line.box.height * 0.5
                    && overlap > 0.4 * min(line.box.width, block.box.width) && isSimilarHeight
            }
            if let index {
                let block = result[index]
                // "Über-" and "setzung" become one word again.
                if block.text.hasSuffix("-"), line.text.first?.isLowercase == true {
                    result[index].text = String(block.text.dropLast()) + line.text
                } else {
                    result[index].text = block.text + " " + line.text
                }
                result[index].box = block.box.union(line.box)
                lastLine[block.id] = line.box
            } else {
                result.append(line)
                lastLine[line.id] = line.box
            }
        }
        return result
    }
}

/// State of the camera screen: the picture, its text and the translations.
@MainActor
@Observable
final class CameraTranslator {
    private(set) var image: UIImage?
    private(set) var blocks: [RecognizedBlock] = []
    private(set) var isWorking = false
    var problem: String?

    @ObservationIgnored private let translation: TranslationService
    @ObservationIgnored private var cache: [String: String] = [:]
    @ObservationIgnored private var running: Set<String> = []
    @ObservationIgnored private var work: Task<Void, Never>?

    init(translation: TranslationService) {
        self.translation = translation
    }

    // MARK: Pictures

    func read(_ picture: UIImage, from source: Language, to target: Language) {
        work?.cancel()
        let upright = picture.uprightCopy(maximumSide: 2600)
        image = upright
        blocks = []
        problem = nil
        guard let bitmap = upright.cgImage else { return }
        isWorking = true
        work = Task {
            defer { if !Task.isCancelled { isWorking = false } }
            do {
                let found = try await TextRecognizer.blocks(in: bitmap, languages: [source, target])
                guard !Task.isCancelled else { return }
                blocks = found
                if found.isEmpty {
                    problem = String(localized: "No text found. Try to get closer, with good light and a steady hand.")
                    return
                }
                await translateBlocks(from: source, to: target)
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    /// Translates the picture again, for example after the languages were swapped.
    func translateAgain(from source: Language, to target: Language) {
        guard !blocks.isEmpty else { return }
        work?.cancel()
        problem = nil
        for index in blocks.indices { blocks[index].translation = nil }
        isWorking = true
        work = Task {
            defer { if !Task.isCancelled { isWorking = false } }
            await translateBlocks(from: source, to: target)
        }
    }

    func clear() {
        work?.cancel()
        image = nil
        blocks = []
        problem = nil
        isWorking = false
    }

    private func translateBlocks(from source: Language, to target: Language) async {
        for block in blocks {
            guard !Task.isCancelled else { return }
            do {
                let output = try await translation.translate(block.text, from: source, to: target)
                guard !Task.isCancelled else { return }
                if let index = blocks.firstIndex(where: { $0.id == block.id }) { blocks[index].translation = output.text }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
                return
            }
        }
    }

    // MARK: Live camera

    /// Translates a text that the live camera sees. Every text is translated only once.
    func liveTranslation(of text: String, from source: Language, to target: Language, completion: @escaping (String) -> Void) {
        let key = "\(source.id)>\(target.id)|\(text)"
        if let known = cache[key] {
            completion(known)
            return
        }
        guard text.contains(where: \.isLetter), !running.contains(key), running.count < 6 else { return }
        running.insert(key)
        Task {
            defer { running.remove(key) }
            do {
                let output = try await translation.translate(text, from: source, to: target, purpose: .live)
                if cache.count > 400 { cache.removeAll() }
                cache[key] = output.text
                problem = nil
                completion(output.text)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

extension UIImage {
    /// Turns the picture upright and makes it smaller, so that recognition is fast and boxes fit.
    func uprightCopy(maximumSide: CGFloat) -> UIImage {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let factor = min(1, maximumSide / max(pixels.width, pixels.height, 1))
        let target = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
