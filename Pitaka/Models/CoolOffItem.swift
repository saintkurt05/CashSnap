import Foundation
import SwiftData

/// Something you want, waiting out a pause before you decide. Not an expense: no balance or total knows about it
/// until `LedgerService` writes the row that buys it.
@Model
final class CoolOffItem {
    @Attribute(.unique) var id: UUID = UUID()
    var title: String = ""
    private(set) var estimatedPriceRaw: String = "0"
    /// An `AppDefaults.categories` id.
    var categoryRaw: String = "shopping"
    /// Where you saw it, such as "Shopee 12.12".
    var sourceNote: String?
    /// The pause first chosen. `unlockAt` is what counts, because it can be extended.
    var durationHours: Int = 48
    var createdAt: Date = Date()
    var unlockAt: Date = Date()
    private(set) var statusRaw: String = "cooling"
    private(set) var decidedAt: Date?
    /// The expense that bought it.
    private(set) var linkedTransactionID: UUID?
    var notificationIdentifier: String = ""
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""

    init(title: String, estimatedPricePHP: Decimal, categoryID: String = "shopping", sourceNote: String? = nil,
         duration: CoolOffDurationOption = .hours48, now: Date = .now) {
        let id = UUID()
        self.id = id
        self.title = title
        estimatedPriceRaw = DecimalStorage.encode(estimatedPricePHP)
        categoryRaw = categoryID
        self.sourceNote = sourceNote
        durationHours = duration.rawValue
        createdAt = now
        unlockAt = now.addingTimeInterval(TimeInterval(duration.rawValue * 3600))
        notificationIdentifier = CoolOffReminder.identifier(for: id)
    }

    /// In the base currency.
    var estimatedPricePHP: Decimal {
        get { DecimalStorage.decode(estimatedPriceRaw) }
        set { estimatedPriceRaw = DecimalStorage.encode(newValue) }
    }
    var status: CoolOffStatus { CoolOffStatus(rawValue: statusRaw) ?? .cooling }

    func isReady(at now: Date = .now) -> Bool { status == .cooling && now >= unlockAt }

    /// A second of slack, because dates lose fractions on the way through a backup.
    var isExtended: Bool { unlockAt.timeIntervalSince(createdAt) > TimeInterval(durationHours * 3600 + 1) }

    // MARK: Transitions. They only change the item; the caller saves.

    func skip(at now: Date = .now) { settle(.skipped, at: now) }

    func markBought(by transactionID: UUID, at now: Date = .now) {
        settle(.bought, at: now)
        linkedTransactionID = transactionID
    }

    /// Adds to what is left, or starts from now when the pause is already over.
    func extend(byHours hours: Int, now: Date = .now) {
        unlockAt = max(now, unlockAt).addingTimeInterval(TimeInterval(hours * 3600))
    }

    /// Undecided again, for when the expense that bought it is deleted.
    func reopen() {
        statusRaw = CoolOffStatus.cooling.rawValue
        decidedAt = nil
        linkedTransactionID = nil
    }

    private func settle(_ status: CoolOffStatus, at now: Date) {
        statusRaw = status.rawValue
        decidedAt = now
        linkedTransactionID = nil
    }

    /// Puts back a stored version, for restoring and syncing.
    func restoreDecision(statusRaw: String, decidedAt: Date?, linkedTransactionID: UUID?) {
        self.statusRaw = statusRaw
        self.decidedAt = decidedAt
        self.linkedTransactionID = linkedTransactionID
    }
}
