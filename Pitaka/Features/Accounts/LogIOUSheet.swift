import SwiftData
import SwiftUI

/// Logs money lent or borrowed, or corrects one.
struct LogIOUSheet: View {
    private let entry: DebtEntry?
    @State private var direction: DebtDirection
    @State private var name = ""
    @State private var contactIdentifier: String?
    @State private var amountText = ""
    @State private var reason = ""
    @State private var account: Account?
    @State private var date = Date.now
    @State private var hasDueDate = false
    @State private var dueDate = Date.now
    @State private var notes = ""
    @State private var failure: String?
    @State private var savedCount = 0
    @State private var isReady = false
    @State private var picksContact = false
    @State private var confirmsDiscard = false
    @FocusState private var isTyping: Bool
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(filter: #Predicate<DebtPerson> { !$0.isArchived }, sort: \DebtPerson.displayName) private var people: [DebtPerson]
    @Query private var transactions: [Transaction]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(direction: DebtDirection = .owedToMe) {
        entry = nil
        _direction = State(initialValue: direction)
    }
    init(editing entry: DebtEntry) {
        self.entry = entry
        _direction = State(initialValue: entry.direction)
    }

    private var amount: Decimal? { Format.parse(amountText).flatMap { $0 > 0 ? $0 : nil } }
    /// A share of a bill follows the bill's account and date.
    private var isShareOfBill: Bool { entry.map { DebtLedgerService(context: context).isShareOfBill($0) } ?? false }
    private var hasInput: Bool { entry == nil && (!name.trimmed.isEmpty || !amountText.isEmpty || !reason.trimmed.isEmpty) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    if entry == nil {
                        Picker("Type", selection: $direction) {
                            Text("They owe me").tag(DebtDirection.owedToMe)
                            Text("I owe them").tag(DebtDirection.iOwe)
                        }
                        .pickerStyle(.segmented).labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    personSection
                    Section {
                        NumberField(label: "Amount", unit: AppDefaults.baseCurrencyCode, text: $amountText, isTyping: $isTyping)
                        TextField("What for (optional)", text: $reason).focused($isTyping)
                    }
                    if !isShareOfBill { moneySection }
                    Section {
                        Toggle("Promised date", isOn: $hasDueDate.animation())
                        if hasDueDate { DatePicker("Pay back by", selection: $dueDate, displayedComponents: .date) }
                        TextField("Notes (optional)", text: $notes, axis: .vertical).focused($isTyping)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(entry == nil ? "Log an IOU" : "Edit IOU")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(hasInput)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasInput { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard what you typed?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(amount == nil || name.trimmed.isEmpty) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.success, trigger: savedCount)
        #if os(iOS)
        .background { ContactPicker(isPresented: $picksContact) { name = $0; contactIdentifier = $1 } }
        #endif
        .onAppear(perform: prepare)
    }

    private var personSection: some View {
        Section {
            TextField("Name", text: Binding(get: { name }, set: { name = $0; contactIdentifier = nil })).textContentType(.name).focused($isTyping)
            let others = people.filter { !DebtMatcher.isSame($0.displayName, name) }
            if entry == nil, !others.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(others) { person in ChoiceChip(title: person.displayName, isSelected: false) { name = person.displayName; isTyping = false } }
                    }
                }
                .scrollIndicators(.hidden)
            }
            #if os(iOS)
            Button("Choose from Contacts", systemImage: "person.crop.circle") { isTyping = false; picksContact = true }
            #endif
        } footer: {
            if !Platform.isMac { Text("CashSnap only sees the contact you choose.").foregroundStyle(AppTheme.muted) }
        }
    }

    private var moneySection: some View {
        Section {
            Picker(direction == .owedToMe ? "Lent from" : "Went into", selection: $account) {
                Text(direction == .owedToMe ? "Record only, already deducted" : "Record only, already added").tag(Account?.none)
                ForEach(choices) { Text($0.name).tag(Optional($0)) }
            }
            DatePicker("Date", selection: $date, in: ...max(.now, date), displayedComponents: .date)
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if account == nil {
                    Text("No balance changes. Use this for older debts your accounts already show.")
                } else if direction == .owedToMe {
                    Text("Comes out of this account, but doesn’t count as spending.")
                } else {
                    Text("Goes into this account, but doesn’t count as income.")
                }
                if direction == .owedToMe, let account, let amount, entry == nil, amount > account.balance {
                    Text("More than \(account.name) holds in CashSnap.").foregroundStyle(AppTheme.caution)
                }
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    private var choices: [Account] {
        let postable = accounts.postable
        return postable + (account.map { postable.contains($0) ? [] : [$0] } ?? [])
    }

    private func prepare() {
        guard !isReady else { return }
        isReady = true
        dueDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
        guard let entry else {
            account = AccountSuggestion.account(for: .loanGiven, categoryID: nil, history: transactions.sorted { $0.date > $1.date }, accounts: accounts)
            return
        }
        name = entry.person?.displayName ?? ""
        contactIdentifier = entry.person?.contactIdentifier
        amountText = Format.editable(entry.principalAmount)
        reason = entry.reason
        account = accounts.first { $0.id == entry.fundingAccountID }
        date = entry.dateLent
        hasDueDate = entry.promisedDueDate != nil
        dueDate = entry.promisedDueDate ?? dueDate
        notes = entry.notes ?? ""
    }

    private func save() {
        guard let amount else { return }
        do {
            try DebtLedgerService(context: context).save(DebtDraft(direction: direction, personName: name, contactIdentifier: contactIdentifier, amount: amount, reason: reason,
                                                                   date: date, dueDate: hasDueDate ? dueDate : nil, account: account, notes: notes), editing: entry)
            savedCount += 1
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) { ModesPreview { PreviewContainer { LogIOUSheet() } } }
#Preview("Largest text") { PreviewContainer { LogIOUSheet() }.dynamicTypeSize(.accessibility5) }
