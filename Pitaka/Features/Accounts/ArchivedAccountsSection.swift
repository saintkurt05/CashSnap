import SwiftData
import SwiftUI

/// A quiet link at the end of Accounts that unfolds the archived ones. Takes no room when there are none.
struct ArchivedAccountsSection: View {
    @Query(filter: #Predicate<Account> { $0.isArchived }, sort: \Account.name) private var accounts: [Account]
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false
    @State private var activity: Account?
    @State private var edit: AccountEdit?
    @State private var removal: AccountRemoval?
    @State private var errorMessage: String?

    var body: some View {
        if !accounts.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Button { withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { isOpen.toggle() } } label: {
                    HStack(spacing: Space.s) {
                        Text("Archived accounts (\(accounts.count.formatted()))")
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).rotationEffect(.degrees(isOpen ? 90 : 0)).accessibilityHidden(true)
                    }
                    .font(.subheadline).foregroundStyle(AppTheme.muted)
                    .frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                if isOpen {
                    VStack(spacing: Space.m) {
                        ForEach(accounts) { account in
                            row(account)
                            if account.id != accounts.last?.id { Divider() }
                        }
                        if let errorMessage { Label(errorMessage, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(AppTheme.caution) }
                    }
                    .padding(Space.l).themedCard().transition(.opacity)
                }
            }
            .padding(.horizontal, Space.l)
            .navigationDestination(item: $activity) { AccountDetailView(account: $0) }
            .sheet(item: $edit) { AddEditAccountSheet(account: $0.account) }
            .confirmsRemoval(of: $removal)
        }
    }

    private func row(_ account: Account) -> some View {
        AdaptiveRow {
            Button { activity = account } label: {
                HStack(spacing: Space.m) {
                    AccountIcon(logoName: account.displayLogoName, symbolName: account.kind.symbolName)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.parent.map { "\($0.name), \(account.name)" } ?? account.name)
                        Text(Format.money(account.balance)).font(.subheadline).monospacedDigit().foregroundStyle(AppTheme.muted).privacyMasked()
                    }
                }
                .frame(minHeight: CardMetrics.hitTarget).contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Centers the button on the name and balance, not on the first line.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows its activity")
        } trailing: {
            Button("Unarchive") { unarchive(account) }
                .buttonStyle(.borderless).font(.subheadline.weight(.semibold))
                .frame(minHeight: CardMetrics.hitTarget).contentShape(.rect)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] }
                .accessibilityLabel("Unarchive \(account.name)")
        }
        .contentShape(.rect)
        .contextMenu {
            Button("Unarchive", systemImage: "tray.and.arrow.up") { unarchive(account) }
            Button("Edit account", systemImage: "pencil") { edit = AccountEdit(account: account) }
            Button("Delete account", systemImage: "trash", role: .destructive) {
                do { removal = try AccountRemoval(account, in: context) } catch { errorMessage = error.localizedDescription }
            }
        }
    }

    private func unarchive(_ account: Account) {
        do {
            try withAnimation(reduceMotion ? nil : .smooth) { try AccountLifecycleService(context: context).unarchive(account) }
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }
}
