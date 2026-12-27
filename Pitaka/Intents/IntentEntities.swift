import AppIntents
import SwiftData

/// A spending category from `AppDefaults`.
struct ExpenseCategoryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
    static let defaultQuery = ExpenseCategoryQuery()

    let id: String
    let name: String
    let symbolName: String

    init(_ category: Category) {
        id = category.id
        name = category.name
        symbolName = category.symbolName
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbolName))
    }

    static var all: [ExpenseCategoryEntity] { AppDefaults.categories.filter { $0.kind == .expense }.map(ExpenseCategoryEntity.init) }
}

struct ExpenseCategoryQuery: EnumerableEntityQuery {
    func allEntities() async throws -> [ExpenseCategoryEntity] { ExpenseCategoryEntity.all }
    func suggestedEntities() async throws -> [ExpenseCategoryEntity] { ExpenseCategoryEntity.all }
    func entities(for identifiers: [String]) async throws -> [ExpenseCategoryEntity] {
        ExpenseCategoryEntity.all.filter { identifiers.contains($0.id) }
    }
}

/// An account or pocket money can be posted to. Carries no balance, so none can reach Siri or the Lock Screen.
struct AccountEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = AccountQuery()

    let id: UUID
    let name: String
    let institution: String?

    @MainActor
    init(_ account: Account) {
        id = account.id
        name = account.name
        institution = account.parent?.name
    }

    var displayRepresentation: DisplayRepresentation {
        if let institution { DisplayRepresentation(title: "\(name)", subtitle: "\(institution)") } else { DisplayRepresentation(title: "\(name)") }
    }

    /// In card order. `text` matches the account's or its institution's name.
    @MainActor
    static func postable(in context: ModelContext, matching text: String? = nil) throws -> [AccountEntity] {
        let all = try context.fetch(FetchDescriptor<Account>()).postable.map(AccountEntity.init)
        guard let text = text?.trimmed, !text.isEmpty else { return all }
        return all.filter { $0.name.localizedStandardContains(text) || $0.institution?.localizedStandardContains(text) == true }
    }
}

struct AccountQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [AccountEntity] {
        try suggestions().filter { identifiers.contains($0.id) }
    }
    @MainActor
    func entities(matching string: String) async throws -> [AccountEntity] { try suggestions(matching: string) }
    @MainActor
    func suggestedEntities() async throws -> [AccountEntity] { try suggestions() }

    @MainActor
    private func suggestions(matching text: String? = nil) throws -> [AccountEntity] {
        try AccountEntity.postable(in: ExpenseLogger.sharedContext(), matching: text)
    }
}
