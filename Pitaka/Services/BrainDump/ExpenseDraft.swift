import Foundation

enum ParsingEngineUsed: String, Sendable {
    /// Apple's on-device model, iOS 26 and later.
    case foundationModels
    case regexFallback
}

/// One entry read from a brain dump, waiting to be checked. Nothing here is in the ledger yet.
struct ExpenseDraft: Identifiable, Sendable, Equatable {
    var id = UUID()
    var title: String
    var amount: Decimal
    /// The exact name of an account or pocket. Nil when none was mentioned.
    var suggestedAccountName: String?
    /// Where a transfer goes.
    var suggestedDestinationName: String?
    /// An `AppDefaults.categories` id. Empty for a transfer.
    var suggestedCategory: String
    /// "expense", "income" or "transfer".
    var type: String
    var fee: Decimal?
    var note: String?
    /// From a pasted bank or wallet message.
    var referenceNumber: String?
    var date: Date?
    /// 1 for "yesterday".
    var daysAgo = 0
    /// The amount, account or name was unclear.
    var needsAttention: Bool
}

struct BrainDumpResult: Sendable, Equatable {
    let drafts: [ExpenseDraft]
    /// Whatever couldn't be read, in the person's own words. Never dropped silently.
    let unparsedSegments: [String]
    let engineUsed: ParsingEngineUsed
}

protocol ExpenseParsing: Sendable {
    func parse(_ text: String, in context: BrainDumpContext) async throws -> BrainDumpResult
}

/// What a parser may know about the ledger: names only, no balances.
struct BrainDumpContext: Sendable {
    struct Place: Sendable, Equatable {
        let name: String
        /// Other ways to say it, such as the institution a pocket belongs to.
        var aliases: [String] = []
        var isCash = false
        /// Numbers and names saved in Settings that mean this account is yours.
        var identifiers: [String] = []
    }
    var places: [Place]
    var categories = AppDefaults.categories
    var keywords = AppDefaults.categoryKeywords
    /// Lowercased note of an earlier entry to the category it had.
    var remembered: [String: String] = [:]
    var currencyCode = AppDefaults.baseCurrencyCode
    var calendar = Calendar.current
    var now = Date.now
}

/// Answers from the rules at once. Asks the language model only when they left something unclear.
struct BrainDumpRouter: ExpenseParsing {
    /// Nil when there is no model to ask.
    var model: (any EntrySuggesting)?
    /// Waiting longer than this is worse than checking a simpler answer.
    var patience = Duration.seconds(4)

    func prepare(for context: BrainDumpContext) async {
        if let model, model.isAvailable { await model.prepare(instructions: ModelExpenseParser.instructions(for: context)) }
    }

    func parse(_ text: String, in context: BrainDumpContext) async -> BrainDumpResult {
        let rules = RuleExpenseParser().read(text, in: context)
        guard let model, ModelExpenseParser.canImprove(rules, in: context), model.isAvailable else { return rules }
        return await answer(from: ModelExpenseParser(model: model), text: text, context: context) ?? rules
    }

    /// Nil when the model fails, refuses or takes too long.
    private func answer(from parser: ModelExpenseParser, text: String, context: BrainDumpContext) async -> BrainDumpResult? {
        // Not a task group: that would wait for a model that is slow to stop.
        let (answers, answer) = AsyncStream.makeStream(of: BrainDumpResult?.self, bufferingPolicy: .bufferingOldest(1))
        let asking = Task { answer.yield(try? await parser.parse(text, in: context)) }
        let waiting = Task { try? await Task.sleep(for: patience); answer.yield(nil) }
        defer { asking.cancel(); waiting.cancel() }
        for await result in answers { return result }
        return nil
    }
}
