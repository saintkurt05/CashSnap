import Foundation
import SwiftData
import Testing
@testable import Pitaka

/// Real layouts with invented names and numbers.
private enum Sample {
    static func email(bank: String = "G-XCHANGE, INC. (GCASH)", to: String = "09170001234", name: String = "MARIA SANTOS", total: String = "515.00",
                      reference: String = "202509250000000161") -> String {
        """
        LANDBANK iAccess Transaction Confirmation

        LAND BANK OF THE PHILIPPINES

        We would like to inform you that your Fund Transfer via InstaPay transaction with reference number \(reference) has been successfully processed with the following details:

        Source Account: 1234567890
        Destination Account: \(to)
        Receiving Bank: \(bank)
        Recipient Name: \(name)
        Transfer Amount: PHP 500.00
        Fee: PHP 15.00
        Total Amount: PHP \(total)
        Date and Time: 2025/09/25 16:27:49

        Never share your OTP or password with anyone.
        """
    }
    /// As Vision reads the mobile app: wrapped values, and no mention of Landbank.
    static let appScreen = """
    02:05
    Transaction Details
    Successful
    Transaction Reference Number
    MBADD25092100000000123456
    September 21, 2025 12:51:53 PM
    Transaction Details
    Transaction Name  Fund Transfer to Other
    Bank via InstaPay QR
    from Savings Account
    Transaction Date  Sunday, September 21,
    and Time  2025; 12:51:53 PM
    Transfer From  SA : 1234567890
    Transfer To  Maya Philippines Inc :
    639170001234
    Recipient Name  MARIA CLARA G
    SANTOS
    Amount  PHP 15,000.00
    Purpose  Payment
    Service Charge  PHP 0.00
    InstaPay Ref no  0003000000123
    """
    static let mayaPayment = "Success! You paid PHP158.00 at ALFAMART-0001-TNA QR. REMINDER: Never open links sent via text. Ref. No. ab12c3d45ef6. Invoice no. 100200"
}

private var manila: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Manila")!
    return calendar
}
private func moment(_ text: String) -> Date { try! Date(text + "+08:00", strategy: .iso8601) }
private func parse(_ text: String) -> ParsedReceipt? { LandbankMessageParser(calendar: manila).parse(text.components(separatedBy: "\n")) }

@Suite struct LandbankMessageParserTests {
    private func check(_ receipt: ParsedReceipt?, _ note: Comment) throws {
        let receipt = try #require(receipt, note)
        #expect(receipt.provider == .landbank && receipt.destination == .gcash && receipt.suggestedType == "transfer", note)
        #expect(receipt.amount == 500 && receipt.fee == 15 && receipt.sumsAgree && receipt.confidence == .high, note)
        #expect(receipt.referenceNumber == "202509250000000161" && receipt.destinationAccount == "09170001234", note)
        #expect(receipt.recipientOrMerchant == "MARIA SANTOS" && receipt.transactionDate == moment("2025-09-25T16:27:00"), note)
    }

