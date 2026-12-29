import Foundation
import Testing
@testable import Pitaka

private var manila: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Manila")!
    return calendar
}
private let noon = try! Date("2026-12-27T12:00:00+08:00", strategy: .iso8601)
private let context = BrainDumpContext(places: [
    .init(name: "Cash", isCash: true), .init(name: "Landbank"), .init(name: "Maya Wallet", aliases: ["Maya"]), .init(name: "Maya Savings"),
    .init(name: "GCash Wallet", aliases: ["GCash"]), .init(name: "GSave"),
], categories: Sample.categories, keywords: Sample.keywords, currencyCode: "PHP", calendar: manila, now: noon)

private enum Sample {
    static let categories = [
        Category("food", "Food", symbol: "a", kind: .expense), Category("groceries", "Groceries", symbol: "a", kind: .expense),
        Category("transport", "Transport", symbol: "a", kind: .expense), Category("other", "Other", symbol: "a", kind: .expense),
        Category("salary", "Salary", symbol: "a", kind: .income), Category("other-income", "Other income", symbol: "a", kind: .income),
    ]
    static let keywords = ["food": ["lunch", "snack", "coffee", "grab food"], "transport": ["grab", "pamasahe"], "salary": ["sweldo"]]
}
private func read(_ text: String) -> BrainDumpResult { RuleExpenseParser().read(text, in: context) }
/// "300 Grab transport -" per entry: amount, title, category, account.
private func brief(_ text: String) -> [String] {
    read(text).drafts.map { "\($0.amount) \($0.title)|\($0.suggestedCategory)|\($0.suggestedAccountName ?? "-")" }
}

@Suite struct BrainDumpParserTests {
    @Test func readsTheTwoExamples() {
        #expect(brief("300 grab, 200 lunch gcash, 60 snack cash") == ["300 Grab|transport|-", "200 Lunch|food|GCash Wallet", "60 Snack|food|Cash"])
        let second = read("1.5k groceries maya, 50 pamasahe, 15 instapay fee")
        #expect(brief("1.5k groceries maya, 50 pamasahe, 15 instapay fee") == ["1500 Groceries|groceries|Maya Wallet", "50 Pamasahe|transport|-", "15 Instapay fee|other|-"])
        #expect(second.drafts.allSatisfy { $0.type == "expense" && !$0.needsAttention } && second.unparsedSegments.isEmpty)
    }

    @Test(arguments: ["300 grab 200 lunch gcash 60 snack cash", "grab 300 lunch 200 gcash 60 snack cash", "300 grab and 200 lunch gcash and 60 snack cash",
                      "₱300 for grab. P200 lunch using G Cash. 60 pesos snack, cash", "300 grab\n200 lunch g-cash\n• 60 snack cash", "php300 grab;200php lunch via GCASH; 60.00 snack CASH"])
    func readsTheSameThingSaidDifferently(text: String) {
        #expect(brief(text) == ["300 Grab|transport|-", "200 Lunch|food|GCash Wallet", "60 Snack|food|Cash"])
        #expect(read(text).unparsedSegments.isEmpty)
    }

