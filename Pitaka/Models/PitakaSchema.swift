import SwiftData

/// Version 1 of the stored data.
///
/// Safe without a new version: adding an enum case, an optional property, or a property with a
/// default value. To rename, remove or retype a property: freeze the current models inside this
/// enum, add `PitakaSchemaV2`, and add a stage to the plan below.
enum PitakaSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Account.self, RecurringBill.self, AssetHolding.self, Transaction.self, FXRateSnapshot.self]
    }
}

enum PitakaMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [PitakaSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
