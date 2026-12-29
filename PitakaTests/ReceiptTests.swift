import CoreImage
import Foundation
import Testing
import UIKit
@testable import Pitaka

private var manila: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Manila")!
    return calendar
}
private func moment(_ text: String) -> Date { try! Date(text + ":00+08:00", strategy: .iso8601) }
private func parse(_ text: String) -> ParsedReceipt {
    ReceiptParser(calendar: manila, now: moment("2026-12-27T16:00")).parse(text.components(separatedBy: "\n"))
}

/// Made-up receipts. The layouts follow what these apps are known to show, with invented names and numbers.
private enum Sample {
    static let expressSend = """
    3:45  87
    Express Send
    JU•N D.
    +63 917 000 1234
    Sent via GCash
    Amount  500.00
    Total Amount Sent  ₱500.00
    Ref No. 5012 345 678901  Dec 5, 2026 3:45 PM
    """
    static let gcashToMaya = """
    Transfer Money
    Sent via GCash
    Bank Name  Maya Philippines, Inc.
    Account Name  MARIA SANTOS
    Account Number  09170001234
    Amount  ₱1,500.00
    InstaPay Fee  ₱15.00
    Total Amount  ₱1,515.00
    Reference No.  1029384756012
    Date  05 Dec 2026, 09:07 AM
    """
    static let mayaMerchant = """
    maya
    Paid to
    JOLLIBEE AYALA
    -₱245.50
    Completed
    Amount  ₱245.50
    Convenience fee  Free
    Transaction date  12 Dec 2026, 12:30 PM
    Reference ID  A1B2 C3D4 E5F6
    """
    static let landbank = """
    LANDBANK Mobile Banking
    Fund Transfer Successful
    Transaction Date: 12/14/2026 08:05:33 PM
    From Account: XXXX-XXXX-12
    Account Name: PEDRO REYES
    To Account: G-Xchange, Inc. (GCash)
    Account Name: ANA CRUZ
    Transfer Amount: PHP 2,000.00
    Service Fee: PHP 25.00
    Total Amount: PHP 2,025.00
    Available Balance: PHP 54,320.10
    Reference Number: LB20261214000987
    """
    static let cashInText = """
    Today 10:15
    You received P3920.00 from
    ECPay. A 2% fee P80.00 was
    applied for exceeding the
    P8000.00 monthly limit for OTC
    cash-in. Ref no. 7001234567890
    Text Message • SMS
    """
    static let kiosk = """
    Electronic Commerce Payments, Inc.
    BIR VAT REG TIN:  000-111-222-0000
    Terminal No.:  123456
    AR No.:  123456-0000001234
    Date and Time:  2026-12-27 10:15:20
    Type of Transaction:  TOP-UP WALLET
    Biller/Service:  GCASH
    Mobile No:  09170001234
    Customer Name:  MARIA SANTOS
    Amount :  4,000.00
    Less Service Fee:  0.00
    Net Amount:  4,000.00
    VATable Sales:  0.00
    VAT Amount :  0.00
    Total Amount:  4,000.00
    Total Amount Inserted:  4,000.00
    For GCash concerns, please call 2882
    """
}

