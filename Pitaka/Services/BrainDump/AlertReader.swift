import Foundation

/// Reads a bank or wallet message pasted among the notes. Uses the receipt rules, so a message and its screenshot agree.
struct AlertReader {
    let context: BrainDumpContext
    private let scanner: MoneyScanner

    init(context: BrainDumpContext) {
        self.context = context
        scanner = MoneyScanner(currencyCode: context.currencyCode)
    }

    enum Block: Equatable { case notes(String), alert(String) }

    /// Separates messages from ordinary notes. Every line ends up in one of them.
    func blocks(in text: String) -> [Block] {
        // Two messages run together: "… Ref No. 123. You have paid …"
        var text = text
        text.replace(/(?<end>[.!])\s+(?<start>you(\s+have|.ve)?\s+(successfully\s+)?(paid|sent|received|transferred)\b)/.ignoresCase()) { "\($0.output.end)\n\($0.output.start)" }
        return text.components(separatedBy: "\n").split { $0.trimmed.isEmpty }.flatMap { blocks(ofLines: Array($0)) }
    }

    private func blocks(ofLines lines: [String]) -> [Block] {
        guard lines.contains(where: isAlert) else {
            // An email lays the same facts out as "Amount: PHP 450.00", "Reference No.: 123".
            let whole = lines.joined(separator: "\n")
            let isLabelled = whole.contains(/(^|\n)\s*(total |transaction |transfer )?amount\b/.ignoresCase()) && whole.contains(/\bref(erence)?\b/.ignoresCase())
            return [isLabelled ? .alert(whole) : .notes(whole)]
        }
        var blocks: [Block] = [], header: [String] = []
        for (index, line) in lines.enumerated() {
            if isAlert(line) {
                blocks.append(.alert((header + [line]).joined(separator: "\n")))
                header = []
            } else if case let .alert(open) = blocks.last, header.isEmpty, continuesAlert(line) {
                blocks[blocks.count - 1] = .alert(open + "\n" + line)
            } else if index + 1 < lines.count, isAlert(lines[index + 1]), isHeader(line) {
                header.append(line)
            } else if case let .notes(open) = blocks.last {
                blocks[blocks.count - 1] = .notes(open + "\n" + line)
            } else {
                blocks.append(.notes(line))
            }
        }
        return blocks
    }

    private func isAlert(_ line: String) -> Bool {
        guard line.contains(/(₱|\bphp|\bp)\s?\d/.ignoresCase()) else { return false }
        return line.contains(/\byou(\s+have|.ve)?\s+(successfully\s+)?(paid|sent|received|transferred|withdrawn|withdrew)\b/.ignoresCase())
            || line.contains(/\b(debited|credited|charged)\b/.ignoresCase())
            || line.contains(/\b(payment|purchase|transfer|withdrawal|cash[\s-]?in)\s+of\s+(₱|php|p\s?\d)/.ignoresCase())
            || (line.contains(/\bref(erence)?\.?\s*(no|number|id|#)/.ignoresCase()) && line.count > 30)
    }
    private func continuesAlert(_ line: String) -> Bool {
        line.contains(/^\s*(ref(erence)?|date|time|available|avail|balance|new balance|your (new )?balance|fee|service fee|instapay fee|convenience fee)\b/.ignoresCase())
    }
    private func isHeader(_ line: String) -> Bool {
        line.count < 24 && scanner.amounts(in: line).isEmpty && (ParsedReceipt.Provider.named(in: line) != nil || line.contains(/^\s*(today|yesterday)\b/.ignoresCase()))
    }

    /// Nil when no single amount could be read.
    func draft(from alert: String) -> ExpenseDraft? {
        // Other currencies need a rate the message doesn't always give.
        guard !scanner.amounts(in: alert).contains(where: \.isForeign) else { return nil }
        let receipt = ReceiptParser(calendar: context.calendar, now: context.now).parse(alert.components(separatedBy: "\n"))
        guard let amount = receipt.amount else { return nil }
        let cash = context.places.first(where: \.isCash)
        let own = place(of: receipt.provider, in: alert)
        var type = receipt.suggestedType, source = own, destination: BrainDumpContext.Place?

        if let cashIn = receipt.cashIn {
            source = cashIn == .overTheCounter ? cash : nil
            destination = own
        } else if type != "income", alert.contains(/\bwithdr(awal|ew|awn)\b/.ignoresCase()) {
            type = "transfer"
            destination = cash
        } else if type == "transfer" {
            destination = place(of: receipt.destination, in: alert)
            // Money to anyone else is spending.
            if destination == nil || destination == source { type = "expense"; destination = nil }
        }
        let title = receipt.recipientOrMerchant ?? (type == "transfer" ? "Transfer" : "")
        let isClear = type == "transfer" ? source != nil && destination != nil : source != nil && !title.isEmpty
        return ExpenseDraft(title: title, amount: amount, suggestedAccountName: source?.name, suggestedDestinationName: destination?.name,
                            suggestedCategory: type == "transfer" ? "" : RuleExpenseParser.category(title: title, type: type, context: context).id,
                            type: type, fee: receipt.fee.flatMap { $0 > 0 ? $0 : nil }, referenceNumber: receipt.referenceNumber,
                            date: receipt.transactionDate, needsAttention: !isClear)
    }

    /// A pocket named in full wins, then the one the bank's own name stands for.
    private func place(of provider: ParsedReceipt.Provider?, in alert: String) -> BrainDumpContext.Place? {
        guard let provider, provider != .unknown else { return nil }
        let matches = context.places.filter { place in ([place.name] + place.aliases).contains(where: provider.isNamed) }
        return matches.first { alert.localizedCaseInsensitiveContains($0.name) } ?? matches.first { $0.aliases.contains(where: provider.isNamed) } ?? matches.first
    }
}
