import Foundation
import SwiftData

/// Something you save for. Money set aside is only an earmark: it stays in its account, and no balance or total knows
/// about it. It just stops counting in Safe to spend.
@Model
final class SavingsGoal {
    @Attribute(.unique) var id: UUID = UUID()
    var name: String = ""
    private(set) var targetRaw: String = "0"
    private(set) var setAsideRaw: String = "0"
    var createdAt: Date = Date()
    /// When this last changed, and on which device. Set by `ModelContext.commit()`, and decides which version sync keeps.
    var updatedAt: Date = Date()
    var lastModifiedByDeviceID: String = ""

    init(name: String, target: Decimal, now: Date = .now) {
        self.name = name
        targetRaw = DecimalStorage.encode(target)
        createdAt = now
    }

    /// In the base currency, like `setAside`.
    var target: Decimal {
        get { DecimalStorage.decode(targetRaw) }
        set { targetRaw = DecimalStorage.encode(newValue) }
    }
    /// Never below zero. May go past the target.
    var setAside: Decimal {
        get { DecimalStorage.decode(setAsideRaw) }
        set { setAsideRaw = DecimalStorage.encode(newValue) }
    }
    var remaining: Decimal { max(0, target - setAside) }
    var isReached: Bool { remaining == 0 }
    /// 0 to 1.
    var progress: Decimal { target > 0 ? min(1, setAside / target) : 0 }

    /// False once it was deleted, here or by a sync. Its other properties must not be read then.
    var isInLedger: Bool { modelContext != nil && !isDeleted }
}

extension Sequence<SavingsGoal> {
    /// What Safe to spend leaves alone.
    var setAsideTotal: Decimal { reduce(0) { $1.isInLedger ? $0 + $1.setAside : $0 } }
}