    @Test func readsTheEmailHoweverItIsLaidOut() throws {
        let email = Sample.email()
        try check(parse(email), "as sent")
        // Vision puts a value under its label, or two spaces across from it.
        try check(parse(email.replacing(#/: (?=\S+)/#, with: ":\n")), "values on the next row")
        try check(parse(email.replacing(#/(Account|Bank|Name|Amount|Fee|Time): /#, with: { "\($0.output.1)  " })), "columns")
        try check(parse(email.replacing(#/\s+/#, with: " ")), "all on one line")
        // The receipt reader, which screenshots go through, gives the same answer.
        try check(ReceiptParser(calendar: manila).parse(email.components(separatedBy: "\n")), "as a receipt")
    }

    @Test func readsTheMobileAppScreen() throws {
        let receipt = try #require(parse(Sample.appScreen))
        #expect(receipt.provider == .landbank && receipt.destination == .maya && receipt.amount == 15_000 && receipt.fee == 0 && receipt.confidence == .high)
        #expect(receipt.referenceNumber == "MBADD25092100000000123456" && receipt.destinationAccount == "639170001234")
        #expect(receipt.recipientOrMerchant == "MARIA CLARA G SANTOS" && receipt.transactionDate == moment("2025-09-21T12:51:00"))
    }

    @Test func theTotalIsNeverTheAmount() throws {
        let wrong = try #require(parse(Sample.email(total: "815.00")))
        #expect(wrong.amount == 500 && wrong.fee == 15 && !wrong.sumsAgree && wrong.confidence == .partial)
        let noFee = try #require(parse(Sample.email().replacingOccurrences(of: "Fee: PHP 15.00\n", with: "")))
        #expect(noFee.amount == 500 && noFee.fee == 15)
        let onlyTotal = try #require(parse(Sample.email().replacingOccurrences(of: "Transfer Amount: PHP 500.00\n", with: "")))
        #expect(onlyTotal.amount == 500 && onlyTotal.fee == 15)
        let large = try #require(parse(Sample.email(total: "1,515.00").replacingOccurrences(of: "PHP 500.00", with: "PHP 1,500.00")))
        #expect(large.amount == 1500 && large.sumsAgree)
    }

    @Test func aBillIsSpending() throws {
        let bill = Sample.email().replacingOccurrences(of: "Fund Transfer via InstaPay", with: "Bills Payment").replacingOccurrences(of: "Recipient Name: MARIA SANTOS", with: "Biller Name: MERALCO")
        let receipt = try #require(parse(bill))
        #expect(receipt.suggestedType == "expense" && receipt.recipientOrMerchant == "MERALCO" && receipt.destination == nil)
    }

    @Test(arguments: [
        "LANDBANK iAccess: Your One-Time PIN is 123456. Do not share it with anyone.",
        "Use OTP 482913 to confirm your transfer of PHP 500.00. Ref No. 7001234567890",
        "You have successfully logged in to LANDBANK iAccess on 2025/09/25 16:27:49.",
        "Your iAccess password was reset. If this wasn't you, call us.",
        "Get PHP 100 cashback when you pay bills with Landbank until Dec 31!",
        "Your transfer of PHP 500.00 failed. Ref No. 7001234567890", "",
    ]) func skipsWhatIsNotAPayment(text: String) { #expect(BankMessageParser(calendar: manila).parse(text) == .ignored) }

    @Test func aPaymentWithoutAReferenceOrWithAWrongTotalIsNotLoggedAlone() {
        #expect(BankMessageParser(calendar: manila).parse("Maya: You have paid PHP 450.00 to MERCURY DRUG.") == .unclear)
        #expect(BankMessageParser(calendar: manila).parse(Sample.email(total: "815.00")) == .unclear)
    }

    @Test func oneReferenceHasOneSpelling() {
        #expect(PaymentReference.canonical("LBP-202509250000000161") == PaymentReference.canonical("2025 0925 0000 0001 61"))
        #expect(PaymentReference.canonical("ab12c3d45ef6") == "AB12C3D45EF6" && PaymentReference.canonical("LB20261214000987") == "LB20261214000987")
    }

    @Test(arguments: [("09170001234", OwnAccounts.Verdict.mine), ("+63 917 000 1234", .mine), ("1234", .mine), ("Maria G. Santos", .mine), ("0999 888 7777, maria santos", .mine),
                      ("0999 888 7777", .someoneElse), ("9999", .someoneElse), ("MARIA", .someoneElse), ("", .unknown)])
    func knowsYourOwnAccount(saved: String, expected: OwnAccounts.Verdict) throws {
        let receipt = try #require(parse(Sample.email()))
        #expect(OwnAccounts.verdict(on: receipt, identifiers: saved.components(separatedBy: ",").map(\.trimmed).filter { !$0.isEmpty }) == expected)
    }

    @Test func maskedNumbersCompareOnlyWhatShows() throws {
        let receipt = try #require(parse(Sample.email(to: "0917XXX1234", name: "M•••A S.")))
        #expect(OwnAccounts.verdict(on: receipt, identifiers: ["09170001234"]) == .mine)
        #expect(OwnAccounts.verdict(on: receipt, identifiers: ["09170009999"]) == .someoneElse)
        #expect(OwnAccounts.verdict(on: receipt, identifiers: ["MARIA SANTOS"]) == .unknown)
    }
}

@MainActor
@Suite struct MessageIngestionTests {
    private func processor(_ f: Fixture, gcash: String? = nil, maya: String? = nil) throws -> MessageIngestionProcessor {
        let own = OwnAccounts(defaults: try #require(UserDefaults(suiteName: "Ingest-\(UUID().uuidString)")))
        if let gcash { own.setText(gcash, for: try f.account("GCash")) }
        if let maya { own.setText(maya, for: try f.account("Maya")) }
        return MessageIngestionProcessor(context: f.context, own: own)
    }
    private func log(_ text: String, _ processor: MessageIngestionProcessor) throws -> (row: Pitaka.Transaction, entry: MessageIngestionProcessor.Entry) {
        guard case let .logged(row, entry) = try processor.ingest(text) else { throw LedgerError.notEditable }
        return (row, entry)
    }
    private func netWorth(_ f: Fixture) throws -> Decimal { try ["Cash", "Maya", "GCash", "Landbank"].reduce(0) { try $0 + f.account($1).balance } }

    @Test func aTransferToYourselfMovesMoneyAndUndoPutsItBack() throws {
        let f = try Fixture(), processor = try processor(f, gcash: "0917 000 1234")
        let (row, entry) = try log(Sample.email(), processor)
        #expect(row.type == .transfer && row.amount == 500 && row.feeAmount == 15 && row.referenceNumber == "202509250000000161")
        #expect(try f.account("Landbank").balance == -515 && f.account("GCash").balance == 500 && netWorth(f) == -15)
        #expect(LedgerTotals(try f.rows()).fees == 15)
        #expect(entry.summary == "Transfer • \(Format.money(500)) Landbank → GCash (+\(Format.moneyWhole(15)) fee)")
        try processor.undo(row.id)
        #expect(try f.rows().isEmpty && f.account("Landbank").balance == 0 && f.account("GCash").balance == 0)
    }

    @Test func aTransferToSomeoneElseIsSpending() throws {
        let f = try Fixture(), processor = try processor(f, gcash: "0999 888 7777")
        let (row, entry) = try log(Sample.email(), processor)
        #expect(row.type == .expense && row.amount == 500 && row.feeAmount == 15 && row.note == "MARIA SANTOS")
        #expect(try f.account("Landbank").balance == -515 && f.account("GCash").balance == 0)
        #expect(entry.summary == "Landbank • -\(Format.money(500)) to MARIA SANTOS (+\(Format.moneyWhole(15)) fee)")
        #expect(OwnAccounts.destination(of: row.id, in: processor.own.defaults.string(forKey: OwnAccounts.questionKey) ?? "") == nil)
    }

    @Test func withNothingSavedItAsksAndConvertsInOneStep() throws {
        let f = try Fixture(), processor = try processor(f)
        let row = try log(Sample.email(), processor).row
        func question() -> UUID? { OwnAccounts.destination(of: row.id, in: processor.own.defaults.string(forKey: OwnAccounts.questionKey) ?? "") }
        let gcash = try f.account("GCash")
        #expect(row.type == .expense && question() == gcash.id)
        try processor.convertToTransfer(row, destination: gcash.id)
        #expect(try row.type == .transfer && f.account("Landbank").balance == -515 && gcash.balance == 500 && f.rows().count == 1)
        #expect(row.referenceNumber == "202509250000000161" && question() == nil)
    }

    @Test func theSamePaymentIsLoggedOnceWhicheverWayItArrives() throws {
        let f = try Fixture(), processor = try processor(f, gcash: "1234")
        _ = try log(Sample.email(), processor)
        guard case .duplicate = try processor.ingest(Sample.email()) else { Issue.record("Logged twice"); return }
        // A screenshot of it, on the logging sheet.
        let sheet = QuickLogModel(own: processor.own)
        sheet.prepare(accounts: try f.context.fetch(.init()), history: try f.rows(), assets: [], fx: nil)
        sheet.apply(ReceiptParser().parse(Sample.email(reference: "2025 0925 0000 0001 61").replacingOccurrences(of: "2025 0925 0000 0001 61", with: "202509250000000161").components(separatedBy: "\n")))
        #expect(sheet.loggedBefore != nil && sheet.mode == .transfer)
        #expect(try f.rows().count == 1)
    }

    @Test func theArrivingHalfOfATransferIsNotIncome() throws {
        let received = "You have received PHP 500.00 of GCash from MARIA SANTOS on 09-25-2025 4:28 PM. Ref. No. 7001234567890."
        let f = try Fixture(), processor = try processor(f, gcash: "1234")
        _ = try log(Sample.email(), processor)
        guard case .duplicate = try processor.ingest(received) else { Issue.record("Counted twice"); return }
        #expect(try f.account("GCash").balance == 500)
        // The other way round, both are kept and the message says so.
        let g = try Fixture(), other = try self.processor(g, gcash: "1234")
        #expect(try log(received, other).row.type == .income)
        #expect(try log(Sample.email(), other).entry.countedTwice)
    }

    @Test func aMayaTextLogsTheShopAndItsCategory() throws {
        let f = try Fixture(), row = try log(Sample.mayaPayment, try processor(f)).row
        #expect(row.type == .expense && row.amount == 158 && row.note == "ALFAMART-0001-TNA QR" && row.referenceNumber == "ab12c3d45ef6")
        #expect(try f.account("Maya").balance == -158 && row.categoryID != nil)
    }

    @Test func nothingIsLoggedWhenTheAccountIsUnknownOrGone() throws {
        let f = try Fixture(), processor = try processor(f)
        guard case .unclear = try processor.ingest("You have paid PHP 80.00 to CAFE LUNA. Ref No. 7001234567890") else { Issue.record("Guessed an account"); return }
        try AccountLifecycleService(context: f.context).delete(try f.account("Landbank"))
        guard case .unclear = try processor.ingest(Sample.email()) else { Issue.record("Used another account"); return }
        #expect(try f.rows().isEmpty)
    }
}
