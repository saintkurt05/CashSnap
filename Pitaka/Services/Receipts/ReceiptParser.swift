import Foundation

/// Reads GCash, Maya and Landbank receipts from lines of text, one per row on screen, top to bottom.
/// Two spaces or more separate the columns of a row. Depends on Foundation only, so an extension can use it.
struct ReceiptParser: Sendable {
    var calendar = Calendar.current
    var now = Date.now

    func parse(_ rawLines: [String]) -> ParsedReceipt {
        let lines = rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let landbank = LandbankMessageParser(calendar: calendar, now: now).parse(lines) { return landbank }
        let provider = provider(in: lines)
        let money = money(in: lines)
        let reference = reference(in: lines)
        let date = date(in: lines)
        // Never income: the money was already yours.
        let cashIn = cashIn(in: lines)
        let type = cashIn == nil ? type(of: lines) : "transfer"
        var destination = cashIn != nil ? provider : self.destination(in: lines)
        // From one GCash account to another: someone else's, so not an account of ours.
        if destination == .unknown || (destination == provider && cashIn == nil) { destination = nil }

        let isComplete = provider != .unknown && reference != nil && date != nil && money.isConsistent
        return ParsedReceipt(
            provider: provider, amount: money.amount, fee: money.fee, referenceNumber: reference,
            recipientOrMerchant: cashIn == nil ? recipient(in: lines, received: type == "income") : sender(in: lines), transactionDate: date, suggestedType: type,
            destination: destination, cashIn: cashIn, confidence: money.amount == nil ? .low : isComplete ? .high : .partial, rawLines: rawLines,
            messages: messages(in: lines),
            destinationAccount: type == "transfer" ? lines.lazy.compactMap { $0.firstMatch(of: /^(account|mobile)\s+(number|no)\b[.:\s]*(?<number>[\dXx*•][\dXx*•\s\-]{6,})/.ignoresCase()).map { $0.number.filter { !$0.isWhitespace && $0 != "-" } } }.first : nil,
            sumsAgree: money.isConsistent)
    }

    // MARK: Text threads

    /// Splits a screenshot of Messages into its payments, so one message's amount never meets another's reference.
    /// Each block is the sender, the time above it and the message on one line. Empty when there are fewer than two.
    private func messages(in lines: [String]) -> [String] {
        let start = /\byou(\s+have|.ve)?\s+(successfully\s+)?(paid|sent|received|transferred|withdrawn|withdrew)\b|\b(payment|purchase|transfer|withdrawal)\s+of\s+(₱|php)/.ignoresCase()
        var found: [(day: String?, text: String)] = [], day: String?, isOpen = false, payments = 0
        for (index, line) in lines.enumerated() {
            if line.count < 32, line.contains(/\d{1,2}:\d{2}(\s*[ap]\.?m\.?)?$/.ignoresCase()), messageDate(line) != nil {
                (day, isOpen) = (line, false)
                continue
            }
            if line.contains(/^(text message|imessage)\b/.ignoresCase()) { continue }
            let words = line.replacing(/\s+/, with: " ")
            // "You" may end one row and "paid" begin the next.
            let begins = (words + " " + (lines.dropFirst(index + 1).first ?? "")).firstRange(of: start).map { words.count > (words + " ").distance(from: words.startIndex, to: min($0.lowerBound, words.endIndex)) } ?? false
            if begins, !isOpen || found.last.map({ reference(in: [$0.text]) != nil }) == true {
                found.append((day, words))
                (isOpen, payments) = (true, payments + 1)
            } else if isOpen {
                found[found.count - 1].text += " " + words
            } else if line.contains(/(₱|\bphp)\s?\d/.ignoresCase()) {
                found.append((day, words))
                isOpen = true
            }
        }
        guard payments > 1 else { return [] }
        let sender = provider(in: lines)
        return found.map { message in
            let name = sender != .unknown && provider(in: [message.text]) == .unknown ? sender.name : nil
            // Nothing says when the top one came, and part of it may be scrolled away.
            return [name, message.day, message.day == nil ? "… " + message.text : message.text].compactMap { $0 }.joined(separator: "\n")
        }
    }

    // MARK: Who and what kind

    private static func isAboutDestination(_ line: String) -> Bool {
        line.contains(/\b(to|bank name|receiving|recipient|destination|beneficiary)\b/.ignoresCase())
    }

