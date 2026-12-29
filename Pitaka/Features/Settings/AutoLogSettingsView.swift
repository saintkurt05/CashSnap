#if os(iOS)
import SwiftData
import SwiftUI
import UserNotifications

/// Sets up logging that happens on its own when a bank text or email arrives, and lets you try a message first.
struct AutoLogSettingsView: View {
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: UNAuthorizationStatus?
    @State private var showsMaya = false
    @State private var showsLandbank = false

    var body: some View {
        List {
            Group {
                Section {
                    DisclosureGroup("Maya texts", isExpanded: $showsMaya) {
                        step(1, "In Shortcuts, open Automation, tap + and choose Message.")
                        step(2, "Set Message Contains to the words below, then choose Run Immediately.", copy: "Success! You paid")
                        lastSteps
                    }
                    DisclosureGroup("Landbank iAccess emails", isExpanded: $showsLandbank) {
                        step(1, "In Shortcuts, open Automation, tap + and choose Email. The account must be in the Mail app.")
                        step(2, "Set Sender to the address below, then choose Run Immediately.", copy: "LBPIACCESS@mail.landbank.com")
                        lastSteps
                    }
                    Button("Open Shortcuts") { if let url = URL(string: "shortcuts://") { openURL(url) } }
                } header: { Text("Set up once").foregroundStyle(AppTheme.muted) } footer: {
                    Text("Messages are read on this iPhone and never kept. Codes, adverts and payments already logged are skipped.").foregroundStyle(AppTheme.muted)
                }
                notifications
                ownAccounts
                MessageTester()
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Automatic logging").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .task(id: scenePhase) { status = await AutoLogNotificationManager.shared.status() }
    }

    // MARK: Steps

    @ViewBuilder private var lastSteps: some View {
        step(3, "Add the action Auto-Log Bank Message.")
        step(4, "Set Message Text to Shortcut Input, then tap Done.")
    }

    private func step(_ number: Int, _ text: String, copy: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text("\(number)").monospacedDigit().foregroundStyle(AppTheme.muted)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(text)
                if let copy { CopyButton(text: copy) }
            }
        }
        .font(.subheadline)
        // The copy button would otherwise pull the divider in to its own text.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    // MARK: Notifications

    private var notifications: some View {
        Section {
            switch status {
            case .notDetermined: Button("Allow notifications") { Task { await AutoLogNotificationManager.shared.requestPermission(); status = await AutoLogNotificationManager.shared.status() } }
            case .denied: Button("Turn on in iPhone Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
            case nil: Text("Checking").foregroundStyle(AppTheme.muted)
            default: Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(AppTheme.gain)
            }
        } header: { Text("Notifications").foregroundStyle(AppTheme.muted) } footer: {
            Text("Each entry shows up with an Undo button. Amounts stay out of it while balances are hidden or the app lock is on.").foregroundStyle(AppTheme.muted)
        }
    }

    // MARK: Own accounts

    @ViewBuilder private var ownAccounts: some View {
        let wallets = accounts.filter { account in
            !account.isPocket && !account.isArchived && [ParsedReceipt.Provider.gcash, .maya].contains { $0.isNamed(in: account.name) || $0.isNamed(in: account.logoName ?? "") }
        }
        if !wallets.isEmpty {
            Section {
                ForEach(wallets) { OwnAccountField(account: $0) }
            } header: { Text("My own accounts").foregroundStyle(AppTheme.muted) } footer: {
                Text("Your number, its last 4 digits, or your name as receipts print it. Separate several with commas. Money sent there is a transfer, not spending. This stays on your iPhone and is left out of backups.")
                    .foregroundStyle(AppTheme.muted)
            }
        }
    }
}

private struct OwnAccountField: View {
    let account: Account
    @State private var text: String
    init(account: Account) {
        self.account = account
        _text = State(initialValue: OwnAccounts().text(for: account))
    }

    var body: some View {
        AdaptiveRow { Text(account.name).accessibilityHidden(true) } trailing: {
            TextField("Number or name", text: $text).multilineTextAlignment(.trailing).monospacedDigit()
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
                .accessibilityLabel("My \(account.name) number or name").privacySensitive()
        }
        .onChange(of: text) { _, new in OwnAccounts().setText(new, for: account) }
    }
}

private struct CopyButton: View {
    let text: String
    @State private var copies = 0

    var body: some View {
        Button { Platform.copy(text); copies += 1 } label: {
            Label(text, systemImage: copies > 0 ? "checkmark" : "doc.on.doc").frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.success, trigger: copies)
        .accessibilityLabel(copies > 0 ? "Copied \(text)" : "Copy \(text)")
    }
}

/// Shows how a message would be logged. Saves nothing.
private struct MessageTester: View {
    @State private var text = ""
    @Environment(\.modelContext) private var context

    var body: some View {
        Section {
            TextField("Paste a Maya text or Landbank email", text: $text, axis: .vertical).lineLimit(3...8).autocorrectionDisabled()
            if !text.trimmed.isEmpty {
                result
                Button("Clear") { text = "" }
            }
        } header: { Text("Try a message").foregroundStyle(AppTheme.muted) } footer: { Text("Nothing is saved from here.").foregroundStyle(AppTheme.muted) }
    }

    @ViewBuilder private var result: some View {
        switch try? MessageIngestionProcessor(context: context).read(text) {
        case let .entry(entry): details(entry)
        case let .duplicate(row): Label("Already logged for \(row.date.formatted(.dateTime.month(.abbreviated).day()))", systemImage: "checkmark.circle").foregroundStyle(AppTheme.muted)
        case .ignored: Label("Not a finished payment, so it would be skipped", systemImage: "minus.circle").foregroundStyle(AppTheme.muted)
        case .unclear, nil: Label("Something is missing or doesn’t add up. Paste it into Brain dump to log it.", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
        }
    }

    @ViewBuilder private func details(_ entry: MessageIngestionProcessor.Entry) -> some View {
        row("Read as", kind(entry))
        row("From", entry.type == .income ? entry.name : entry.source?.name)
        row("To", entry.type == .transfer ? entry.destination?.name : entry.type == .income ? entry.source?.name : entry.name)
        AdaptiveRow { Text("Amount").foregroundStyle(AppTheme.muted) } trailing: { Text(Format.money(entry.amount)).monospacedDigit() }
        AdaptiveRow { Text("Fee").foregroundStyle(AppTheme.muted) } trailing: { Text(Format.money(entry.fee)).monospacedDigit() }
        row("Date", entry.date.formatted(date: .abbreviated, time: .shortened))
        row("Reference", entry.receipt.referenceNumber)
        if entry.countedTwice { Label("The same amount is also logged as income", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
    }

    private func kind(_ entry: MessageIngestionProcessor.Entry) -> String {
        let kind = switch entry.type {
        case .transfer: entry.receipt.cashIn == nil ? "Self-transfer" : "Cash-in"
        case .income: "Income"
        default: "Expense"
        }
        return "\(entry.receipt.provider.name), \(kind.lowercased())"
    }

    @ViewBuilder private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            AdaptiveRow { Text(label).foregroundStyle(AppTheme.muted) } trailing: { Text(value).monospacedDigit() }.textSelection(.enabled)
        }
    }
}

#Preview("Light") { PreviewContainer { NavigationStack { AutoLogSettingsView() } } }
#Preview("Dark") { PreviewContainer { NavigationStack { AutoLogSettingsView() } }.preferredColorScheme(.dark) }
#endif
