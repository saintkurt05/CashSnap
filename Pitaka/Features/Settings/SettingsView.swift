import AppIntents
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(AppLock.self) private var lock
    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(PrivacyMode.storageKey) private var isPrivate = false
    private let method = DeviceAuthenticator.methodName

    var body: some View {
        List {
            Group {
                Section(muted: "Appearance") {
                    // Segments don't grow with the text size, so the largest sizes get rows.
                    if typeSize.isAccessibilitySize { AppearancePicker().pickerStyle(.inline).labelsHidden().labelStyle(.titleOnly) }
                    else { AppearancePicker().pickerStyle(.segmented).labelsHidden() }
                }
                privacySection
                pricesSection
                shortcutsSection
                DataSection { dismiss() }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private var privacySection: some View {
        Section {
            Toggle("Hide balances", isOn: $isPrivate)
            // The switch only moves once the check passes.
            Toggle("Require \(method)", isOn: Binding(get: { lock.isEnabled }, set: { on in Task { await lock.setEnabled(on) } }))
                .disabled(lock.isAuthenticating)
        } header: { Text("Privacy").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let message = lock.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                Text("The \(method) check locks Pitaka whenever you leave it. Your iPhone passcode works as a backup.")
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    private var pricesSection: some View {
        Section {
            MarketStatus()
            if let fx = market.fx, !fx.isSample { ValueRow("Rate published", fx.publishedAt.formatted(date: .abbreviated, time: .omitted)) }
            Button("Update now") { Task { await market.refresh(in: context) } }.disabled(market.isLoading)
        } header: { Text("Prices").foregroundStyle(AppTheme.muted) } footer: {
            Text("\(AppDefaults.cryptoEnabled ? "Coin prices come from CoinGecko. " : "")Exchange rates come from Frankfurter, with ExchangeRate-API as backup, and pause on weekends.").foregroundStyle(AppTheme.muted)
        }
    }

    private var shortcutsSection: some View {
        Section {
            ShortcutsLink().shortcutsLinkStyle(.automaticOutline).frame(maxWidth: .infinity)
        } header: { Text("Shortcuts").foregroundStyle(AppTheme.muted) } footer: {
            Text("Log an expense with Siri, the Action button or the Lock Screen.").foregroundStyle(AppTheme.muted)
        }
    }
}

#Preview("Light") { PreviewContainer { NavigationStack { SettingsView() } }.preferredColorScheme(.light) }
#Preview("Dark") { PreviewContainer { NavigationStack { SettingsView() } }.preferredColorScheme(.dark) }