    @Test(arguments: [("1,500 rent", "1500"), ("1.5k rent", "1500"), ("2K rent", "2000"), ("1,234,567.89 rent", "1234567.89"), ("0.10 rent", "0.1"), ("rent ₱ 99.05", "99.05"), ("0.3k rent", "300")])
    func readsAmountsExactly(text: String, amount: String) { #expect(read(text).drafts.map(\.amount) == [d(amount)]) }

    @Test func numbersInsideNamesAreNotAmounts() {
        #expect(brief("7-11 150") == ["150 7-11|other|-"])
        #expect(brief("150 lunch 8pm") == ["150 Lunch 8pm|food|-"])
        let count = read("2 coffee 150")
        #expect(count.drafts.map(\.amount) == [150] && count.drafts[0].title == "2 coffee" && count.drafts[0].needsAttention)
        #expect(brief("mac and cheese 150") == ["150 Mac and cheese|other|-"])
        #expect(brief("grab food 250") == ["250 Grab food|food|-"])
    }

    @Test(.enabled(if: AppDefaults.baseCurrencyCode == "PHP")) func readsTaglishAndLocalShorthand() {
        var real = context
        real.places[1].aliases = AppDefaults.accountNicknames["Landbank"] ?? []
        (real.categories, real.keywords) = (AppDefaults.categories, AppDefaults.categoryKeywords)
        func brief(_ text: String) -> [String] {
            RuleExpenseParser().read(text, in: real).drafts.map { "\($0.type) \($0.amount) \($0.title)|\($0.suggestedCategory)|\($0.suggestedAccountName ?? "-")|\($0.suggestedDestinationName ?? "-")|\($0.fee ?? 0)" }
        }
        #expect(brief("300 grab, 1,250.50 groceries maya, 1.5k rent landbank, 50 pamasahe cash") == [
            "expense 300 Grab|transport|-|-|0", "expense 1250.5 Groceries|groceries|Maya Wallet|-|0", "expense 1500 Rent|other|Landbank|-|0", "expense 50 Pamasahe|transport|Cash|-|0"])
        #expect(brief("bumili ako ng kape 120 gcash, nagbayad ng meralco 1.2k lbp") == ["expense 120 Kape|food|GCash Wallet|-|0", "expense 1200 Meralco|other|Landbank|-|0"])
        #expect(brief("300 grab / merienda 60 cash") == ["expense 300 Grab|transport|-|-|0", "expense 60 Merienda|food|Cash|-|0"])
        #expect(brief("2k lbp to maya 15 instapay") == ["transfer 2000 Transfer||Landbank|Maya Wallet|15"])
        #expect(brief("transfer 1k landbank to gcash instapay 25; 500 gcash to gsave") == ["transfer 1000 Transfer||Landbank|GCash Wallet|25", "transfer 500 Transfer||GCash Wallet|GSave|0"])
        #expect(brief("load 100 gcash") == ["expense 100 Load|other|GCash Wallet|-|0"])
    }

    @Test func nothingIsDroppedSilently() {
        let result = read("300 grab, call the bank, $20 steam, 1.500 what gcash, three hundred taxi")
        #expect(result.drafts.map(\.title) == ["Grab"])
        #expect(result.unparsedSegments == ["call the bank", "$20 steam", "1.500 what gcash", "three hundred taxi"])
        #expect(read("").drafts.isEmpty && read(" , . ").unparsedSegments.isEmpty)
        // An amount alone is kept and marked.
        #expect(read("300").drafts.first?.needsAttention == true)
    }

    @Test func transfersNeedBothSides() {
        let move = read("500 gcash to maya 15 fee").drafts
        #expect(move.count == 1 && move[0].type == "transfer" && move[0].fee == 15 && !move[0].needsAttention)
        #expect(move[0].suggestedAccountName == "GCash Wallet" && move[0].suggestedDestinationName == "Maya Wallet")
        let later = read("transfer 500 from landbank to gcash, 15 instapay fee").drafts
        #expect(later.count == 1 && later[0].fee == 15 && later[0].suggestedAccountName == "Landbank" && later[0].suggestedDestinationName == "GCash Wallet")
        let cashIn = read("cash in 1k gcash").drafts
        #expect(cashIn[0].type == "transfer" && cashIn[0].suggestedAccountName == "Cash" && cashIn[0].suggestedDestinationName == "GCash Wallet")
        let out = read("withdraw 2k landbank").drafts
        #expect(out[0].suggestedAccountName == "Landbank" && out[0].suggestedDestinationName == "Cash" && !out[0].needsAttention)
        #expect(read("transfer 500 to maya").drafts[0].needsAttention)
        // Money to a person is spending.
        #expect(read("sent 500 to mama gcash").drafts[0].type == "expense")
        #expect(brief("60 snack cash in the mall")[0].hasSuffix("|food|Cash"))
        // Two accounts and no direction.
        #expect(read("200 lunch gcash maya").drafts[0].needsAttention)
    }

    @Test func sharedAccountsDaysAndIncome() {
        #expect(brief("200 lunch, 60 snack maya, 50 coffee, all gcash").map { $0.split(separator: "|").last } == ["GCash Wallet", "Maya Wallet", "GCash Wallet"])
        #expect(brief("200 lunch, gcash") == ["200 Lunch|food|GCash Wallet"])
        #expect(read("yesterday: 200 lunch, 60 snack").drafts.map(\.daysAgo) == [1, 1])
        let days = read("200 lunch kahapon, 60 snack").drafts
        #expect(days.map(\.daysAgo) == [1, 0] && days[0].title == "Lunch")
        let pay = read("20k sweldo landbank").drafts[0]
        #expect(pay.type == "income" && pay.suggestedCategory == "salary" && pay.amount == 20_000)
        var real = context
        real.categories = AppDefaults.categories
        let study = RuleExpenseParser().read("5k stipend landbank, 2k allowance gcash", in: real).drafts
        #expect(study.map(\.type) == ["income", "income"] && study.map(\.suggestedCategory) == ["stipend", "allowance"])
        var learned = context
        learned.remembered = ["aling nena": "groceries"]
        #expect(RuleExpenseParser().read("80 aling nena", in: learned).drafts[0].suggestedCategory == "groceries")
    }
}