@Suite struct ReceiptParserTests {
    @Test func aCashInTextIsYourOwnMoneyNotIncome() {
        let receipt = parse(Sample.cashInText)
        #expect(receipt.suggestedType == "transfer" && receipt.cashIn == .overTheCounter)
        #expect(receipt.amount == 3920 && receipt.fee == 80 && receipt.referenceNumber == "7001234567890")
        #expect(receipt.transactionDate == moment("2026-12-27T10:15") && receipt.recipientOrMerchant == "ECPay")
        #expect(receipt.provider == .unknown && receipt.destination == nil && receipt.confidence == .partial)
        // The sender's name at the top settles which wallet, and the text may wrap anywhere.
        let named = parse("GCash\n" + Sample.cashInText.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "Today 10:15 ", with: "Today 10:15\n"))
        #expect(named.provider == .gcash && named.destination == .gcash && named.confidence == .high)
        #expect(named.amount == 3920 && named.fee == 80)
        // A time still ahead means the message isn't from today.
        #expect(parse("Today 23:10\nYou received P5.00 from A B. Ref no. 7001234567890").transactionDate == nil)
        #expect(parse("Yesterday 23:10\nYou received P5.00 from A B. Ref no. 7001234567890").transactionDate == moment("2026-12-26T23:10"))
        // Money from a person is still income.
        #expect(parse("You received P5.00 from ANA C. Ref no. 7001234567890").suggestedType == "income")
        #expect(parse("You received P5.00 from ANA CRUZ in your Maya Wallet. Ref no. 7001234567890").recipientOrMerchant == "ANA CRUZ")
    }

    @Test func readsAMayaPurchaseBesideItsLogo() {
        // Vision reads the round logo as a letter on the amount's row.
        let receipt = parse("01:54  1\nApproved Purchase on\n- P90.00  m\nJOLLIBEE JB0001\n• Processing  Dec 26, 2026, 23:28\nfinal amount once successfully settled with the\nmerchant.\nReference ID  6361 0000 2222\nmaya\nGet help")
        #expect(receipt.provider == .maya && receipt.amount == 90 && receipt.recipientOrMerchant == "JOLLIBEE JB0001")
        #expect(receipt.referenceNumber == "636100002222" && receipt.transactionDate == moment("2026-12-26T23:28") && receipt.confidence == .high)
    }

    @Test func aThreadOfMessagesIsSplitIntoPayments() throws {
        let thread = """
        01:54  48
        You paid P  0 at
        SHELL  INDER:
        Never open links s Maya )  . Ref.
        No. 1bc2d3456efa. Invoice no.
        100300
        Yesterday 18:24
        Success! You paid PHP158.00 at
        ALFAMART-0001-TNA QR.
        REMINDER: Never open links sent
        via text. Ref. No. ab12c3d45ef6.
        Invoice no. 100200
        Friday 21:13
        Number changed to Secondary
        Success! You paid PHP 49.96 to
        BEEPTM with Ref. No.
        261227ABcd22F7 using Maya
        Wallet.
        Success! You paid PHP337.00 at
        JOLLIBEE JB0001. Maya account:
        400000******0001. Ref. No.
        636100001111
        Text Message • SMS
        """
        let receipt = parse(thread)
        #expect(receipt.messages.count == 4)
        let context = BrainDumpContext(places: [.init(name: "Maya Wallet", aliases: ["Maya"])], currencyCode: "PHP", calendar: manila, now: moment("2026-12-27T23:59"))
        let result = RuleExpenseParser().read(receipt.messages.joined(separator: "\n\n"), in: context)
        #expect(result.drafts.map(\.amount) == [158, d("49.96"), 337] && result.drafts.allSatisfy { $0.suggestedAccountName == "Maya Wallet" && !$0.needsAttention })
        #expect(result.drafts.map(\.title) == ["ALFAMART-0001-TNA QR", "BEEPTM", "JOLLIBEE JB0001"])
        #expect(result.drafts.map(\.referenceNumber) == ["ab12c3d45ef6", "261227ABcd22F7", "636100001111"])
        #expect(result.drafts.map(\.date) == [moment("2026-12-26T18:24"), moment("2026-12-25T21:13"), moment("2026-12-25T21:13")])
        // The one scrolled half away is handed back, not guessed.
        #expect(result.unparsedSegments.count == 1 && result.unparsedSegments[0].contains("SHELL"))
        #expect(parse(Sample.cashInText).messages.isEmpty && parse(Sample.landbank).messages.isEmpty && parse(Sample.kiosk).messages.isEmpty)
    }

    @Test func aFigureCutInTwoIsNotRead() { #expect(parse("You paid PHP5 00 at SHELL. Ref. No. 1bc2d3456efa").amount == nil) }

    @Test func readsAKioskSlip() {
        let receipt = parse(Sample.kiosk)
        #expect(receipt.suggestedType == "transfer" && receipt.cashIn == .overTheCounter && receipt.destination == .gcash)
        #expect(receipt.amount == 4000 && receipt.fee == 0 && receipt.confidence == .high)
        #expect(receipt.referenceNumber == "123456-0000001234" && receipt.recipientOrMerchant == nil)
        // A fee taken out of what was inserted.
        let less = parse(Sample.kiosk.replacingOccurrences(of: "Fee:  0.00", with: "Fee:  80.00").replacingOccurrences(of: "Net Amount:  4,000.00", with: "Net Amount:  3,920.00"))
        #expect(less.amount == 3920 && less.fee == 80 && less.confidence == .high)
    }

    @Test func readsAnExpressSend() {
        let receipt = parse(Sample.expressSend)
        #expect(receipt.provider == .gcash && receipt.confidence == .high)
        #expect(receipt.amount == 500 && receipt.fee == nil)
        #expect(receipt.referenceNumber == "5012345678901")
        #expect(receipt.recipientOrMerchant == "JU•N D.")
        #expect(receipt.transactionDate == moment("2026-12-05T15:45"))
        #expect(receipt.suggestedType == "transfer" && receipt.destination == nil)
    }

    @Test func splitsTheFeeFromATransferBetweenWallets() {
        let receipt = parse(Sample.gcashToMaya)
        #expect(receipt.provider == .gcash && receipt.destination == .maya && receipt.suggestedType == "transfer")
        #expect(receipt.amount == 1500 && receipt.fee == 15 && receipt.confidence == .high)
        #expect(receipt.recipientOrMerchant == "MARIA SANTOS" && receipt.referenceNumber == "1029384756012")
        #expect(receipt.transactionDate == moment("2026-12-05T09:07"))
    }

    @Test func readsAMerchantPayment() {
        let receipt = parse(Sample.mayaMerchant)
        #expect(receipt.provider == .maya && receipt.suggestedType == "expense" && receipt.confidence == .high)
        #expect(receipt.amount == d("245.50") && receipt.fee == 0)
        #expect(receipt.recipientOrMerchant == "JOLLIBEE AYALA" && receipt.referenceNumber == "A1B2C3D4E5F6")
    }

    @Test func readsLandbankAndIgnoresTheBalanceAndYourOwnName() {
        let receipt = parse(Sample.landbank)
        #expect(receipt.provider == .landbank && receipt.destination == .gcash && receipt.confidence == .high)
        #expect(receipt.amount == 2000 && receipt.fee == 25)
        #expect(receipt.recipientOrMerchant == "ANA CRUZ" && receipt.referenceNumber == "LB20261214000987")
        #expect(receipt.transactionDate == moment("2026-12-14T20:05"))
    }

    @Test(arguments: [("Amount  ₱1,500.00", "1500"), ("Amount  P1,500.00", "1500"), ("Amount PHP 1500.00", "1500"), ("Amount  1.500.00", "1500"),
                      ("Amount  ₱1,234,567.89", "1234567.89"), ("Amount\n₱ 99.05", "99.05"), ("Amount  ₱500", "500"), ("Amount  -₱0.50", "0.5"),
                      ("₱750.00", "750"), ("Total  ₱80.10", "80.1")])
    func readsEveryWayAnAmountIsPrinted(text: String, amount: String) { #expect(parse(text).amount == d(amount)) }

    @Test func leavesOutWhatItCannotBeSureOf() {
        // Two amounts and nothing to choose between them.
        #expect(parse("Amount  ₱100.00\nAmount  ₱900.00").amount == nil)
        #expect(parse("₱100.00\n₱900.00").confidence == .low)
        // The total settles it.
        #expect(parse("Amount  ₱100.00\nAmount  ₱900.00\nFee  ₱10.00\nTotal  ₱910.00").amount == 900)
        // Sums that disagree are never called certain.
        let wrong = parse(Sample.gcashToMaya.replacingOccurrences(of: "₱1,515.00", with: "₱1,815.00"))
        #expect(wrong.amount == 1500 && wrong.confidence == .partial)
        for text in ["Available Balance  ₱9,000.00", "9:41\nHello there\n3.45 PM", "Mobile  09170001234", ""] {
            let receipt = parse(text)
            #expect(receipt.amount == nil && receipt.confidence == .low && receipt.referenceNumber == nil, "\(text)")
        }
    }

    @Test func onlyATotalStillGivesTheAmountWithoutTheFee() {
        let receipt = parse("Paid to MERALCO\nConvenience Fee  ₱7.00\nTotal  ₱1,007.00")
        #expect(receipt.amount == 1000 && receipt.fee == 7 && receipt.recipientOrMerchant == "MERALCO")
    }

    @Test func tellsMoneyInFromMoneyOut() {
        let received = parse("GCash\nYou have received\n₱300.00\nFrom  LIZA M.\nRef No. 9001234567890")
        #expect(received.suggestedType == "income" && received.recipientOrMerchant == "LIZA M." && received.amount == 300)
        let cashIn = parse("GCash\nCash In\nAmount  ₱1,000.00\nRef No. 9001234567891")
        #expect(cashIn.suggestedType == "transfer" && cashIn.provider == .gcash && cashIn.destination == .gcash)
    }

    @Test func aNameIsNotMistakenForAWallet() {
        let receipt = parse("Sent via GCash\nTo  MAYA SANTOS\nAmount  ₱50.00")
        #expect(receipt.provider == .gcash && receipt.recipientOrMerchant == "MAYA SANTOS")
    }

    @Test(arguments: [("Dec 5, 2026 3:45 PM", "2026-12-05T15:45"), ("December 05,2026 12:05 AM", "2026-12-05T00:05"), ("2026-12-05 15:45", "2026-12-05T15:45"),
                      ("12/05/2026 03:45 PM", "2026-12-05T15:45"), ("25/12/2026 8:00 AM", "2026-12-25T08:00"), ("Dec 5, 2026\n3:45 PM", "2026-12-05T15:45"),
                      ("Dec 5, 2026", "2026-12-05T12:00")])
    func readsDates(text: String, expected: String) { #expect(parse(text).transactionDate == moment(expected)) }

    @Test func aDateIsNeverAReferenceNumber() {
        #expect(parse("Ref No.  2026-12-27 10:15:20").referenceNumber == nil)
        #expect(parse("Ref No.  12/27/2026 10:15").referenceNumber == nil)
    }

    @Test func refusesImpossibleAndFutureDates() {
        #expect(parse("Feb 30, 2026 1:00 PM").transactionDate == nil)
        #expect(parse("Dec 30, 2026 1:00 PM").transactionDate == nil)
        // Only day first is in the past.
        #expect(parse("12/11/2026 1:00 PM").transactionDate == moment("2026-12-11T13:00"))
        #expect(parse("07/12/2027").transactionDate == nil)
    }

    @Test func rowsAreRebuiltFromScatteredPieces() {
        func piece(_ text: String, _ x: CGFloat, _ y: CGFloat) -> ReceiptLayout.Fragment { .init(text: text, box: CGRect(x: x, y: y, width: 0.2, height: 0.02)) }
        let lines = ReceiptLayout.lines(from: [piece("₱1,500.00", 0.7, 0.602), piece("Fee", 0.1, 0.55), piece("Amount", 0.1, 0.6), piece("₱15.00", 0.7, 0.546), piece("Receipt", 0.4, 0.9)])
        #expect(lines == ["Receipt", "Amount  ₱1,500.00", "Fee  ₱15.00"])
        #expect(ReceiptLayout.lines(from: []).isEmpty)
    }
}

/// Draws a sample as a two-column screenshot and reads it back with Vision.
@MainActor
@Suite struct ReceiptOCRTests {
    /// A screenshot as a photo of paper: turned, and seen from one side.
    static func photo(_ text: String, degrees: CGFloat, lean: CGFloat = 0) throws -> Data {
        let page = try #require(CIImage(data: screenshot(text)))
        let w = page.extent.width, h = page.extent.height
        let seen = page.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: w * lean, y: h * (1 - lean)), "inputTopRight": CIVector(x: w * (1 - lean), y: h),
            "inputBottomLeft": CIVector(x: 0, y: h * lean), "inputBottomRight": CIVector(x: w, y: 0)])
            .transformed(by: CGAffineTransform(rotationAngle: degrees * .pi / 180))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CIContext().jpegRepresentation(of: seen.composited(over: CIImage(color: .gray).cropped(to: seen.extent)), colorSpace: space))
    }

    static func screenshot(_ text: String, dark: Bool = false) -> Data {
        let size = CGSize(width: 393, height: 852)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            (dark ? UIColor(white: 0.08, alpha: 1) : .white).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: dark ? UIColor.white : UIColor.black]
            for (row, line) in text.components(separatedBy: "\n").enumerated() {
                let columns = line.components(separatedBy: "  "), y = 70 + CGFloat(row) * 44
                columns[0].draw(at: CGPoint(x: 24, y: y), withAttributes: style)
                if columns.count > 1 {
                    let width = (columns[1] as NSString).size(withAttributes: style).width
                    columns[1].draw(at: CGPoint(x: size.width - 24 - width, y: y), withAttributes: style)
                }
            }
        }
    }

    @Test(arguments: [(Sample.expressSend, false), (Sample.gcashToMaya, false), (Sample.gcashToMaya, true), (Sample.mayaMerchant, true), (Sample.landbank, false)])
    func readsADrawnReceipt(text: String, dark: Bool) async throws {
        let expected = parse(text)
        let receipt = try await ReceiptOCRService().receipt(from: Self.screenshot(text, dark: dark), now: moment("2026-12-27T16:00"))
        #expect(receipt.amount == expected.amount && receipt.fee == expected.fee, "\(receipt.rawLines)")
        #expect(receipt.referenceNumber == expected.referenceNumber && receipt.provider == expected.provider, "\(receipt.rawLines)")
        #expect(receipt.suggestedType == expected.suggestedType && receipt.destination == expected.destination, "\(receipt.rawLines)")
        #expect(receipt.confidence == expected.confidence, "\(receipt.rawLines)")
    }

    @Test(arguments: [(2, 0), (-4, 0), (8, 0), (-15, 0), (90, 0), (0, 0.06), (3, 0.06)] as [(CGFloat, CGFloat)])
    func readsAPhotoThatIsNotStraight(degrees: CGFloat, lean: CGFloat) async throws {
        let expected = parse(Sample.landbank)
        let receipt = try await ReceiptOCRService().receipt(from: Self.photo(Sample.landbank, degrees: degrees, lean: lean), now: moment("2026-12-27T16:00"))
        #expect(receipt.amount == expected.amount && receipt.fee == expected.fee && receipt.confidence == .high, "\(receipt.rawLines)")
        #expect(receipt.referenceNumber == expected.referenceNumber && receipt.recipientOrMerchant == expected.recipientOrMerchant, "\(receipt.rawLines)")
    }

    @Test func aHugePhotoIsShrunkAndALongScreenshotStillReads() async throws {
        let expected = parse(Sample.landbank), page = try #require(UIImage(data: Self.screenshot(Sample.landbank)))
        for size in [CGSize(width: 4000, height: 8660), CGSize(width: 1179, height: 9000)] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                page.draw(in: CGRect(x: 0, y: 0, width: size.width, height: size.width * page.size.height / page.size.width))
            }
            let receipt = try await ReceiptOCRService().receipt(from: image, now: moment("2026-12-27T16:00"))
            #expect(receipt.amount == expected.amount && receipt.referenceNumber == expected.referenceNumber, "\(receipt.rawLines)")
        }
    }

    @Test func refusesWhatIsNotAReceipt() async {
        await #expect(throws: ReceiptError.unreadableImage) { _ = try await ReceiptOCRService().receipt(from: Data([1, 2, 3])) }
        await #expect(throws: ReceiptError.noText) { _ = try await ReceiptOCRService().receipt(from: Self.screenshot("")) }
    }
}

