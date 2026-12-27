import Foundation
import Observation

@MainActor
@Observable
final class CoinSearchModel {
    enum Phase: Equatable { case idle, searching, results([CoinSummary]), empty, failed(String) }
    var query = ""
    private(set) var phase: Phase = .idle

    /// Runs from `.task(id: query)`, so each keystroke cancels the previous search.
    func search(using market: MarketStore) async {
        let text = query.trimmed
        guard text.count >= 2 else { phase = .idle; return }
        do {
            try await Task.sleep(for: .milliseconds(400))
            phase = .searching
            let coins = try await market.search(text)
            try Task.checkCancellation()
            phase = coins.isEmpty ? .empty : .results(coins)
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