/// Alerts with invented names and numbers.
@Suite struct BankAlertTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let text: String, type: String, amount: String, title: String, from: String?
        var to: String?, fee: String?, reference: String?
        var testDescription: String { text }
    }
    static let cases = [
        Case(text: "You have paid PHP 450.00 to MERCURY DRUG using your Maya Wallet. Ref No. 123456", type: "expense", amount: "450", title: "MERCURY DRUG", from: "Maya Wallet", reference: "123456"),
        Case(text: "You have sent PHP 500.00 of GCash to JUAN D. on 12-20-2026 3:45 PM. Your new balance is PHP 1,234.56. Ref. No. 7001234567890.", type: "expense", amount: "500", title: "JUAN D", from: "GCash Wallet", reference: "7001234567890"),
        Case(text: "GCash\nYou have received PHP 1,250.50 of GCash from MARIA S. Your new balance is PHP 9,000.00. Ref No. 7001234567891", type: "income", amount: "1250.50", title: "MARIA S", from: "GCash Wallet", reference: "7001234567891"),
        Case(text: "LANDBANK: You have transferred PHP 2,000.00 from your LANDBANK account XX1234 to GCash. Fee: PHP 15.00. Ref No. LB2026122000123", type: "transfer", amount: "2000", title: "GCash", from: "Landbank", to: "GCash Wallet", fee: "15", reference: "LB2026122000123"),
        Case(text: "Landbank Advisory: PHP 1,000.00 was withdrawn from your account ending 1234. Available balance: PHP 8,000.00. Ref No. 998877665", type: "transfer", amount: "1000", title: "Transfer", from: "Landbank", to: "Cash", reference: "998877665"),
        Case(text: "Maya: Your payment of P89.00 to SARI STORE was successful plus P5.00 convenience fee. Reference ID: A1B2C3D4E5", type: "expense", amount: "89", title: "SARI STORE", from: "Maya Wallet", fee: "5", reference: "A1B2C3D4E5"),
        Case(text: "Maya\nAmount: PHP 320.00\nFee: PHP 10.00\nTotal: PHP 330.00\nPaid to: CAFE LUNA\nReference No: 556677889900", type: "expense", amount: "320", title: "CAFE LUNA", from: "Maya Wallet", fee: "10", reference: "556677889900"),
        Case(text: "You received P3920.00 from ECPay. A 2% fee P80.00 was applied for exceeding the P8000.00 monthly limit for OTC cash-in. Ref no. 7001234567892", type: "transfer", amount: "3920", title: "ECPay", from: "Cash", fee: "80", reference: "7001234567892"),
    ]

    @Test(arguments: cases) func readsAnAlert(_ alert: Case) throws {
        let result = read(alert.text)
        #expect(result.unparsedSegments.isEmpty)
        try #require(result.drafts.count == 1, "\(result)")
        let draft = result.drafts[0]
        #expect(draft.type == alert.type && draft.amount == d(alert.amount) && draft.fee == alert.fee.map(d), "\(draft)")
        #expect(draft.suggestedAccountName == alert.from && draft.suggestedDestinationName == alert.to, "\(draft)")
        #expect(draft.referenceNumber == alert.reference && draft.title == alert.title, "\(draft)")
    }

    @Test func alertsAndNotesMix() {
        let result = read("300 grab, 200 lunch gcash\n\nYou have paid PHP 450.00 to MERCURY DRUG using your Maya Wallet. Ref No. 123456. You have paid PHP 80.00 to CAFE LUNA using your Maya Wallet. Ref No. 123457\n60 snack cash\ncall the bank")
        #expect(result.drafts.map(\.amount) == [300, 200, 450, 80, 60])
        #expect(result.drafts.map(\.referenceNumber) == [nil, nil, "123456", "123457", nil])
        #expect(result.unparsedSegments == ["call the bank"])
    }

    @Test func anAlertWithoutAClearAmountIsHandedBack() {
        let foreign = "You have paid USD 20.00 (PHP 1,180.00) to STEAM using your Maya Wallet. Ref No. 123456"
        #expect(read(foreign).drafts.isEmpty && read(foreign).unparsedSegments == [foreign])
    }
}