@MainActor
@Suite struct ReceiptImportTests {
    private func model(_ f: Fixture, mode: QuickLogModel.Mode = .expense) throws -> QuickLogModel {
        let model = QuickLogModel(mode: mode, locale: Locale(identifier: "en_PH"))
        model.prepare(accounts: try f.context.fetch(.init()), history: try f.rows(), assets: [], fx: nil)
        return model
    }

    @Test func aTransferBetweenYourWalletsFillsBothSides() throws {
        let f = try Fixture()
        let model = try model(f)
        model.apply(parse(Sample.gcashToMaya))
        #expect(model.mode == .transfer && model.account?.name == "GCash" && model.destination?.name == "Maya")
        #expect(model.amount == 1500 && model.feeAmount == 15 && model.missing == nil)
        #expect(model.save(with: f.ledger))
        #expect(try f.account("GCash").balance == -1515 && f.account("Maya").balance == 1500)
        let row = try #require(try f.rows().first)
        #expect(row.referenceNumber == "1029384756012" && row.note == "MARIA SANTOS" && row.date == moment("2026-12-05T09:07"))
    }

    @Test func moneySentToSomeoneElseIsAnExpenseAndKeepsItsFee() throws {
        let f = try Fixture()
        let model = try model(f)
        model.apply(parse(Sample.expressSend))
        #expect(model.mode == .expense && model.account?.name == "GCash" && model.amount == 500 && model.missing == "Choose a category")

        // The other account belongs to a friend after all.
        model.apply(parse(Sample.gcashToMaya))
        model.select(.expense)
        let food = try #require(model.categories.first)
        model.select(categoryID: food.id)
        #expect(model.feeAmount == 15 && model.account?.name == "GCash" && model.save(with: f.ledger))
        #expect(try f.account("GCash").balance == -1515 && f.account("Maya").balance == 0)

        // Next time the same name brings its category, and the same reference is noticed.
        let next = try self.model(f)
        #expect(next.loggedBefore == nil)
        next.apply(parse(Sample.gcashToMaya))
        #expect(next.loggedBefore != nil)
    }

