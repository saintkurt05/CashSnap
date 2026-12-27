import Foundation
import ImageIO
import Vision

enum ReceiptError: LocalizedError, Equatable {
    case unreadableImage
    case noText

    var errorDescription: String? {
        switch self {
        case .unreadableImage: "That image couldn’t be opened. Try another screenshot."
        case .noText: "No text found in that image. Try another screenshot."
        }
    }
}

/// Reads the text in a screenshot with Vision, on the device. The image is never written anywhere.
actor ReceiptOCRService {
    func receipt(from image: Data, now: Date = .now) throws -> ParsedReceipt {
        let lines = try lines(in: image)
        return ReceiptParser(now: now).parse(lines)
    }

    func lines(in data: Data) throws -> [String] {
        assert(!Thread.isMainThread, "Reading takes a moment and must never hold up the screen.")
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Correction would "fix" reference numbers, names and amounts.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // The picture is freed as soon as its text is known.
        let fragments = try autoreleasepool {
            try VNImageRequestHandler(cgImage: Self.decode(data)).perform([request])
            return (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { ReceiptLayout.Fragment(text: $0.string, box: observation.boundingBox) }
            }
        }
        try Task.checkCancellation()
        let lines = ReceiptLayout.lines(from: fragments)
        guard !lines.isEmpty else { throw ReceiptError.noText }
        return lines
    }

    /// Upright, and small enough to read quickly. A full iPhone screenshot is under the limit, so its text stays sharp.
    private static func decode(_ data: Data) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 4096, kCGImageSourceShouldCacheImmediately: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw ReceiptError.unreadableImage }
        return image
    }
}

/// Puts scattered pieces of text back into rows, so a label and the value across from it read as one line.
enum ReceiptLayout {
    struct Fragment: Sendable, Equatable {
        let text: String
        /// Vision's box: 0 to 1, with the origin at the bottom left.
        let box: CGRect
    }

    /// Top to bottom, then left to right. Columns are joined by two spaces.
    static func lines(from fragments: [Fragment]) -> [String] {
        var rows: [[Fragment]] = []
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            // Measured against the row's first piece, so a slightly tilted photo can't chain rows together.
            if let first = rows.last?.first, first.box.midY - fragment.box.midY < min(first.box.height, fragment.box.height) * 0.5 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows.map { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ") }
    }
}