private struct Stub: EntrySuggesting {
    var items: [SuggestedEntry] = []
    var delay = Duration.zero
    var fails = false
    var isAvailable = true
    func prepare(instructions: String) async {}
    func entries(for note: String, instructions: String) async throws -> [SuggestedEntry] {
        // A model that ignores being cancelled.
        if delay > .zero { await Task.detached { try? await Task.sleep(for: delay) }.value }
        if fails { throw CancellationError() }
        return items
    }
}

@Suite struct BrainDumpModelRulesTests {
    private func item(_ amount: String, _ category: String, fee: String = "", title: String = "x", type: String = "expense") -> SuggestedEntry {
        .init(amount: amount, fee: fee, title: title, category: category, type: type)
    }

    @Test func asksTheModelOnlyWhenItCanHelp() async {
        func engine(_ stub: Stub?, _ text: String = "300 zzz") async -> ParsingEngineUsed {
            await BrainDumpRouter(model: stub, patience: .milliseconds(300)).parse(text, in: context).engineUsed
        }
        let good = Stub(items: [item("300", "food")])
        #expect(await engine(good) == .foundationModels)
        #expect(await engine(good, "300 grab") == .regexFallback)
        #expect(await engine(nil) == .regexFallback)
        #expect(await engine(Stub(items: good.items, isAvailable: false)) == .regexFallback)
        #expect(await engine(Stub(fails: true)) == .regexFallback)
        #expect(await engine(Stub(items: [item("3000", "food")])) == .regexFallback)
        let start = ContinuousClock.now
        #expect(await engine(Stub(items: good.items, delay: .seconds(5))) == .regexFallback)
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func theModelMayChangeWordsButNeverNumbers() throws {
        let rules = read("1.5k aling nena, 300 grab")
        func merge(_ items: [SuggestedEntry]) throws -> [ExpenseDraft] { try ModelExpenseParser.merge(items, into: rules, context: context).drafts }
        let good = try merge([item("1.5k", "groceries"), item("300", "food")])
        // An unknown word gets the model's category; a known one keeps its own.
        #expect(good.map(\.suggestedCategory) == ["groceries", "transport"] && good.map(\.amount) == [1500, 300] && good[0].title == "Aling nena" && good.map(\.needsAttention) == [true, false])
        #expect(try merge([item("1500", "made-up"), item("300", "food")])[0].suggestedCategory == "other")
        for bad in [[item("1.5k", "food")], [item("1.5k", "food"), item("30", "food")], [item("1.5k", "food"), item("300", "food"), item("5", "food")], [item("1.5k", "food", fee: "10"), item("300", "food")]] {
            #expect(throws: ModelExpenseParser.Failure.self) { _ = try merge(bad) }
        }
    }

    @Test func aRescuedSegmentIsMarkedForChecking() throws {
        let lost = BrainDumpResult(drafts: [], unparsedSegments: ["Maya 450.00 settled Mercury"], engineUsed: .regexFallback)
        let result = try ModelExpenseParser.merge([item("450.00", "food", title: "Mercury")], into: lost, context: context)
        #expect(result.unparsedSegments.isEmpty && result.drafts[0].needsAttention && result.drafts[0].amount == 450 && result.drafts[0].title == "Mercury")
        #expect(result.drafts[0].suggestedAccountName == "Maya Wallet")
        // Words that were never typed are dropped.
        #expect(try ModelExpenseParser.merge([item("450.00", "food", title: "Netflix")], into: lost, context: context).drafts[0].title.isEmpty)
    }

    #if canImport(FoundationModels)
    /// Runs only where Apple Intelligence is on. Whatever the model says, the numbers must hold.
    @available(iOS 26, *)
    @Test func theRealModelKeepsTheNumbers() async throws {
        let model = AppleLanguageModel()
        guard model.isAvailable else { print("MODEL not available for \(Locale.current.identifier)"); return }
        let router = BrainDumpRouter(model: model, patience: .seconds(20))
        for text in ["1.5k aling nena maya, 50 pamasahe, 200 pasalubong gcash", "850 meralco, 300 grab"] {
            await router.prepare(for: context)
            let start = ContinuousClock.now
            let result = await router.parse(text, in: context)
            print("MODEL \(result.engineUsed) in \(ContinuousClock.now - start): \(result.drafts.map { "\($0.amount) \($0.title) \($0.suggestedCategory)" })")
            #expect(result.drafts.map(\.amount) == read(text).drafts.map(\.amount))
        }
    }
    #endif
}

@MainActor
@Suite struct BrainDumpFlowTests {
    private func model(_ f: Fixture, _ text: String) async throws -> BrainDumpModel {
        let model = BrainDumpModel(model: nil)
        model.prepare(accounts: try f.context.fetch(.init()), history: try f.rows())
        model.text = text
        await model.read()
        return model
    }

