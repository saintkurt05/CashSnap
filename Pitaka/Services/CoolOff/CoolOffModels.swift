import Foundation

// The shared contract for the cool-off vault: its values, and what its parts ask of each other.

/// Raw values are stored: never rename one.
enum CoolOffStatus: String, Codable, CaseIterable, Sendable { case cooling, skipped, bought }

/// How long to wait. The raw value is hours, and is stored.
enum CoolOffDurationOption: Int, CaseIterable, Identifiable, Sendable {
    case hours24 = 24, hours48 = 48, hours72 = 72, days7 = 168

    var id: Int { rawValue }
    var title: String { self == .days7 ? "7d" : "\(rawValue)h" }
    var spokenTitle: String { self == .days7 ? "7 days" : "\(rawValue) hours" }
}

/// What buying something would do, in the base currency. Only worked out, never written anywhere.
struct CoolOffImpactSnapshot: Equatable, Sendable {
    let price: Decimal
    /// Safe to spend per day, before and after, in whole units.
    let paceBefore: Decimal
    let paceAfter: Decimal
    /// How far below zero safe to spend would end up. Zero when it wouldn't.
    let shortfallAfter: Decimal
    /// Days of usual spending the price equals. Nil without a full month of spending to go by.
    let runwayDays: Decimal?
    /// Nil until an hourly rate is set.
    let workHours: Decimal?

    var paceDrop: Decimal { paceBefore - paceAfter }
}

struct CoolOffStats: Equatable, Sendable {
    /// Skipped, so never spent.
    var totalSavedAllTimePHP: Decimal = 0
    /// Skipped in this calendar month.
    var totalSavedThisMonthPHP: Decimal = 0
    var skippedCount = 0
    var boughtCount = 0
    /// Everything undecided, whether or not its pause is over.
    var activeCoolingCount = 0
    /// The undecided ones whose pause is over.
    var readyToReviewCount = 0

    var stillWaitingCount: Int { activeCoolingCount - readyToReviewCount }
}

/// What a notification needs to know about an item, as a value that can leave the main actor.
struct CoolOffReminder: Equatable, Sendable {
    let itemID: UUID
    let notificationIdentifier: String
    let title: String
    let price: Decimal
    /// The pause first chosen, or nil once it was extended.
    let durationHours: Int?
    let unlockAt: Date

    static func identifier(for itemID: UUID) -> String { "\(prefix)\(itemID.uuidString)" }
    /// Every pending request that starts with this is ours.
    static let prefix = "cool-off-"
}

extension CoolOffReminder {
    init(_ item: CoolOffItem) {
        self.init(itemID: item.id, notificationIdentifier: item.notificationIdentifier, title: item.title, price: item.estimatedPricePHP,
                  durationHours: item.isExtended ? nil : item.durationHours, unlockAt: item.unlockAt)
    }
}

/// What the person tapped. The raw values are the notification action identifiers.
enum CoolOffNotificationAction: String, CaseIterable, Sendable {
    case skipAndKeep = "SKIP_AND_KEEP"
    case extend24h = "EXTEND_24H"
    /// Also a plain tap on the notification.
    case reviewInApp = "REVIEW_IN_APP"

    static let categoryIdentifier = "COOL_OFF_READY"
    /// Holds the item's id as a string in the notification's `userInfo`.
    static let itemKey = "coolOffItem"
}

@MainActor
protocol CoolOffNotificationScheduling: AnyObject {
    /// Schedules, or replaces, the reminder for one item. `mayAsk` lets the system ask for permission if it never has,
    /// and is true only when the person parks something. Without permission nothing happens, and nothing fails.
    func schedule(_ reminder: CoolOffReminder, mayAsk: Bool) async
    /// Pending and already delivered.
    func cancel(_ identifiers: [String])
    /// Makes the pending reminders match these undecided items: adds what is missing, rewrites what changed (privacy
    /// may have been turned on since), and removes the rest. For after a sync, a restore or a change of privacy.
    /// Never asks for permission.
    func refresh(_ reminders: [CoolOffReminder]) async
}

/// The only way items change, apart from buying, which `LedgerService` does in the same save as the expense.
/// Each action is one `commit()`: it either happens whole or throws and changes nothing.
@MainActor
protocol CoolOffVaultManaging: AnyObject {
    @discardableResult
    func parkItem(title: String, price: Decimal, categoryID: String, sourceNote: String?, duration: CoolOffDurationOption, now: Date) throws -> CoolOffItem
    /// Corrects a typo. The pause stays as it is.
    func update(_ item: CoolOffItem, title: String, price: Decimal, categoryID: String, sourceNote: String?) throws
    func skipAndKeep(_ item: CoolOffItem, now: Date) throws
    func extendCooldown(_ item: CoolOffItem, extraHours: Int, now: Date) throws
    /// Links an expense that is already in the ledger.
    func markBought(_ item: CoolOffItem, linkedTransactionID: UUID, now: Date) throws
    func delete(_ item: CoolOffItem) throws
    /// Waits until reminders started by the actions above are in place. For notification actions, which iOS lets run only briefly.
    func finishReminders() async
}

extension CoolOffVaultManaging {
    func skipAndKeep(_ item: CoolOffItem) throws { try skipAndKeep(item, now: .now) }
    func extendCooldown(_ item: CoolOffItem) throws { try extendCooldown(item, extraHours: 24, now: .now) }
    func markBought(_ item: CoolOffItem, linkedTransactionID: UUID) throws { try markBought(item, linkedTransactionID: linkedTransactionID, now: .now) }
}

enum CoolOffError: LocalizedError, Equatable {
    case nameRequired, priceRequired, alreadyDecided, changedMeanwhile, expenseMissing

    var errorDescription: String? {
        switch self {
        case .nameRequired: "Say what it is."
        case .priceRequired: "Enter a price above zero."
        case .alreadyDecided: "You already decided on this one."
        case .changedMeanwhile: "This was removed on another device in the meantime."
        case .expenseMissing: "That expense isn’t in the ledger, so nothing was changed."
        }
    }
}

/// Your pay per hour, for seeing a price as hours of work. Stays on this device: never synced, backed up or exported.
enum CoolOffHourlyRate {
    /// The `@AppStorage` key. Stored with `DecimalStorage`; empty means not set.
    static let storageKey = "coolOffHourlyRate"
}
