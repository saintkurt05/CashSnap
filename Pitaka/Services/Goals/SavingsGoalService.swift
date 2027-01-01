import Foundation
import SwiftData

enum SavingsGoalError: LocalizedError, Equatable {
    case nameRequired, targetRequired, amountRequired, moreThanSetAside, changedMeanwhile

    var errorDescription: String? {
        switch self {
        case .nameRequired: "Give the goal a name."
        case .targetRequired: "Enter a target above zero."
        case .amountRequired: "Enter an amount above zero."
        case .moreThanSetAside: "That’s more than is set aside. Enter a smaller amount."
        case .changedMeanwhile: "This goal was removed on another device in the meantime."
        }
    }
}

/// The only place that changes a `SavingsGoal`. Writes no ledger row, because no money moves.
@MainActor
struct SavingsGoalService {
    let context: ModelContext

    @discardableResult
    func create(name: String, target: Decimal, now: Date = .now) throws -> SavingsGoal {
        let name = try Self.valid(name, target)
        return try context.inOneSave {
            let goal = SavingsGoal(name: name, target: target, now: now)
            context.insert(goal)
            return goal
        }
    }

    func update(_ goal: SavingsGoal, name: String, target: Decimal) throws {
        try requirePresent(goal)
        let name = try Self.valid(name, target)
        try context.inOneSave { (goal.name, goal.target) = (name, target) }
    }

    /// Past what is safe to spend, or past the target, is allowed.
    func setAside(_ amount: Decimal, for goal: SavingsGoal) throws {
        try requirePresent(goal)
        guard amount > 0 else { throw SavingsGoalError.amountRequired }
        try context.inOneSave { goal.setAside += amount }
    }

    func takeBack(_ amount: Decimal, from goal: SavingsGoal) throws {
        try requirePresent(goal)
        guard amount > 0 else { throw SavingsGoalError.amountRequired }
        guard amount <= goal.setAside else { throw SavingsGoalError.moreThanSetAside }
        try context.inOneSave { goal.setAside -= amount }
    }

    /// Its money counts in Safe to spend again.
    func delete(_ goal: SavingsGoal) throws {
        try requirePresent(goal)
        try context.inOneSave { context.delete(goal) }
    }

    private static func valid(_ name: String, _ target: Decimal) throws -> String {
        guard !name.trimmed.isEmpty else { throw SavingsGoalError.nameRequired }
        guard target > 0 else { throw SavingsGoalError.targetRequired }
        return name.trimmed
    }

    /// A sync can remove a goal while it is on screen.
    private func requirePresent(_ goal: SavingsGoal) throws {
        guard goal.modelContext === context, !goal.isDeleted else { throw SavingsGoalError.changedMeanwhile }
    }
}