    /// The app that made the receipt. A GCash receipt for money sent to Maya names both.
    private func provider(in lines: [String]) -> ParsedReceipt.Provider {
        for line in lines {
            // A message signed "Maya: …"
            if let colon = line.firstIndex(of: ":"), case let start = String(line[..<colon]), start.count < 30, !Self.isAboutDestination(start),
               let provider = ParsedReceipt.Provider.named(in: start) { return provider }
            // "using your Maya Wallet", "PHP 500.00 of GCash". Stops at the next "to", which starts the other side.
            for match in line.matches(of: /\b(via|using|from|with|by|of|your)\s+(?<name>([^\s.,]+\s*){1,3})/.ignoresCase()) {
                let name = String(match.name)
                let own = name.firstRange(of: /\bto\b/.ignoresCase()).map { String(name[..<$0.lowerBound]) } ?? name
                if let provider = ParsedReceipt.Provider.named(in: own) { return provider }
            }
        }
        var previous = ""
        for line in lines {
            defer { previous = line }
            // A label alone on its row puts its value on the next one.
            let isValue = Self.isAboutDestination(previous) && !previous.contains(/\d/) && previous.count < 24
            if !Self.isAboutDestination(line), !isValue, let provider = ParsedReceipt.Provider.named(in: line) { return provider }
        }
        if lines.contains(where: { $0.contains(/\bexpress send\b/.ignoresCase()) }) { return .gcash }
        // Maya's payment texts start this way and don't always name it.
        if lines.contains(where: { $0.contains(/\bsuccess!\s+you\s+paid\s+php/.ignoresCase()) }) { return .maya }
        return .unknown
    }

    private func destination(in lines: [String]) -> ParsedReceipt.Provider? {
        for (index, line) in lines.enumerated() where Self.isAboutDestination(line) {
            let start = line.firstRange(of: /\b(to|bank name|receiving|recipient|destination|beneficiary)\b/.ignoresCase())?.upperBound ?? line.startIndex
            if let provider = ParsedReceipt.Provider.named(in: String(line[start...])) { return provider }
            let next = lines.dropFirst(index + 1).first ?? ""
            if line[start...].filter(\.isLetter).count < 12, !next.contains(/\b(via|from|using)\b/.ignoresCase()),
               let provider = ParsedReceipt.Provider.named(in: next) { return provider }
        }
        return nil
    }

    private func cashIn(in lines: [String]) -> ParsedReceipt.CashIn? {
        // Joined, because a text message wraps anywhere.
        let text = lines.joined(separator: " ")
        guard text.contains(/\bcash[\s-]?in\b|\btop[\s-]?up wallet\b|\bwallet top[\s-]?up\b/.ignoresCase()) else { return nil }
        if text.contains(/\botc\b|\bover[\s-]the[\s-]counter\b|\bamount inserted\b/.ignoresCase()) { return .overTheCounter }
        return type(of: lines) == "transfer" ? .linked : nil
    }

    private func type(of lines: [String]) -> String {
        let text = lines.joined(separator: "\n")
        if text.contains(/\b(money received|(you|you.ve|you have) received|received (money )?from|(been|was|is) credited|credited (to|with))\b/.ignoresCase()) { return "income" }
        if text.contains(/\b(paid to|pay(ing)? to|you paid|have paid|paid with|bills? payment|pay bills|biller|merchant|qr payment|pay qr|purchase|successfully paid|amount paid|payment of|debited|charged)\b/.ignoresCase()) { return "expense" }
        if text.contains(/\b(express send|send money|sent|transfer(red)?|instapay|pesonet|cash[\s-]?in)\b/.ignoresCase()) { return "transfer" }
        return "expense"
    }

    // MARK: Money

    private struct Money {
        var amount: Decimal?
        var fee: Decimal?
        var isConsistent = true
    }

