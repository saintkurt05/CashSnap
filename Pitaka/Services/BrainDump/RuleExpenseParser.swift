import Foundation

/// Reads "300 grab, 200 lunch gcash, 60 snack cash" with plain rules. Instant, works on every device, and never guesses an amount.
struct RuleExpenseParser: ExpenseParsing {
    func parse(_ text: String, in context: BrainDumpContext) async -> BrainDumpResult { read(text, in: context) }

    func read(_ text: String, in context: BrainDumpContext) -> BrainDumpResult {
        let alerts = AlertReader(context: context)
        var drafts: [ExpenseDraft] = [], unparsed: [String] = []
        for block in alerts.blocks(in: text) {
            switch block {
            case let .notes(words):
                let notes = readNotes(words, in: context)
                drafts += notes.drafts
                unparsed += notes.unparsed
            case let .alert(message):
                if let draft = alerts.draft(from: message) { drafts.append(draft) } else { unparsed.append(message) }
            }
        }
        return BrainDumpResult(drafts: drafts, unparsedSegments: unparsed, engineUsed: .regexFallback)
    }

    private func readNotes(_ text: String, in context: BrainDumpContext) -> (drafts: [ExpenseDraft], unparsed: [String]) {
        let scanner = MoneyScanner(currencyCode: context.currencyCode)
        let masked = MaskedText(text, places: context.places)
        var drafts: [ExpenseDraft] = [], unparsed: [String] = []
        var dayForRest = 0

        for piece in split(masked.text, scanner) {
            if let entry = Entry(piece, masked: masked, scanner: scanner, context: context) {
                switch entry.outcome {
                case .unreadable: unparsed.append(masked.original(piece))
                case let .fee(fee) where drafts.last?.type == "transfer" && drafts.last?.fee == nil: drafts[drafts.count - 1].fee = fee
                case .fee, .draft:
                    var draft = entry.draft
                    if draft.daysAgo == 0 { draft.daysAgo = dayForRest }
                    drafts.append(draft)
                }
                continue
            }
            // No amount. It may still say something about its neighbors.
            let words = Words(piece)
            if words.isOnly(Words.days) , let day = words.daysAgo {
                if drafts.isEmpty { dayForRest = day } else { for index in drafts.indices { drafts[index].daysAgo = day } }
            } else if let place = masked.places(in: piece).first, words.isOnly(Words.everything.union(Words.connectors)) {
                // "all gcash" fills every gap; a lone "gcash" belongs to the entry before it.
                let everything = words.list.contains { Words.everything.contains($0) }
                let targets = everything ? Array(drafts.indices) : drafts.indices.suffix(1)
                if targets.isEmpty || (!everything && drafts.last?.suggestedAccountName != nil) { unparsed.append(masked.original(piece)); continue }
                for index in targets where drafts[index].suggestedAccountName == nil { drafts[index].suggestedAccountName = place.name }
            } else if !words.list.allSatisfy(Words.connectors.contains) {
                unparsed.append(masked.original(piece))
            }
        }
        return (drafts, unparsed)
    }

    // MARK: Splitting