    @Test func savesEverythingTogether() async throws {
        let f = try Fixture()
        let model = try await model(f, "300 grab cash, 200 lunch gcash, 500 gcash to maya 15 fee, 1.5k salary landbank")
        #expect(model.stage == .review && model.canSave && model.spent == 515)
        #expect(model.save(with: f.ledger))
        #expect(try f.rows().count == 4)
        #expect(try f.account("Cash").balance == -300 && f.account("GCash").balance == -715 && f.account("Maya").balance == 500 && f.account("Landbank").balance == 1500)
    }

    @Test func whatCouldNotBeReadStaysAfterSaving() async throws {
        let f = try Fixture()
        let model = try await model(f, "300 grab, call the bank")
        #expect(!model.save(with: f.ledger) && model.stage == .writing && model.text == "call the bank" && model.message != nil)
        #expect(try f.rows().count == 1)
        await model.read()
        #expect(model.stage == .writing && model.text == "call the bank")
    }

    @Test func nothingIsSavedUntilEveryEntryIsComplete() async throws {
        let f = try Fixture()
        let model = try await model(f, "300 grab, transfer 500 to maya")
        #expect(!model.canSave && !model.save(with: f.ledger))
        #expect(try f.rows().isEmpty)
        var move = model.drafts[1]
        #expect(model.problem(move) == "Choose where it came from" && model.warning(move) != nil)
        move.suggestedAccountName = "GCash"
        model.update(move)
        #expect(model.warning(model.drafts[1]) == nil && model.save(with: f.ledger))

        // The ledger itself refuses a batch with one bad entry.
        let cash = try f.account("Cash")
        #expect(throws: LedgerError.accountRequired) {
            try f.ledger.saveTogether([TransactionDraft(type: .expense, amount: 5, account: cash), TransactionDraft(type: .expense, amount: 5)])
        }
        #expect(try f.rows().count == 2)
    }

    @Test(.enabled(if: AppDefaults.baseCurrencyCode == "PHP")) func aRepeatedAlertIsNoticed() async throws {
        let f = try Fixture()
        let alert = "You have paid PHP 450.00 to MERCURY DRUG using your GCash Wallet. Ref No. 123456"
        let first = try await model(f, alert)
        #expect(first.warning(first.drafts[0]) == nil && first.save(with: f.ledger))
        #expect(try f.rows().first?.referenceNumber == "123456")
        let second = try await model(f, alert)
        #expect(second.warning(second.drafts[0]) == "Already logged")
        let twice = try await model(try Fixture(), alert + "\n" + alert)
        #expect(twice.drafts.count == 2 && twice.warning(twice.drafts[1]) == "Already logged")
    }
}