    /// "You received P500.00 from …" A message states each figure in a sentence, not in columns.
    private func moneyInMessage(_ lines: [String]) -> Money? {
        let text = lines.joined(separator: " ")
        let main = text.firstMatch(of: /\byou(\s+have|.ve)?\s+(successfully\s+)?(received|sent|paid|transferred|withdrawn|withdrew)\s+(a\s+)?([a-z]+\s+of\s+)?(₱|php|p)\s?[\d.,]*\d(?![\d.,]|\s+\d)/.ignoresCase()).map { String($0.0) }
            ?? text.firstMatch(of: /\b(payment|purchase|transfer|withdrawal|cash[\s-]?in)\s+of\s+(₱|php|p)\s?[\d.,]*\d/.ignoresCase()).map { String($0.0) }
            ?? text.firstMatch(of: /\b(debited|credited|charged)\s+(with|by|for|of)?\s*(₱|php|p)\s?[\d.,]*\d/.ignoresCase()).map { String($0.0) }
            ?? text.firstMatch(of: /(?<sum>(₱|php|\bp)\s?[\d.,]*\d)\s+(has been|have been|was|is|were)\s+(successfully\s+)?(debited|credited|charged|sent|transferred|withdrawn|paid)\b/.ignoresCase()).map { String($0.sum) }
        guard let main, let amount = amount(in: main), amount > 0 else { return nil }
        let fee = (text.firstMatch(of: /\bfee:?\s+(of\s+|is\s+)?(₱|php|p)\s?[\d.,]*\d/.ignoresCase()).map { String($0.0) }
            ?? text.firstMatch(of: /(?<sum>(₱|php|\bp)\s?[\d.,]*\d)\s+([a-z]+\s+){0,2}fee\b/.ignoresCase()).map { String($0.sum) }).flatMap { self.amount(in: $0) }
        return Money(amount: amount, fee: fee)
    }

    private func money(in lines: [String]) -> Money {
        if let message = moneyInMessage(lines) { return message }
        // What was left after a fee was taken out of the amount.
        if let net = lines.first(where: { $0.contains(/\bnet amount\b/.ignoresCase()) }).flatMap({ amount(in: $0, isLabelled: true) }), net > 0 {
            let others = money(in: lines.filter { !$0.contains(/\bnet amount\b/.ignoresCase()) })
            let fee = others.fee ?? 0
            return Money(amount: net, fee: others.fee, isConsistent: others.amount == nil || others.amount == net + fee || others.amount == net)
        }
        var amounts: [Decimal] = [], fees: [Decimal] = [], totals: [Decimal] = [], unlabelled: [Decimal] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard !line.contains(/\b(balance|limit|points|cashback|discount|voucher|vat|vatable)\b/.ignoresCase()) else {
                // Its value may be on the next row.
                if amount(in: line) == nil, index < lines.count, Self.isOnlyMoney(lines[index]) { index += 1 }
                continue
            }
            let isTotal = line.contains(/\btotal\b/.ignoresCase())
            let isFee = !isTotal && line.contains(/\b(fees?|service charge|charges?)\b/.ignoresCase())
            let isAmount = !isTotal && !isFee && line.contains(/\bamount\b|\b(sent|paid|received|transferred)\b[^\d]*(₱|php|p\s?\d)/.ignoresCase())
            guard isTotal || isFee || isAmount else {
                if let sum = Self.loneMoney(line), let value = amount(in: sum) { unlabelled.append(value) }
                continue
            }
            var value = amount(in: line, isLabelled: true)
            if value == nil, isFee, line.contains(/\b(free|waived|none)\b/.ignoresCase()) { value = 0 }
            if value == nil, index < lines.count, Self.isOnlyMoney(lines[index]) {
                value = amount(in: lines[index], isLabelled: true)
                index += 1
            }
            guard let value else { continue }
            if isTotal { totals.append(value) } else if isFee { fees.append(value) } else { amounts.append(value) }
        }

        var result = Money()
        // Two different fees, or two different amounts, could be anything. Only one of each is trusted.
        let distinctFees = Set(fees)
        result.fee = distinctFees.count == 1 ? fees.first : nil
        let total = Set(totals).count == 1 ? totals.first : nil
        let fee = result.fee ?? 0
        if distinctFees.count > 1 { result.isConsistent = false }