    private func split(_ text: String, _ scanner: MoneyScanner) -> [String] {
        var segments = [""]
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            let previous = index > 0 ? characters[index - 1] : " ", rest = characters[(index + 1)...]
            let isBreak: Bool = switch character {
            case "\n", ";", "•": true
            // The comma in 1,500 has a digit before it and exactly three after.
            case ",": !(previous.isNumber && rest.prefix(3).count == 3 && rest.prefix(3).allSatisfy(\.isNumber) && !(rest.dropFirst(3).first?.isNumber ?? false))
            // "300 grab / 200 lunch", but not 1/2.
            case "/": previous.isWhitespace && rest.first?.isWhitespace == true
            case ".", ":": rest.first?.isWhitespace ?? true
            default: false
            }
            if isBreak { segments.append("") } else { segments[segments.count - 1].append(character) }
        }
        return segments.flatMap { splitAtJoiningWords($0, scanner) }.flatMap { splitAtAmounts($0, scanner) }
            .map(\.trimmed).filter { !$0.isEmpty }
    }

    /// "300 grab and 200 lunch" is two entries; "mac and cheese 150" is one.
    private func splitAtJoiningWords(_ text: String, _ scanner: MoneyScanner) -> [String] {
        for match in text.matches(of: /\s(and|then|plus|tapos|tsaka|saka|pati)\s|\s?[&+]\s?/.ignoresCase()) {
            let left = String(text[..<match.range.lowerBound]), right = String(text[match.range.upperBound...])
            if !scanner.amounts(in: left).isEmpty, !scanner.amounts(in: right).isEmpty {
                return [left] + splitAtJoiningWords(right, scanner)
            }
        }
        return [text]
    }

    /// Dictation often has no commas: "300 grab 200 lunch gcash 60 snack".
    private func splitAtAmounts(_ text: String, _ scanner: MoneyScanner) -> [String] {
        let all = scanner.amounts(in: text)
        let fee = Entry.fee(in: text, all)
        let candidates = all.filter { $0 != fee }
        let amounts = candidates.contains { !$0.maybeCount } ? candidates.filter { !$0.maybeCount } : candidates
        guard amounts.count > 1 else { return [text] }
        let lead = Words(String(text[..<amounts[0].range.lowerBound])).list.filter { !Words.connectors.contains($0) }
        var cut = amounts[1].range.lowerBound
        if !lead.isEmpty {
            // Name first, as in "grab 300 lunch 200 gcash": an account right after the amount still belongs to it.
            cut = amounts[0].range.upperBound
            if let tail = text[cut...].prefixMatch(of: /(\s*(from|via|using|thru|with|sa|gamit)?\s*[\u{E000}-\u{E0FF}])+/.ignoresCase()) { cut = tail.range.upperBound }
        }
        return [String(text[..<cut])] + splitAtAmounts(String(text[cut...]), scanner)
    }
}

/// Account names swapped for single placeholder characters, so their words can't be mistaken for anything else.
struct MaskedText: Sendable {
    static let cashIn: Character = "\u{F000}", cashOut: Character = "\u{F001}"
    private(set) var text: String
    private var found: [(place: BrainDumpContext.Place?, words: String)] = []

    init(_ source: String, places: [BrainDumpContext.Place]) {
        text = source.replacingOccurrences(of: "→", with: " to ").replacingOccurrences(of: "->", with: " to ")
        let names = places.flatMap { place in ([place.name] + place.aliases).map { ($0, place) } }.sorted { $0.0.count > $1.0.count }
        for (name, place) in names {
            let letters = name.filter { !$0.isWhitespace && $0 != "-" }
            guard letters.count > 1 else { continue }
            // Dictation writes GCash as "G Cash" or "G-Cash".
            let pattern = letters.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[\\s\\-]?")
            // "cash in" and "cash out" are actions, unless no other account is named.
            let ending = place.isCash ? "(?![\\s\\-]?(?:in|out)\\b)" : ""
            guard let regex = try? Regex("\\b\(pattern)\\b\(ending)").ignoresCase() else { continue }
            while found.count < 200, let range = text.firstRange(of: regex), let mark = Unicode.Scalar(0xE000 + UInt32(found.count)) {
                found.append((place, String(text[range])))
                text.replaceSubrange(range, with: String(Character(mark)))
            }
        }
        for match in text.matches(of: /\bcash[\s\-]?in\b/.ignoresCase()).reversed() { text.replaceSubrange(match.range, with: String(Self.cashIn)) }
        for match in text.matches(of: /\bcash[\s\-]?out\b|\bwithdr[ae]w(al|n)?\b/.ignoresCase()).reversed() { text.replaceSubrange(match.range, with: String(Self.cashOut)) }
    }

    func places(in piece: String) -> [BrainDumpContext.Place] { piece.compactMap { place(for: $0) } }

    func place(for character: Character) -> BrainDumpContext.Place? {
        guard let value = character.unicodeScalars.first?.value, value >= 0xE000, Int(value) - 0xE000 < found.count else { return nil }
        return found[Int(value) - 0xE000].place
    }

    /// The words as they were written.
    func original(_ piece: String) -> String {
        piece.map { character in
            if character == Self.cashIn { return "cash in" }
            if character == Self.cashOut { return "withdraw" }
            guard let value = character.unicodeScalars.first?.value, value >= 0xE000, Int(value) - 0xE000 < found.count else { return String(character) }
            return found[Int(value) - 0xE000].words
        }.joined().trimmed
    }
}

