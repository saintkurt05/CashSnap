import Foundation
import Observation

/// Runs one receipt import at a time for the logging sheet. Holds the text found, never the picture.
@MainActor
@Observable
final class ReceiptImporter {
    enum State: Equatable { case idle, reading, read(ParsedReceipt), failed(String) }

    private(set) var state = State.idle
    /// Goes up when a newer import, or Remove, makes an older one's answer unwanted.
    private var turn = 0
    private let read: @Sendable (Data) async throws -> ParsedReceipt

    /// Tests pass their own reader.
    init(read: (@Sendable (Data) async throws -> ParsedReceipt)? = nil) {
        let service = ReceiptOCRService()
        self.read = read ?? { try await service.receipt(from: $0, now: .now) }
    }

    /// Returns the receipt when there is an amount to fill in.
    func run(_ load: () async throws -> Data?) async -> ParsedReceipt? {
        turn += 1
        let mine = turn
        state = .reading
        do {
            guard let data = try await load() else { throw ReceiptError.unreadableImage }
            let receipt = try await read(data)
            guard mine == turn else { return nil }
            // Several payments: checked together in the brain dump, not here.
            guard receipt.messages.isEmpty else { state = .idle; return receipt }
            guard receipt.confidence != .low else {
                state = .failed("Couldn’t find one clear amount. Type it in, or try another screenshot.")
                return nil
            }
            state = .read(receipt)
            return receipt
        } catch {
            if mine == turn { state = error is CancellationError ? .idle : .failed((error as? ReceiptError ?? .unreadableImage).localizedDescription) }
            return nil
        }
    }

    func clear() { turn += 1; state = .idle }
}
