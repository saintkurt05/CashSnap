import Foundation

/// The numbers and names that mean "my own GCash" or "my own Maya". Kept in this phone's settings rather than the
/// ledger, so no export or backup ever carries them.
struct OwnAccounts {
    enum Verdict: Equatable, Sendable { case mine, someoneElse, unknown }
    static let key = "ownAccountIdentifiers"
    static let questionKey = "possibleOwnTransfers"
    static let repaymentKey = "possibleRepayments"
    var defaults = UserDefaults.standard

    // MARK: Identifiers

    /// As typed: "0917 000 1234, MARIA SANTOS".
    func text(for account: Account) -> String { stored(Self.key)[Self.owner(account)] ?? "" }
    func setText(_ text: String, for account: Account) { store(text.trimmed.isEmpty ? nil : text, Self.owner(account), in: Self.key) }
    func identifiers(for account: Account) -> [String] { text(for: account).components(separatedBy: CharacterSet(charactersIn: ",;\n")).map(\.trimmed).filter { !$0.isEmpty } }
    /// Pockets share their institution's.
    private static func owner(_ account: Account) -> String { (account.parent ?? account).id.uuidString }

    // MARK: "Was this a transfer to your GCash?"

    /// The account an expense may really have gone to.
    func ask(about row: UUID, destination: UUID?) { store(destination?.uuidString, row.uuidString, in: Self.questionKey) }
    static func destination(of row: UUID, in raw: String) -> UUID? { decode(raw)[row.uuidString].flatMap(UUID.init) }

    // MARK: "Apply this to what Juan owes you?"

    /// The person money that arrived may be from.
    func askRepayment(about row: UUID, person: UUID?) { store(person?.uuidString, row.uuidString, in: Self.repaymentKey) }
    static func person(of row: UUID, in raw: String) -> UUID? { destination(of: row, in: raw) }

    /// Deleted accounts leave nothing behind.
    static func forget(_ ids: Set<UUID>, in defaults: UserDefaults = .standard) {
        let settings = OwnAccounts(defaults: defaults), known = settings.stored(key)
        for id in ids where known[id.uuidString] != nil { settings.store(nil, id.uuidString, in: key) }
    }

    func clear() { [Self.key, Self.questionKey, Self.repaymentKey].forEach(defaults.removeObject) }

    private func stored(_ key: String) -> [String: String] { Self.decode(defaults.string(forKey: key) ?? "") }
    private static func decode(_ raw: String) -> [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))) ?? [:] }
    private func store(_ value: String?, _ id: String, in key: String) {
        var all = stored(key)
        all[id] = value
        defaults.set((try? JSONEncoder().encode(all)).map { String(decoding: $0, as: UTF8.self) }, forKey: key)
    }

    // MARK: Matching

    /// Unknown when there is nothing to compare: no identifiers saved, or a receipt that shows neither.
    static func verdict(on receipt: ParsedReceipt, identifiers: [String]) -> Verdict {
        var compared = false
        for identifier in identifiers {
            let digits = identifier.filter(\.isNumber)
            if digits.count >= 4, !identifier.contains(where: \.isLetter) {
                guard let number = receipt.destinationAccount, number.filter(\.isNumber).count >= 4 else { continue }
                compared = true
                if isSame(digits, number) { return .mine }
            } else if let name = receipt.recipientOrMerchant, !name.contains(where: { "•*".contains($0) }), !nameWords(identifier).isEmpty {
                compared = true
                if nameWords(identifier) == nameWords(name) { return .mine }
            }
        }
        return compared ? .someoneElse : .unknown
    }

    /// 0917…, 63917… and 917… are one number. A masked one, or a saved ending, compares the end only.
    private static func isSame(_ own: String, _ shown: String) -> Bool {
        let digits = shown.filter(\.isNumber)
        if own.count < 10 { return digits.hasSuffix(own) }
        if digits.count < shown.count { return shown.suffix(4).allSatisfy(\.isNumber) && own.hasSuffix(shown.suffix(4)) }
        return digits.count >= 10 && own.suffix(10) == digits.suffix(10)
    }

    /// The whole name must match. Initials are left out, since receipts differ on them.
    static func nameWords(_ name: String) -> [String] {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().split { !$0.isLetter }.filter { $0.count > 1 }.map(String.init)
    }
}