    @Test func remembersTheCategoryForAMerchantAndNoticesARepeat() throws {
        let f = try Fixture()
        let first = try model(f)
        first.apply(parse(Sample.mayaMerchant))
        let id = try #require(first.categories.last?.id)
        first.select(categoryID: id)
        #expect(first.display(.amount) == "245.50")
        #expect(first.loggedBefore == nil && first.account?.name == "Maya" && first.save(with: f.ledger))
        let second = try model(f)
        second.apply(parse(Sample.mayaMerchant))
        #expect(second.categoryID == id && second.loggedBefore != nil)
    }

    @Test func removingAReceiptTakesBackWhatItFilled() throws {
        let f = try Fixture()
        let model = try model(f)
        model.note = "Mine"
        model.apply(parse(Sample.landbank))
        #expect(model.note == "Mine" && model.feeAmount == 25)
        model.press(.digit(7))
        #expect(model.amount == 7)
        model.removeReceipt()
        #expect(model.amount == 0 && model.feeAmount == 0 && model.referenceNumber.isEmpty && model.note == "Mine" && model.receipt == nil)
        #expect(abs(model.date.timeIntervalSinceNow) < 60)
    }

    @Test func aCashInAsksWhereTheMoneyCameFromAndAnUnknownWalletIsNotSwapped() throws {
        let f = try Fixture()
        let model = try model(f)
        model.apply(parse("GCash\nCash In\nAmount  ₱1,000.00\nRef No. 9001234567891"))
        #expect(model.mode == .transfer && model.destination?.name == "GCash" && model.account == nil && model.missing == "Choose both accounts")

        let landbank = try f.account("Landbank")
        try AccountLifecycleService(context: f.context).delete(landbank)
        let without = try self.model(f)
        without.apply(parse("LANDBANK\nBills Payment\nBiller  MERALCO\nAmount  PHP 900.00"))
        #expect(without.account == nil && without.receiptAccountIsMissing && without.missing != nil)
    }

