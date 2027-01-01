import SwiftUI
import WidgetKit

@main
struct PitakaControls: WidgetBundle {
    var body: some Widget {
        QuickLogControl()
        SafeToSpendWidget()
    }
}

/// For Control Center, the Lock Screen's corners and the Action button.
struct QuickLogControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "QuickLog") {
            ControlWidgetButton(action: OpenQuickLogIntent()) { Label("Quick log", systemImage: "square.and.pencil") }
        }
        .displayName("Quick log")
        .description("Opens CashSnap with the number pad ready.")
    }
}
