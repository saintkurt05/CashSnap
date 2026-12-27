import AppIntents

struct PitakaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log an expense in \(.applicationName)",
                "Add an expense to \(.applicationName)",
                "Log \(\.$category) in \(.applicationName)",
                "Log a \(\.$category) expense in \(.applicationName)",
            ],
            shortTitle: "Log expense",
            systemImageName: "square.and.pencil"
        )
    }
}
