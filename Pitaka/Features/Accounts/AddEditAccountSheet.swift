import SwiftData
import SwiftUI

/// Which account the editor is open for. Its own id, because a deleted account must not be asked for one.
struct AccountEdit: Identifiable {
    let id = UUID()
    var account: Account?
}

/// Adds or edits an account or a pocket, and archives or deletes it.
struct AddEditAccountSheet: View {
    @State private var model: AccountEditorModel
    @State private var removal: AccountRemoval?
    @State private var pocket: AccountEdit?
    @State private var confirmsDiscard = false
    @State private var savedCount = 0
    @FocusState private var isTyping: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(account: Account? = nil) { _model = State(initialValue: AccountEditorModel(account)) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let message = model.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                    }
                    identity
                    if !model.isPocket { card }
                    money
                    if let account = model.existing {
                        if account.isContainer { pockets(of: account) }
                        lifecycle(of: account)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(model.hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if model.hasChanges { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!model.canSave) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.success, trigger: savedCount)
        .sheet(item: $pocket) { AddEditAccountSheet(account: $0.account) }
    }

    // MARK: Fields

    private var identity: some View {
        Section {
            TextField("Name", text: $model.draft.name).focused($isTyping)
            if !model.isPocket {
                Picker("Type", selection: $model.draft.kind) { ForEach(AccountKind.allCases) { Text($0.title).tag($0) } }
            }
        }
    }

    private var card: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    logoButton(nil)
                    ForEach(model.logos) { logoButton($0) }
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            }
            .scrollIndicators(.hidden)
            .listRowInsets(EdgeInsets())
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Logo choices")
            Picker("Card", selection: $model.draft.cardStyle) { ForEach(CardStyle.allCases) { Text($0.title).tag($0) } }
        } header: { Text("Logo and card").foregroundStyle(AppTheme.muted) }
        .sensoryFeedback(.selection, trigger: model.draft.logoName)
    }

    private func logoButton(_ logo: AccountLogo?) -> some View {
        let isSelected = model.draft.logoName == logo?.assetName
        return Button { model.select(logo) } label: {
            // The form's own font is already enlarged, past the cap inside AccountIcon.
            AccountIcon(logoName: logo?.assetName, symbolName: model.draft.kind.symbolName, side: 44).font(.body).selectionRing(isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(logo?.name ?? "No logo")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var money: some View {
        // Pockets decide for themselves.
        if model.existing?.isContainer != true {
            Section {
                Toggle("Count in safe to spend", isOn: $model.draft.isSpendable)
                if model.isNew { NumberField(label: "Balance today", unit: AppDefaults.baseCurrencyCode, text: $model.openingText, isTyping: $isTyping) }
            } footer: {
                if !model.isNew { Text("To correct the balance, use Reconcile balance on the card.").foregroundStyle(AppTheme.muted) }
            }
        }
    }

    private func pockets(of account: Account) -> some View {
        Section(muted: "Pockets") {
            ForEach(account.sortedPockets) { one in
                Button { pocket = AccountEdit(account: one) } label: {
                    HStack {
                        ValueRow(one.name) { Text(one.isArchived ? "Archived" : one.isSpendable ? "Spendable" : "Parked").foregroundStyle(AppTheme.muted) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .rowButtonStyle().foregroundStyle(.primary)
                .accessibilityHint("Edits this pocket")
            }
        }
    }

    // MARK: Archiving and deleting

    private func lifecycle(of account: Account) -> some View {
        Section {
            if account.isArchived { Button("Unarchive account") { setArchived(false, account) } } else { Button("Archive account") { setArchived(true, account) } }
            Button("Delete account", role: .destructive) {
                do { removal = try AccountRemoval(account, in: context) } catch { model.errorMessage = error.localizedDescription }
            }
            .confirmsRemoval(of: $removal) { dismiss() }
        } footer: {
            Text("Archiving hides an account from cards, pickers and totals. Its history stays, and you can bring it back anytime.").foregroundStyle(AppTheme.muted)
        }
    }

    private func setArchived(_ isArchived: Bool, _ account: Account) {
        let service = AccountLifecycleService(context: context)
        do {
            if isArchived { try service.archive(account) } else { try service.unarchive(account) }
            dismiss()
        } catch { model.errorMessage = error.localizedDescription }
    }

    private func save() {
        guard model.save(with: LedgerService(context: context)) else { return }
        savedCount += 1
        dismiss()
    }
}

#Preview("New: light and dark", traits: .fixedLayout(width: 780, height: 900)) {
    PreviewContainer {
        HStack(spacing: 0) { ForEach([ColorScheme.light, .dark], id: \.self) { AddEditAccountSheet().environment(\.colorScheme, $0) } }
    }
}
#Preview("Largest text") { PreviewContainer { AddEditAccountSheet() }.dynamicTypeSize(.accessibility5) }
