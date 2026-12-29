import Foundation
import Observation
import SwiftUI

/// Adding or editing one bill.
@MainActor
@Observable
final class BillEditorModel {
    let bill: RecurringBill?
    var draft: BillDraft
    var amountText: String
    var errorMessage: String?
    /// Kept while another logo is selected, so trying one out doesn't lose the photo.
    private(set) var importedLogo: Data?
    private(set) var isImportingLogo = false
    private(set) var logoError: String?
    private let today: Date

    init(_ bill: RecurringBill? = nil, today: Date = .now) {
        self.bill = bill
        self.today = Calendar.current.startOfDay(for: today)
        if let bill {
            draft = BillDraft(name: bill.name, category: bill.category, amount: bill.amount, currencyCode: bill.currencyCode, cycle: bill.billingCycle,
                              dueDay: bill.dueDay, startDate: bill.startDate, fundingAccount: bill.payableAccount, autoLogExpense: bill.autoLogExpense,
                              isActive: bill.isActive, notes: bill.notes ?? "",
                              logoAssetName: bill.logoAssetName, logoImageData: bill.logoImageData, symbolName: bill.fallbackSymbolName)
            amountText = Format.editable(bill.amount)
            importedLogo = bill.logoImageData
        } else {
            draft = BillDraft(dueDay: Calendar.current.component(.day, from: today), startDate: Calendar.current.startOfDay(for: today))
            amountText = ""
        }
    }

    /// A new cycle counts from today, so switching never makes old periods due.
    var cycle: BillingCycle {
        get { draft.cycle }
        set {
            draft.cycle = newValue
            let isOriginal = newValue == bill?.billingCycle
            draft.startDate = isOriginal ? bill?.startDate ?? today : today
            if newValue != .monthly { draft.dueDay = Calendar.current.component(.day, from: draft.startDate) }
        }
    }

    /// Weekly and yearly bills are set by date: it gives the weekday, or the day and month.
    var firstDue: Date {
        get { draft.startDate }
        set {
            draft.startDate = Calendar.current.startOfDay(for: newValue)
            draft.dueDay = Calendar.current.component(.day, from: newValue)
        }
    }
    var firstDueRange: PartialRangeFrom<Date> { min(today, draft.startDate, bill?.startDate ?? today)... }

    var currencies: [String] { AppDefaults.baseCurrencyCode == "USD" ? ["USD"] : [AppDefaults.baseCurrencyCode, "USD"] }
    var amountIsUnreadable: Bool { !amountText.trimmed.isEmpty && Format.parse(amountText) == nil }
    var canSave: Bool { !draft.name.trimmed.isEmpty && (Format.parse(amountText) ?? 0) > 0 && !isImportingLogo }

    func save(with ledger: LedgerService) -> Bool {
        draft.amount = Format.parse(amountText) ?? 0
        do { try ledger.save(draft, editing: bill); return true } catch { errorMessage = error.localizedDescription; return false }
    }

    // MARK: Logo

    enum Logo: Hashable {
        /// Initials for a subscription, the category's icon for the rest.
        case automatic
        case photo, asset(String), symbol(String)
    }

    /// SF Symbols offered in the logo strip, with the names VoiceOver reads.
    static let symbols: KeyValuePairs = [
        "tv": "TV", "music.note": "Music", "gamecontroller": "Games", "cloud": "Cloud", "house": "Home", "bolt": "Electricity",
        "drop": "Water", "wifi": "Internet", "iphone": "Phone", "car": "Car", "dumbbell": "Fitness", "shield": "Insurance",
    ]

    var logo: Logo {
        get {
            if draft.logoImageData != nil { return .photo }
            if let name = draft.logoAssetName, PlatformImage(named: name) != nil { return .asset(name) }
            return draft.symbolName == BillBadge.automaticSymbol ? .automatic : .symbol(draft.symbolName)
        }
        set {
            let badge = badge(showing: newValue)
            (draft.logoImageData, draft.logoAssetName, draft.symbolName) = (badge.logoImageData, badge.logoAssetName, badge.chosenSymbolName)
            logoError = nil
        }
    }

    /// Includes a logo or symbol this bill already uses but the strip doesn't offer.
    var logoChoices: [Logo] {
        var choices = [.automatic] + (importedLogo == nil ? [] : [.photo]) + AppDefaults.billLogos.map { Logo.asset($0.assetName) } + Self.symbols.map { .symbol($0.key) }
        if !choices.contains(logo) { choices.insert(logo, at: 1) }
        return choices
    }

    func title(of logo: Logo) -> String {
        switch logo {
        case .automatic: badge(showing: .automatic).symbolName == nil ? "Automatic, initials" : "Automatic, category icon"
        case .photo: "Your photo"
        case let .asset(name): AppDefaults.billLogos.first { $0.assetName == name }?.name ?? "Current logo"
        case let .symbol(name): Self.symbols.first { $0.key == name }?.value ?? "Current icon"
        }
    }

    var badge: BillBadge {
        BillBadge(name: draft.name, logoAssetName: draft.logoAssetName, logoImageData: draft.logoImageData, chosenSymbolName: draft.symbolName, category: draft.category)
    }
    func badge(showing logo: Logo) -> BillBadge {
        var badge = BillBadge(name: draft.name, category: draft.category)
        switch logo {
        case .automatic: break
        case .photo: badge.logoImageData = importedLogo
        case let .asset(name): badge.logoAssetName = name
        case let .symbol(name): badge.chosenSymbolName = name
        }
        return badge
    }

    /// Scales the picture down and selects it. On failure the current logo stays.
    func importLogo(_ load: () async throws -> Data?) async {
        isImportingLogo = true
        defer { isImportingLogo = false }
        logoError = nil
        do {
            guard let data = try await load() else { throw LogoArt.ImportError.unreadable }
            importedLogo = try await LogoArt.prepareImport(data)
            logo = .photo
        } catch is CancellationError {
        } catch {
            logoError = LogoArt.ImportError.unreadable.localizedDescription
        }
    }

    func removeImportedLogo() {
        importedLogo = nil
        if logo == .photo { logo = .automatic }
    }
}
