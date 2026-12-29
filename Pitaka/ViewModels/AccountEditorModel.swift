import Foundation
import Observation

/// Adding or editing one account. Copies everything out of it, so nothing changes until Save.
@MainActor
@Observable
final class AccountEditorModel {
    private(set) var account: Account?
    let isPocket: Bool
    let title: String
    var draft: AccountDraft
    var openingText = ""
    var errorMessage: String?
    private let original: AccountDraft

    init(_ account: Account? = nil) {
        self.account = account
        isPocket = account?.isPocket ?? false
        title = account == nil ? "New account" : isPocket ? "Edit pocket" : "Edit account"
        let draft = account.map { AccountDraft(name: $0.name, kind: $0.kind, logoName: $0.logoName, cardStyle: $0.cardStyle, isSpendable: $0.isSpendable) } ?? AccountDraft()
        self.draft = draft
        original = draft
    }

    var isNew: Bool { account == nil }
    /// Nil once the account was deleted, here or by a sync. A deleted record must not be read.
    var existing: Account? { account.flatMap { $0.modelContext == nil ? nil : $0 } }
    var hasChanges: Bool { draft != original || !openingText.trimmed.isEmpty }
    var canSave: Bool { hasChanges && !draft.name.trimmed.isEmpty && (openingText.trimmed.isEmpty || Format.parse(openingText) != nil) }

    /// Includes a logo this account already has but the strip doesn't offer.
    var logos: [AccountLogo] {
        let offered = AppDefaults.accountLogos
        guard let current = original.logoName, !offered.contains(where: { $0.assetName == current }) else { return offered }
        return [AccountLogo(current, name: "Current logo", kind: original.kind, card: original.cardStyle)] + offered
    }

    /// For a new account the name, type and card follow the logo. A name typed by hand stays.
    func select(_ logo: AccountLogo?) {
        let previous = AppDefaults.accountLogos.first { $0.assetName == draft.logoName }
        draft.logoName = logo?.assetName
        guard isNew, let logo else { return }
        if draft.name.trimmed.isEmpty || draft.name == previous?.name { draft.name = logo.name }
        draft.kind = logo.kind
        draft.cardStyle = logo.card
    }

    func save(with ledger: LedgerService) -> Bool {
        var draft = draft
        draft.openingBalance = Format.parse(openingText) ?? 0
        do { try ledger.save(draft, editing: account); return true } catch { errorMessage = error.localizedDescription; return false }
    }
}
