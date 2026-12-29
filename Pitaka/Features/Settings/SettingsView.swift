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
    @AppStorage(NetWorth.countsOwedKey) private var countsOwed = false
    @State private var isSyncing = false
    private let method = DeviceAuthenticator.methodName

    var body: some View {
        GroupedList {
            Group {
                Section(muted: "Appearance") {
                    // Segments don't grow with the text size, so the largest sizes get rows.
                    if typeSize.isAccessibilitySize { AppearancePicker().pickerStyle(.inline).labelsHidden().labelStyle(.titleOnly) }
                    else { AppearancePicker().pickerStyle(.segmented).labelsHidden() }
                }
                privacySection
                DueReminderSection()
                netWorthSection
                pricesSection
                syncSection
                #if os(iOS)
                shortcutsSection
                #endif
                DataSection { dismiss() }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        #if os(iOS)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        #endif
        .sheet(isPresented: $isSyncing) { DeviceSyncView() }
    }

    private var privacySection: some View {
        Section {
            Toggle("Hide balances", isOn: Binding(get: { isPrivate }, set: { on in Task { await PrivacyMode.set(on) } }))
            // The switch only moves once the check passes.
            Toggle("Require \(method)", isOn: Binding(get: { lock.isEnabled }, set: { on in Task { await lock.setEnabled(on) } }))
                .disabled(lock.isAuthenticating)
        } header: { Text("Privacy").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let message = lock.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                Text("The \(method) check locks CashSnap whenever you leave it. Your \(Platform.isMac ? "Mac password" : "iPhone passcode") works as a backup.")
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    private var netWorthSection: some View {
        Section {
            Toggle("Count money owed to you", isOn: $countsOwed)
        } header: { Text("Net worth").foregroundStyle(AppTheme.muted) } footer: {
            Text("Safe to spend never counts it.").foregroundStyle(AppTheme.muted)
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

    private var syncSection: some View {
        Section {
            Button { isSyncing = true } label: { SyncStatusRow() }.rowButtonStyle().foregroundStyle(.primary)
        } header: { Text("Sync").foregroundStyle(AppTheme.muted) } footer: {
            Text("Goes straight from one device to the other over Wi-Fi. No account, no server.").foregroundStyle(AppTheme.muted)
        }
    }

    #if os(iOS)
    private var shortcutsSection: some View {
        Section {
            // The messages it reads are in pesos.
            if AppDefaults.baseCurrencyCode == "PHP" { NavigationLink("Automatic logging") { AutoLogSettingsView() } }
            ShortcutsLink().shortcutsLinkStyle(.automaticOutline).frame(maxWidth: .infinity)
        } header: { Text("Shortcuts").foregroundStyle(AppTheme.muted) } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("For one tap, add Quick log to Control Center or a Lock Screen corner.")
                Text("For Back Tap, make a shortcut with Log expense. Then in iPhone Settings, open Accessibility > Touch > Back Tap and choose it for Double Tap or Triple Tap.")
            }
            .foregroundStyle(AppTheme.muted)
        }
    }    #endif
}

#Preview("Light") { PreviewContainer { NavigationStack { SettingsView() } }.preferredColorScheme(.light) }
#Preview("Dark") { PreviewContainer { NavigationStack { SettingsView() } }.preferredColorScheme(.dark) }