    @Test func aCashInTextMovesCashAndLearnsTheWallet() throws {
        let f = try Fixture()
        let first = try model(f)
        first.apply(parse(Sample.cashInText))
        #expect(first.mode == .transfer && first.account?.name == "Cash" && first.destination == nil)
        first.destination = try f.account("GCash")
        #expect(first.save(with: f.ledger))
        // Everything handed over leaves cash; only what arrived reaches the wallet.
        #expect(try f.account("Cash").balance == -4000 && f.account("GCash").balance == 3920)
        #expect(MonthSummary(try f.rows()).income == 0)
        let next = try model(f)
        next.apply(parse(Sample.cashInText.replacingOccurrences(of: "7001234567890", with: "7001234567999")))
        #expect(next.destination?.name == "GCash" && next.loggedBefore == nil)
    }

    @Test func severalPaymentsGoToTheBrainDump() async throws {
        let importer = ReceiptImporter { _ in
            parse("Yesterday 18:24\nSuccess! You paid PHP 158.00 at ALFAMART QR. Ref. No. ab12c3d45ef6.\nSuccess! You paid PHP 90.00 at JOLLIBEE. Ref. No. 636100002222")
        }
        let messages = try #require(await importer.run { Data([1]) }).messages
        #expect(messages.count == 2 && importer.state == .idle)
        let f = try Fixture(), dump = BrainDumpModel(model: nil)
        dump.prepare(accounts: try f.context.fetch(.init()), history: [])
        dump.text = "300 grab"
        dump.open(messages)
        await dump.readIfWaiting()
        #expect(dump.text.hasPrefix("300 grab") && dump.stage == (AppDefaults.baseCurrencyCode == "PHP" ? .review : dump.stage))
        if AppDefaults.baseCurrencyCode == "PHP" { #expect(dump.drafts.map(\.amount) == [300, 158, 90] && dump.unparsed.isEmpty) }
    }

    @Test func importerReportsFailureAndIgnoresAnswersThatComeLate() async {
        let importer = ReceiptImporter { data in
            if data.isEmpty { throw ReceiptError.noText }
            return parse(data == Data([1]) ? "Hello" : Sample.expressSend)
        }
        #expect(await importer.run { Data() } == nil && importer.state == .failed(ReceiptError.noText.localizedDescription))
        #expect(await importer.run { nil } == nil && importer.state == .failed(ReceiptError.unreadableImage.localizedDescription))
        // No amount.
        #expect(await importer.run { Data([1]) } == nil)
        if case .failed = importer.state {} else { Issue.record("Expected a message") }
        #expect(await importer.run { Data([2]) }?.amount == 500)
        // The real reader. It asserts that it is off the main thread.
        #expect(await ReceiptImporter().run { ReceiptOCRTests.screenshot(Sample.gcashToMaya) }?.amount == 1500)
        // Removed while still reading.
        #expect(await importer.run { importer.clear(); return Data([2]) } == nil && importer.state == .idle)
    }
}
