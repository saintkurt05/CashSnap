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
    /// Vision blocks the thread it is called on, and enough readings at once would block all of Swift's shared ones for good.
    /// One queue of its own for the whole app also means one picture in memory at a time.
    private static let queue = DispatchSerialQueue(label: "receipt-reading", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { Self.queue.asUnownedSerialExecutor() }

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
            let image = try Self.decode(data)
            try VNImageRequestHandler(cgImage: image).perform([request])
            // Vision counts both sides from 0 to 1. Angles are only true in pixels.
            func pixels(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * CGFloat(image.width), y: point.y * CGFloat(image.height)) }
            return ReceiptLayout.levelled((request.results ?? []).compactMap { piece in
                piece.topCandidates(1).first.map {
                    ReceiptLayout.Slanted(text: $0.string, topLeft: pixels(piece.topLeft), topRight: pixels(piece.topRight), bottomLeft: pixels(piece.bottomLeft))
                }
            })
        }
        try Task.checkCancellation()
        let lines = ReceiptLayout.lines(from: fragments)
        guard !lines.isEmpty else { throw ReceiptError.noText }
        return lines
    }

    /// Upright, and at most eight million pixels (32 MB) however large the photo is. Screenshots are smaller, so their text
    /// stays sharp, and a long scrolling one keeps its width.
    private static func decode(_ data: Data) throws -> CGImage {
        if data.starts(with: Data("%PDF".utf8)) { return try firstPage(of: data) }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = details[kCGImagePropertyPixelWidth] as? Int, let height = details[kCGImagePropertyPixelHeight] as? Int else { throw ReceiptError.unreadableImage }
        let shrink = min(1, (8_000_000 / Double(width * height)).squareRoot())
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int(Double(max(width, height)) * shrink), kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw ReceiptError.unreadableImage }
        return image
    }

    /// Draws a PDF's first page at 200 dots per inch, or less for a very large page.
    private static func firstPage(of data: Data) throws -> CGImage {
        guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { throw ReceiptError.unreadableImage }
        let isSideways = page.rotationAngle % 180 != 0, box = page.getBoxRect(.cropBox)
        let size = isSideways ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { throw ReceiptError.unreadableImage }
        let scale = min(200 / 72, (8_000_000 / (size.width * size.height)).squareRoot())
        let sheet = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(.down), height: (size.height * scale).rounded(.down))
        guard let context = CGContext(data: nil, width: Int(sheet.width), height: Int(sheet.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ReceiptError.unreadableImage }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(sheet)
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw ReceiptError.unreadableImage }
        return image
    }
}

/// Puts scattered pieces of text back into rows, so a label and the value across from it read as one line.
enum ReceiptLayout {
    struct Fragment: Sendable, Equatable {
        let text: String
        /// The origin is at the bottom left.
        let box: CGRect
    }

    /// A piece as it lies in the picture, in pixels.
    struct Slanted: Sendable {
        let text: String
        let topLeft, topRight, bottomLeft: CGPoint
    }

    /// Turns the whole page so its text runs level. In a photo of a paper slip, even a 2° tilt puts a value on the wrong row.
    static func levelled(_ pieces: [Slanted]) -> [Fragment] {
        // Long pieces count for more, because a short one's angle is mostly noise.
        let run = pieces.reduce(CGVector.zero) { CGVector(dx: $0.dx + $1.topRight.x - $1.topLeft.x, dy: $0.dy + $1.topRight.y - $1.topLeft.y) }
        let turn = CGAffineTransform(rotationAngle: -atan2(run.dy, run.dx))
        let level = pieces.map { piece in
            Slanted(text: piece.text, topLeft: piece.topLeft.applying(turn), topRight: piece.topRight.applying(turn), bottomLeft: piece.bottomLeft.applying(turn))
        }
        // Taken from an angle, rows fan out: their slope changes steadily down the page. A weighted line fit finds how.
        let rows = level.map { (y: ($0.topLeft.y + $0.topRight.y) / 2, run: $0.topRight.x - $0.topLeft.x, rise: $0.topRight.y - $0.topLeft.y) }.filter { $0.run > 0 }
        let weight = rows.reduce(0) { $0 + $1.run * $1.run }
        let middle = weight > 0 ? rows.reduce(0) { $0 + $1.run * $1.run * $1.y } / weight : 0
        let spread = rows.reduce(0) { $0 + $1.run * $1.run * ($1.y - middle) * ($1.y - middle) }
        let mean = weight > 0 ? rows.reduce(0) { $0 + $1.run * $1.rise } / weight : 0
        let fan = spread > 0 ? rows.reduce(0) { $0 + $1.run * $1.rise * ($1.y - middle) } / spread : 0
        let left = level.map(\.topLeft.x).min() ?? 0
        return level.map { piece in
            let height = abs(piece.topLeft.y - piece.bottomLeft.y), y = (piece.topLeft.y + piece.topRight.y) / 2, x = (piece.topLeft.x + piece.topRight.x) / 2
            // Where the row meets the left edge, so both of its ends land together.
            let slope = mean + fan * (y - middle)
            return Fragment(text: piece.text, box: CGRect(x: piece.topLeft.x, y: y - slope * (x - left) - height, width: abs(piece.topRight.x - piece.topLeft.x), height: height))
        }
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