        if Set(amounts).count == 1 {
            result.amount = amounts.first
        } else if amounts.count > 1 {
            result.amount = total.flatMap { total in amounts.first { $0 + fee == total } }
            result.isConsistent = result.amount != nil
        } else if let total {
            result.amount = total > fee ? total - fee : total
        } else if Set(unlabelled).count == 1 {
            result.amount = unlabelled.first
        }
        if let amount = result.amount, let total, amount + fee != total {
            // Some receipts print the fee inside the amount, or a total before the fee.
            result.isConsistent = false
        }
        if let amount = result.amount, amount <= 0 { result.amount = nil }
        return result
    }

    /// Vision reads the peso sign as ₱, P, F or #, or drops it.
    private static func isOnlyMoney(_ line: String) -> Bool {
        line.wholeMatch(of: /[-+−]?\s*(₱|php|p|f|#)?\s*[-+−]?\s*\d[\d.,\s]*(php)?/.ignoresCase()) != nil && line.contains(/₱|php|[.,]\d{2}$/.ignoresCase())
    }

    /// The amount in a row with nothing else but the odd letter Vision sees in a logo: "-₱90.00  m".
    private static func loneMoney(_ line: String) -> String? {
        let columns = line.split(separator: /\s{2,}/).map(String.init)
        guard columns.filter({ $0.count > 2 }).count == 1, let sum = columns.first(where: { $0.count > 2 }), isOnlyMoney(sum) else { return nil }
        return sum
    }

    /// The last amount in a row, because values sit on the right. Without a label it needs centavos or a peso sign.
    private func amount(in line: String, isLabelled: Bool = false) -> Decimal? {
        let withCents = line.matches(of: /(?:^|[^\d.,\/:])(?<whole>\d{1,3}([.,]\s?\d{3})+|\d+)[.,]\s?(?<cents>\d{2})(?![\d\/:]|[.,]\d|\s*[ap]\.?m\b)/.ignoresCase())
            .map { (String($0.whole), String($0.cents)) }
        if let last = withCents.last { return Self.decimal(last.0, last.1) }
        // "PHP5 00" lost its point or a digit, so it is no amount at all. A day of the month after it is fine.
        let whole = line.matches(of: /(₱|php|\bp)\s?(?<whole>\d{1,3}(,\d{3})+|\d+)(?![\d.,]|\s\d{2}\b(?!\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)|[:\/\-]))/.ignoresCase()).map { String($0.whole) }
        if let last = whole.last { return Self.decimal(last, "00") }
        guard isLabelled, let match = line.firstMatch(of: /(?:^|[:\s])(?<whole>\d{1,3}(,\d{3})+|\d{1,6})$/) else { return nil }
        return Self.decimal(String(match.whole), "00")
    }

    private static func decimal(_ whole: String, _ cents: String) -> Decimal? {
        Decimal(string: whole.filter(\.isNumber) + "." + cents, locale: Locale(identifier: "en_US_POSIX"))
    }

    // MARK: Reference number

    /// Spaces are dropped, so "5012 345 678901" and "5012345678901" are the same payment.
    private func reference(in lines: [String]) -> String? {
        let reference = /\bref(erence)?\b\.?\s*(no|number|num|id|code|#)?\b[.:#\s]*/.ignoresCase()
        let transaction = /\b(transaction|trace|confirmation|invoice)\s*(no|number|id|code|#)\b[.:#\s]*/.ignoresCase()
        // Acknowledgement and official receipts, as printed by payment kiosks.
        let slip = /\b(ar|or|receipt)\s*(no|number|#)[.:#\s]*/.ignoresCase()
        return find(reference, in: lines) ?? find(transaction, in: lines) ?? find(slip, in: lines)
    }

    private func find(_ label: some RegexComponent, in lines: [String]) -> String? {
        for (index, line) in lines.enumerated() {
            guard let range = line.firstRange(of: label) else { continue }
            if let code = Self.code(in: String(line[range.upperBound...])) { return code }
            if line[range.upperBound...].filter({ $0.isLetter || $0.isNumber }).isEmpty, let next = lines.dropFirst(index + 1).first,
               let code = Self.code(in: next) { return code }
        }
        return nil
    }

    /// The first column of `text`, if it looks like a code: six characters or more, at least four of them digits.
    private static func code(in text: String) -> String? {
        let column = text.trimmingCharacters(in: .whitespaces).split(separator: /\s{2,}/).first.map(String.init) ?? ""
        // The date often shares the row.
        let end = column.firstRange(of: /\s*\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s*\d{1,2}\b|(^|\s)\d{1,2}\/\d{1,2}\/\d{2,4}|(^|\s)\d{4}-\d{2}-\d{2}/.ignoresCase())?.lowerBound ?? column.endIndex
        // Later groups need a digit or capitals, so "261227ABcd22F7 using Maya" stops at the code.
        guard let match = String(column[..<end]).prefixMatch(of: /[A-Za-z0-9]+([ \-]([A-Z0-9]+|[A-Za-z]*\d[A-Za-z0-9]*)\b)*/) else { return nil }
        let code = String(match.0).replacingOccurrences(of: " ", with: "")
        return code.count >= 6 && code.count <= 40 && code.filter(\.isNumber).count >= 4 ? code : nil
    }

    // MARK: Date

    /// Never in the future. The clock in the status bar is ignored, since a time counts only beside or below the date.
    func date(in lines: [String]) -> Date? {
        for (index, line) in lines.enumerated() {
            guard let (days, rest) = day(in: line) else { continue }
            let clock = time(in: rest, needsMeridiem: false)
                ?? lines.dropFirst(index + 1).first.flatMap { $0.count < 24 ? time(in: $0, needsMeridiem: true) : nil }
            for day in days {
                var parts = day
                parts.hour = clock?.hour ?? 12
                parts.minute = clock?.minute ?? 0
                guard let date = calendar.date(from: parts), calendar.dateComponents([.year, .month, .day], from: date) == day else { continue }
                if date <= now { return date }
                // Without a time it stands at noon, which may still be ahead of us today.
                if calendar.isDate(date, inSameDayAs: now) { return now }
            }
        }
        return lines.lazy.compactMap(messageDate).first
    }

    /// The time Messages puts above a text: "Today 10:15", "Thursday 22:19", "Thu, Dec 24 at 10:19 PM".
    private func messageDate(_ line: String) -> Date? {
        let head = /(?<name>today|yesterday|(sun|mon|tue|wed|thu|fri|sat)[a-z]*)?\b,?\s*((?<month>(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)\s+(?<day>\d{1,2})|(?<day2>\d{1,2})\s+(?<month2>(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*))?,?\s*(at\s+)?(?=\d{1,2}[:.]\d{2})/.ignoresCase()
        guard let match = line.prefixMatch(of: head), let clock = time(in: String(line[match.range.upperBound...]), needsMeridiem: false) else { return nil }
        var parts = DateComponents(hour: clock.hour, minute: clock.minute)
        if let month = match.month ?? match.month2, let day = match.day ?? match.day2 {
            (parts.month, parts.day) = (Self.month(month), Int(day))
        } else if let name = match.name?.lowercased() {
            if name == "today" || name == "yesterday" {
                guard let day = calendar.date(byAdding: .day, value: name == "today" ? 0 : -1, to: now),
                      let date = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: day), date <= now else { return nil }
                return date
            }
            parts.weekday = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: String(name.prefix(3))).map { $0 + 1 }
        } else { return nil }
        // The latest one that has already happened.
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .strict, direction: .backward)
    }

    /// Possible days, likeliest first, and the text after them.
    private func day(in line: String) -> ([DateComponents], String)? {
        func parts(_ year: Substring, _ month: Int?, _ day: Substring) -> DateComponents {
            DateComponents(year: Int(year), month: month, day: Int(day))
        }
        if let m = line.firstMatch(of: /\b(?<month>(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)\.?\s*(?<day>\d{1,2})\s*[,.]?\s*(?<year>20\d{2})/.ignoresCase()) {
            return ([parts(m.year, Self.month(m.month), m.day)], String(line[m.range.upperBound...]))
        }
        if let m = line.firstMatch(of: /\b(?<day>\d{1,2})[\s\-]*(?<month>(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)\.?[\s,\-]*(?<year>20\d{2})/.ignoresCase()) {
            return ([parts(m.year, Self.month(m.month), m.day)], String(line[m.range.upperBound...]))
        }
        if let m = line.firstMatch(of: /\b(?<year>20\d{2})[\-\/](?<month>\d{1,2})[\-\/](?<day>\d{1,2})/) {
            return ([parts(m.year, Int(m.month), m.day)], String(line[m.range.upperBound...]))
        }
        if let m = line.firstMatch(of: /\b(?<a>\d{1,2})[\-\/](?<b>\d{1,2})[\-\/](?<year>20\d{2})/) {
            // Month first is usual here. Day first is tried when that isn't a real date, or hasn't happened yet.
            return ([parts(m.year, Int(m.a), m.b), parts(m.year, Int(m.b), m.a)], String(line[m.range.upperBound...]))
        }
        return nil
    }

    private static func month(_ name: Substring) -> Int? {
        ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].firstIndex(of: name.prefix(3).lowercased()).map { $0 + 1 }
    }

    private func time(in text: String, needsMeridiem: Bool) -> (hour: Int, minute: Int)? {
        guard let m = text.firstMatch(of: /\b(?<hour>\d{1,2})[:.](?<minute>\d{2})([:.]\d{2})?\s*(?<half>[ap])?(\.?\s?m\b)?/.ignoresCase()),
              var hour = Int(m.hour), let minute = Int(m.minute), minute < 60 else { return nil }
        if let half = m.half {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half.lowercased() == "p" ? 12 : 0)
        } else if needsMeridiem { return nil }
        return hour < 24 ? (hour, minute) : nil
    }

    // MARK: Recipient

    /// "You received P500.00 from ECPay."
    private func sender(in lines: [String]) -> String? {
        lines.joined(separator: " ").firstMatch(of: /\b(received|credited)\b.*?(₱|php|\bp)\s?[\d.,]*\d(\s+of\s+\w+)?.*?\s+from\s+(?<name>.+?)(\.\s|\.$|\s+(on|with|via|(in|into|to)\s+your)\b|$)/.ignoresCase())
            .flatMap { Self.name(String($0.name)) }
    }

    private func recipient(in lines: [String], received: Bool) -> String? {
        // The most specific label wins: "Account name" says who, "Transfer to" may only say which bank.
        let labels = received ? [/^(received from|sender name|sender|from)\b[:\s]*/.ignoresCase()] : [
            /^(recipient name|account name|receiver name|beneficiary name|biller name|merchant name)\b[:\s]*/.ignoresCase(),
            /^(successfully paid to|paid to|payment to|biller|merchant|recipient|receiver|beneficiary|sent money to|sent to|send to)\b[:\s]*/.ignoresCase(),
            /^(transfer to|transferred to|to)\b[:\s]*/.ignoresCase(),
        ]
        for label in labels {
            var isSource = false
            for (index, line) in lines.enumerated() {
                if !received {
                    if line.contains(/^(from|source|sender)\b/.ignoresCase()) { isSource = true }
                    if line.contains(/^(to|destination|recipient|receiver|beneficiary|transfer to|sent to)\b/.ignoresCase()) { isSource = false }
                }
                guard !isSource, let match = line.prefixMatch(of: label) else { continue }
                let value = String(line[match.range.upperBound...])
                if let name = Self.name(value) { return name }
                if value.isEmpty, let next = lines.dropFirst(index + 1).first, let name = Self.name(next) { return name }
            }
        }
        if received, let name = sender(in: lines) { return name }
        // "You have sent ₱500.00 to JUAN D."
        for line in lines {
            if let m = line.firstMatch(of: /\b(sent|paid|transferred)\b.*?\d.*?\b(to|at)\s+(?<name>.+?)(\s+(on|with|using|via|from|through|thru|ref)\b.*|\.(\s.*)?)?$/.ignoresCase()),
               let name = Self.name(String(m.name)) { return name }
        }
        // "A purchase of PHP 300.00 at MERCURY DRUG was charged to …"
        for line in lines {
            if let m = line.firstMatch(of: /\b(payment|purchase|debited|charged)\b.*\d.*?\b(at|for|to)\s+(?<name>[^\d.,]+?)(\s+(on|with|using|via|from|through|thru|was|has|ref)\b.*|[.,].*)?$/.ignoresCase()),
               ParsedReceipt.Provider.named(in: String(m.name)) == nil, let name = Self.name(String(m.name)) { return name }
        }
        // Express Send shows the name alone, right above the mobile number.
        for (line, next) in zip(lines, lines.dropFirst()) where Self.isMobileNumber(next) {
            if let name = Self.name(line) { return name }
        }
        // Maya's purchase screen: "-₱90.00", then the shop.
        for (line, next) in zip(lines, lines.dropFirst()) where Self.loneMoney(line)?.contains(/^\s*[-−–]/) == true {
            if let name = Self.name(next) { return name }
        }
        return nil
    }

    private static func isMobileNumber(_ text: String) -> Bool { text.contains(/^\(?(\+?63|0)\)?[\s\-]?9[\d\s\-•*xX]{7,}$/) }

    /// A usable name, or nil for an amount, a number or one of the receipt's own phrases.
    private static func name(_ text: String) -> String? {
        let column = text.split(separator: /\s{2,}/).first.map(String.init) ?? ""
        let name = column.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–")))
        guard name.filter(\.isLetter).count >= 2, name.count <= 60, !isMobileNumber(name), !isOnlyMoney(name),
              !name.contains(/^(amount|total|fee|ref|reference|date|account|express send|sent|successful|success|completed|processing|pending|bank|name|number|via|details|mobile)\b/.ignoresCase())
        else { return nil }
        return name
    }
}
