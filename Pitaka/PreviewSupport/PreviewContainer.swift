import SwiftData
import SwiftUI

/// Wraps a preview in an in-memory store with fixed prices. No network, no real data.
struct PreviewContainer<Content: View>: View {
    private let container: ModelContainer?
    @State private var market: MarketStore
    // Its own settings, so a preview never opens locked.
    @State private var lock = AppLock(defaults: UserDefaults(suiteName: "PitakaPreviews") ?? .standard)
    @State private var navigation = AppNavigation()
    private let content: Content

    init(sampleActivity: Bool = true, failure: PriceServiceError? = nil, @ViewBuilder content: () -> Content) {
        container = try? AppStore.makeContainer(inMemory: true)
        if let context = container?.mainContext {
            try? SeedData.installIfNeeded(in: context)
            if sampleActivity { try? SampleData.install(in: context) }
        }
        _market = State(initialValue: MarketStore(service: MockCryptoPriceService(failingWith: failure)))
        self.content = content()
    }

    var body: some View {
        if let container {
            content.environment(market).environment(lock).environment(navigation).modelContainer(container)
        } else {
            Text("Preview store failed to load")
        }
    }
}
