import Foundation
import SwiftData

/// The one place that opens the database. The app and its App Intents share this container,
/// because intents run inside the app's own process.
@MainActor
enum AppStore {
    static let shared: Result<ModelContainer, any Error> = Result {
        let container = try makeContainer(inMemory: AppConfiguration.usesSampleData)
        try SeedData.installIfNeeded(in: container.mainContext)
        if AppConfiguration.isScreenshotDemo {
            try ScreenshotDemo.install(in: container.mainContext)
        } else if AppConfiguration.usesSampleData {
            try SampleData.install(in: container.mainContext)
        } else {
            try SeedData.addMissingLogos(in: container.mainContext)
        }
        return container
    }

    static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: PitakaSchemaV1.self)
        let configuration = if let url {
            ModelConfiguration(schema: schema, url: url)
        } else {
            ModelConfiguration("Pitaka", schema: schema, isStoredInMemoryOnly: inMemory)
        }
        return try ModelContainer(for: schema, migrationPlan: PitakaMigrationPlan.self, configurations: configuration)
    }
}