/// Lowercased words, without accents or punctuation.
struct Words {
    static let connectors: Set<String> = ["for", "from", "via", "using", "thru", "through", "with", "on", "in", "to", "sa", "ng", "gamit", "the", "a", "paid",
                                          "spent", "bought", "bayad", "i", "my", "also", "and", "then", "tapos", "worth", "of", "at", "is", "was", "um", "uh", "ako", "yung",
                                          "ang", "ko", "po", "lang", "na", "namin", "kami", "galing", "kay"]
    /// Taglish ways to say it was bought. Left out of the name when something else remains.
    static let buying: Set<String> = ["bumili", "binili", "nagbayad", "binayaran", "bayaran", "pambili", "pambayad", "nag", "pang", "para"]
    static let everything: Set<String> = ["all", "everything", "lahat"]
    static let yesterday: Set<String> = ["yesterday", "kahapon", "kagabi"]
    static let days = yesterday.union(["today", "kanina", "ngayon"])
    let list: [String]

    init(_ text: String) {
        list = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") || $0.unicodeScalars.allSatisfy { (0xE000...0xF8FF).contains($0.value) } }.map(String.init)
    }

    var daysAgo: Int? { list.contains(where: Self.yesterday.contains) ? 1 : list.contains(where: Self.days.contains) ? 0 : nil }
    func isOnly(_ allowed: Set<String>) -> Bool { list.allSatisfy(allowed.contains) }
    /// Whole words only, so "gas" isn't found in "gastos".
    func contains(phrase: String) -> Bool {
        let padded = " " + list.joined(separator: " ") + " "
        return padded.contains(" \(phrase) ") || padded.contains(" \(phrase)s ")
    }
}

/// One piece of text with an amount in it.
private struct Entry {
    enum Outcome { case draft, unreadable, fee(Decimal) }
    var draft: ExpenseDraft
    var outcome = Outcome.draft

    /// Nil when there is no amount.
    init?(_ piece: String, masked: MaskedText, scanner: MoneyScanner, context: BrainDumpContext) {
        let all = scanner.amounts(in: piece)
        let fee = Self.fee(in: piece, all)
        let others = all.filter { $0 != fee }
        guard let amount = others.first(where: { !$0.maybeCount }) ?? others.first else { return nil }

        let words = Words(piece)
        var needsAttention = others.count > 1
        var source: BrainDumpContext.Place?, destination: BrainDumpContext.Place?
        var type = "expense"

        // Accounts, and which way the money went.
        var marked: BrainDumpContext.Place?
        if let match = piece.firstMatch(of: /\b(to|into|papunta(\s+sa)?)\s*(?<mark>[\u{E000}-\u{E0FF}])/.ignoresCase()), let mark = match.mark.first { marked = masked.place(for: mark) }
        var named: [BrainDumpContext.Place] = []
        for place in masked.places(in: piece) where !named.contains(place) { named.append(place) }
        let cash = context.places.first(where: \.isCash)
        let isMove = words.list.contains { ["transfer", "transferred", "move", "moved", "lipat", "nilipat"].contains($0) }
        let isSent = words.list.contains { ["send", "sent"].contains($0) }
        let isCashIn = piece.contains(MaskedText.cashIn), isCashOut = piece.contains(MaskedText.cashOut)

        if named.isEmpty, isCashIn, cash != nil, !words.isOnly(Words.connectors) {
            // "60 snack cash in the mall"
            source = cash
        } else if isCashIn {
            type = "transfer"
            destination = marked ?? named.last
            source = named.first { $0 != destination } ?? cash
        } else if isCashOut {
            type = "transfer"
            destination = cash
            source = named.first { $0 != cash }
        } else if named.count > 1, isMove || isSent || marked != nil {
            type = "transfer"
            destination = marked ?? named.last
            source = named.first { $0 != destination }
        } else if named.count == 1, isMove || (isSent && marked != nil) {
            type = "transfer"
            if marked != nil { destination = marked } else { source = named.first }
        } else {
            source = named.first
            needsAttention = needsAttention || named.count > 1
        }
        if type == "transfer", source == nil || destination == nil || source == destination { needsAttention = true }

        let incomeWords = ["salary", "sweldo", "sahod", "received", "refund", "got paid", "income", "natanggap", "allowance", "stipend", "cashback"]
        if type == "expense", incomeWords.contains(where: words.contains(phrase:)) { type = "income" }

        let title = Self.title(piece, removing: [amount, fee].compactMap { $0?.range }, dropsFee: fee != nil)
        // A sum with no name still counts, but someone has to look at it.
        if title.isEmpty, type != "transfer" { needsAttention = true }

        draft = ExpenseDraft(
            title: title.isEmpty && type == "transfer" ? "Transfer" : title, amount: amount.value, suggestedAccountName: source?.name,
            suggestedDestinationName: destination?.name, suggestedCategory: type == "transfer" ? "" : Self.category(title: title, type: type, context: context).id,
            type: type, fee: fee?.value, daysAgo: words.daysAgo ?? 0, needsAttention: needsAttention)
        if amount.isForeign || fee?.isForeign == true {
            outcome = .unreadable
        } else if named.isEmpty, piece.contains(/\b(fee|instapay|pesonet)\b/.ignoresCase()), amount.value <= 100 || words.contains(phrase: "fee"), words.contains(phrase: "instapay") || words.contains(phrase: "pesonet") || words.contains(phrase: "transfer") || Words(title).list == ["fee"] {
            outcome = .fee(amount.value)
            // On its own it's spending, not a transfer.
            draft.type = "expense"
            draft.suggestedDestinationName = nil
            draft.suggestedCategory = Self.category(title: title, type: "expense", context: context).id
            draft.needsAttention = false
        }
    }

