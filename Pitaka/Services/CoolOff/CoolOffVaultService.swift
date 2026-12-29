import Foundation
import SwiftData

/// Parks things you want, and records what you decide. Reminders follow only once a change is saved.
@MainActor
final class CoolOffVaultService: CoolOffVaultManaging {
    private let context: ModelContext
    private let scheduler: any CoolOffNotificationScheduling

    init(context: ModelContext, scheduler: any CoolOffNotificationScheduling) {
        self.context = context
        self.scheduler = scheduler
    }

    // MARK: Actions

    @discardableResult
    func parkItem(title: String, price: Decimal, categoryID: String, sourceNote: String?, duration: CoolOffDurationOption, now: Date) throws -> CoolOffItem {
        let title = try Self.valid(title, price)
        let item = try inOneSave {
            let item = CoolOffItem(title: title, estimatedPricePHP: price, categoryID: Self.category(categoryID, else: Self.defaultCategoryID),
                                   sourceNote: Self.note(sourceNote), duration: duration, now: now)
            context.insert(item)
            return item
        }
        remind(of: item, mayAsk: true)
        return item
    }

    func update(_ item: CoolOffItem, title: String, price: Decimal, categoryID: String, sourceNote: String?) throws {
        try requirePresent(item)
        let title = try Self.valid(title, price)
        try inOneSave {
            item.title = title
            item.estimatedPricePHP = price
            // Another version of the app may know a category this one doesn't, so the item keeps its own.
            item.categoryRaw = Self.category(categoryID, else: item.categoryRaw)
            item.sourceNote = Self.note(sourceNote)
        }
        if item.status == .cooling { remind(of: item, mayAsk: false) }
    }

    func skipAndKeep(_ item: CoolOffItem, now: Date) throws {
        try requireCooling(item)
        try inOneSave { item.skip(at: now) }
        cancelReminder(item.notificationIdentifier)
    }

    func extendCooldown(_ item: CoolOffItem, extraHours: Int, now: Date) throws {
        try requireCooling(item)
        guard extraHours > 0 else { return }
        try inOneSave { item.extend(byHours: extraHours, now: now) }
        remind(of: item, mayAsk: false)
    }

    func markBought(_ item: CoolOffItem, linkedTransactionID: UUID, now: Date) throws {
        try requirePresent(item)
        let isRepeat = item.status == .bought && item.linkedTransactionID == linkedTransactionID
        if !isRepeat { try requireCooling(item) }
        guard let expense = try expense(linkedTransactionID), try !isTaken(expense, byOtherThan: item) else { throw CoolOffError.expenseMissing }
        try inOneSave {
            // Repeating keeps the day it was decided.
            if !isRepeat { item.markBought(by: linkedTransactionID, at: now) }
            if expense.coolOffItemID != item.id { expense.coolOffItemID = item.id }
        }
        cancelReminder(item.notificationIdentifier)
    }

    /// The expense that bought it stays in the ledger.
    func delete(_ item: CoolOffItem) throws {
        try requirePresent(item)
        let reminder = item.notificationIdentifier, id: UUID? = item.id
        try inOneSave {
            for row in try context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.coolOffItemID == id })) { row.coolOffItemID = nil }
            context.delete(item)
        }
        cancelReminder(reminder)
    }

    // MARK: Reminders

    /// The latest reminder work for each scheduler. Shared by every service that uses it, because screens and
    /// notification actions make their own: a skip must wait for the parking it undoes, or its reminder would stay.
    private static var queues: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var queue: Task<Void, Never>? { Self.queues[ObjectIdentifier(scheduler)] }

    func finishReminders() async {
        var last: Task<Void, Never>?
        // Something may be added while waiting.
        while queue != last {
            last = queue
            await last?.value
        }
    }

    private func remind(of item: CoolOffItem, mayAsk: Bool) {
        let reminder = CoolOffReminder(item)
        enqueue { await $0.schedule(reminder, mayAsk: mayAsk) }
    }

    private func cancelReminder(_ identifier: String) { enqueue { $0.cancel([identifier]) } }

    /// Holds the scheduler and not the service, so the work outlives it.
    private func enqueue(_ work: @escaping @MainActor (any CoolOffNotificationScheduling) async -> Void) {
        let previous = queue, scheduler = scheduler
        Self.queues[ObjectIdentifier(scheduler)] = Task {
            await previous?.value
            await work(scheduler)
        }
    }

    // MARK: Validation

    private static func valid(_ title: String, _ price: Decimal) throws -> String {
        guard !title.trimmed.isEmpty else { throw CoolOffError.nameRequired }
        guard price > 0 else { throw CoolOffError.priceRequired }
        return title.trimmed
    }

    private static func note(_ text: String?) -> String? { text.flatMap { $0.trimmed.isEmpty ? nil : $0.trimmed } }

    /// Forks choose their own categories, so none is certain to exist.
    private static var defaultCategoryID: String {
        let ids = AppDefaults.categories.filter { $0.kind == .expense }.map(\.id)
        return ["shopping", "other"].first(where: ids.contains) ?? ids.first ?? "shopping"
    }
    private static func category(_ id: String, else fallback: String) -> String { Category.find(id)?.kind == .expense ? id : fallback }

    /// A sync can remove an item while it is on screen.
    private func requirePresent(_ item: CoolOffItem) throws {
        guard item.modelContext === context, !item.isDeleted else { throw CoolOffError.changedMeanwhile }
    }

    private func requireCooling(_ item: CoolOffItem) throws {
        try requirePresent(item)
        guard item.status == .cooling else { throw CoolOffError.alreadyDecided }
    }

    private func expense(_ id: UUID) throws -> Transaction? {
        try context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })).first { $0.type == .expense }
    }

    /// One expense buys one item.
    private func isTaken(_ expense: Transaction, byOtherThan item: CoolOffItem) throws -> Bool {
        let expenseID: UUID? = expense.id, itemID = item.id
        // Not `fetchCount`, which can still count what a rollback just undid.
        return try !context.fetch(FetchDescriptor<CoolOffItem>(predicate: #Predicate { $0.linkedTransactionID == expenseID && $0.id != itemID })).isEmpty
    }

    /// All of it reaches the disk, or none of it.
    private func inOneSave<Value>(_ change: () throws -> Value) throws -> Value {
        // Whatever was pending isn't part of this, so a failure here must not undo it.
        if context.hasChanges { try context.commit() }
        do {
            let value = try change()
            try context.commit()
            return value
        } catch {
            context.rollback()
            throw error
        }
    }
}