    /// The amount called a fee, when there is another amount beside it.
    static func fee(in text: String, _ amounts: [MoneyScanner.Amount]) -> MoneyScanner.Amount? {
        guard amounts.count > 1 else { return nil }
        return amounts.first { text[..<$0.range.lowerBound].contains(/\bfee\s*(of|is)?\s*$/.ignoresCase()) }
            ?? amounts.last { text[$0.range.upperBound...].prefixMatch(of: /\s*([a-z]+\s+){0,2}fee\b/.ignoresCase()) != nil }
            // "to maya 15 instapay" and "instapay 25". Real ones are small.
            ?? amounts.first { amount in
                amount.value <= 100 && amounts.contains { $0.value > amount.value }
                    && (text[..<amount.range.lowerBound].contains(/\b(instapay|pesonet)\s*$/.ignoresCase()) || text[amount.range.upperBound...].prefixMatch(of: /\s*(instapay|pesonet)\s*$/.ignoresCase()) != nil)
            }
    }

    /// The remembered category of the same thing, else a known word, else the catch-all.
    static func category(title: String, type: String, context: BrainDumpContext) -> (id: String, isKnown: Bool) {
        let kind: Category.Kind = type == "income" ? .income : .expense
        let choices = context.categories.filter { $0.kind == kind }
        if let id = context.remembered[title.lowercased()], choices.contains(where: { $0.id == id }) { return (id, true) }
        let words = Words(title)
        let phrases = choices.flatMap { category in ([category.name.lowercased()] + (context.keywords[category.id] ?? [])).map { ($0, category.id) } }
        if let match = phrases.sorted(by: { $0.0.count > $1.0.count }).first(where: { words.contains(phrase: $0.0) }) { return (match.1, true) }
        return (choices.last?.id ?? "", false)
    }

    private static func title(_ piece: String, removing ranges: [Range<String.Index>], dropsFee: Bool) -> String {
        var text = piece
        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) { text.replaceSubrange(range, with: " ") }
        if dropsFee { text.replace(/\b(instapay|pesonet|transfer|convenience|service|bank)?\s*fee\b|\b(instapay|pesonet)\b/.ignoresCase(), with: " ") }
        text.replace(/(\b(from|via|using|thru|through|with|on|to|into|sa|gamit|papunta)\s*)?[\u{E000}-\u{F8FF}]/.ignoresCase(), with: " ")
        text.replace(/\b(yesterday|kahapon|kagabi|today|kanina|ngayon)\b/.ignoresCase(), with: " ")
        var parts = text.split { $0.isWhitespace || ",;:!?()\"".contains($0) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".-")) }.filter { !$0.isEmpty }
        while let first = parts.first, Words.connectors.contains(first.lowercased()) { parts.removeFirst() }
        if let first = parts.first?.lowercased(), Words.buying.contains(first) {
            let rest = parts.drop { Words.buying.contains($0.lowercased()) || Words.connectors.contains($0.lowercased()) }
            if !rest.isEmpty { parts = Array(rest) }
        }
        while let last = parts.last, Words.connectors.contains(last.lowercased()) { parts.removeLast() }
        let title = parts.joined(separator: " ")
        return title.prefix(1).uppercased() + title.dropFirst()
    }
}

extension RuleExpenseParser {
    static func category(title: String, type: String, context: BrainDumpContext) -> (id: String, isKnown: Bool) { Entry.category(title: title, type: type, context: context) }
}
