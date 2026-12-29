import SwiftData
import SwiftUI

/// One person's IOUs: what is left, what was paid and when.
struct PersonDebtDetailView: View {
    private enum Sheet: Identifiable {
        case repay(DebtEntry), edit(DebtEntry), remind(DebtEntry), person
        var id: String {
            switch self {
            case let .repay(entry): "repay-\(entry.id)"
            case let .edit(entry): "edit-\(entry.id)"
            case let .remind(entry): "remind-\(entry.id)"
            case .person: "person"
            }
        }
    }
    private enum Question {
        case forgive(DebtEntry), delete(DebtEntry), remove(DebtPayment)
    }

    let person: DebtPerson
    @Query private var accounts: [Account]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var question: Question?
    @State private var failure: String?
    @State private var closedCount = 0

    var body: some View {
        let entries = person.entries.sorted { ($0.dateLent, $0.createdAt) > ($1.dateLent, $1.createdAt) }
        GroupedList {
            Group {
                header
                ForEach(entries.filter { !$0.isSettled }) { section($0) }
                ForEach(entries.filter(\.isSettled)) { section($0) }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle(person.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                PrivacyButton()
                Button("Edit person", systemImage: "person.crop.circle") { sheet = .person }
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .repay(entry): RecordRepaymentSheet(entry: entry)
            case let .edit(entry): LogIOUSheet(editing: entry)
            case let .remind(entry): ReminderSheet(message: entry.reminder)
            case .person: PersonEditorSheet(person: person)
            }
        }
        .alert(questionTitle, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { question in
            switch question {
            case .forgive: Button("Write off") { answer(question) }
            case .delete, .remove: Button("Remove", role: .destructive) { answer(question) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(questionMessage($0)) }
        .alert("That didn’t work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {} message: { Text(failure ?? "") }
        .sensoryFeedback(.success, trigger: closedCount)
    }

    private var header: some View {
        Section {
            ForEach(DebtDirection.allCases) { direction in
                let left = person.remaining(direction)
                if left > 0 || direction == .owedToMe {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(direction == .owedToMe ? "Owes you" : "You owe").font(.subheadline).foregroundStyle(AppTheme.muted)
                        Text(Format.money(left)).font(.title.weight(.semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText()).privacyMasked(width: 140)
                    }
                    .padding(.vertical, Space.xs)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: One IOU

    private func section(_ entry: DebtEntry) -> some View {
        Section {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    AdaptiveRow {
                        Text(entry.title).font(.headline)
                        status(entry)
                    } trailing: {
                        Text(Format.money(entry.isSettled ? entry.principalAmount : entry.remainingAmount)).font(.headline).privacyMasked()
                        if !entry.isSettled, entry.paidAmount > 0 {
                            Text("of \(Format.money(entry.principalAmount))").font(.subheadline).foregroundStyle(AppTheme.muted).privacyMasked()
                        }
                    }
                    .monospacedDigit()
                    if !entry.isSettled, entry.paidAmount > 0 { RepaidBar(progress: entry.paidAmount / entry.principalAmount) }
                }
                .accessibilityElement(children: .combine)
                menu(entry)
            }
            timeline(entry)
            if !entry.isSettled {
                Button("Record payment", systemImage: "checkmark.circle") { sheet = .repay(entry) }
                if entry.direction == .owedToMe { Button("Send a reminder", systemImage: "square.and.arrow.up") { sheet = .remind(entry) } }
            }
        } footer: {
            if let notes = entry.notes { Text(notes).foregroundStyle(AppTheme.muted) }
        }
    }

    @ViewBuilder private func status(_ entry: DebtEntry) -> some View {
        Group {
            if entry.isForgiven {
                Label("Written off", systemImage: "xmark.circle").foregroundStyle(AppTheme.muted)
            } else if entry.isSettled {
                Label("Settled", systemImage: "checkmark.circle").foregroundStyle(AppTheme.gain)
            } else if let days = entry.daysOverdue() {
                Label(DebtText.overdue(days), systemImage: "clock").foregroundStyle(AppTheme.caution)
            } else if let due = entry.promisedDueDate {
                Text("Promised by \(DebtText.day(due))").foregroundStyle(AppTheme.muted)
            } else {
                Text("No date promised").foregroundStyle(AppTheme.muted)
            }
        }
        .labelStyle(.compact).font(.subheadline)
    }

    private func menu(_ entry: DebtEntry) -> some View {
        Menu {
            Button("Edit", systemImage: "pencil") { sheet = .edit(entry) }
            if entry.isForgiven {
                Button("Open again", systemImage: "arrow.uturn.backward") { attempt { try $0.setForgiven(false, entry) } }
            } else if !entry.isSettled {
                Button("Write off", systemImage: "xmark.circle") { question = .forgive(entry) }
            }
            Button("Remove", systemImage: "trash", role: .destructive) { question = .delete(entry) }
        } label: {
            // Sized here: around the menu, only the icon itself would answer a tap.
            Label("More for \(entry.title)", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                .frame(minWidth: CardMetrics.hitTarget, minHeight: CardMetrics.hitTarget, alignment: .topTrailing).contentShape(.rect)
        }
    }

    @ViewBuilder private func timeline(_ entry: DebtEntry) -> some View {
        let isOwed = entry.direction == .owedToMe
        line(isOwed ? "You lent" : "You borrowed", detail: [DebtText.day(entry.dateLent), place(entry.fundingAccountID, row: entry.sourceTransactionID)].joined(separator: ", "),
             symbol: isOwed ? "arrow.up.right" : "arrow.down.left", amount: entry.principalAmount)
        ForEach(entry.sortedPayments) { payment in
            line(isOwed ? "Paid you back" : "You paid back", detail: [DebtText.day(payment.date), place(payment.receivedAccountID, row: payment.transactionID), payment.note].compactMap { $0 }.joined(separator: ", "),
                 symbol: isOwed ? "arrow.down.left" : "arrow.up.right", amount: payment.amount)
                .swipeActions(edge: .trailing) { Button("Remove", systemImage: "trash") { question = .remove(payment) }.tint(.red) }
                .contextMenu { Button("Remove payment", systemImage: "trash", role: .destructive) { question = .remove(payment) } }
        }
    }

    private func line(_ title: String, detail: String, symbol: String, amount: Decimal) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
            AdaptiveRow {
                Text(title).font(.subheadline)
                Text(detail).font(.footnote).foregroundStyle(AppTheme.muted)
            } trailing: {
                Text(Format.money(amount)).font(.subheadline).privacyMasked()
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// The row knows the name of an account that was deleted.
    private func place(_ id: UUID?, row: UUID?) -> String {
        if let account = accounts.first(where: { $0.id == id }) { return account.name }
        let source = row.flatMap { row in try? context.fetch(FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == row })).first }
        return source?.accountLabel ?? "record only"
    }

    // MARK: Questions

    private var questionTitle: String {
        switch question {
        case .forgive: "Write this off?"
        case .remove: "Remove this payment?"
        case .delete, nil: "Remove this IOU?"
        }
    }

    private func questionMessage(_ question: Question) -> String {
        switch question {
        case .forgive: "It closes without a payment, so no account changes. You can open it again later."
        case let .remove(payment):
            if payment.transactionID == nil { "The amount is owed again. No account changes." }
            else if DebtLedgerService(context: context).keepsRow(of: payment) { "The amount is owed again. The money stays in your account and counts as income." }
            else { "The amount is owed again, and the account goes back to what it was." }
        case let .delete(entry):
            if !entry.payments.isEmpty { "Its payments need to be removed first." }
            else if entry.sourceTransactionID == nil { "It was only recorded, so no account changes. This can’t be undone." }
            else if sharesBill(entry) { "That part of the bill counts as your own spending instead. This can’t be undone." }
            else { "The entry behind it is removed too, and the account goes back to what it was. This can’t be undone." }
        }
    }

    private func sharesBill(_ entry: DebtEntry) -> Bool { DebtLedgerService(context: context).isShareOfBill(entry) }

    private func answer(_ question: Question) {
        attempt { service in
            switch question {
            case let .forgive(entry): try service.setForgiven(true, entry)
            case let .remove(payment): try service.delete(payment)
            case let .delete(entry): try service.delete(entry)
            }
        }
        if person.entries.isEmpty { dismiss() }
    }

    private func attempt(_ change: (DebtLedgerService) throws -> Void) {
        do {
            try change(DebtLedgerService(context: context))
            closedCount += 1
        } catch { failure = error.localizedDescription }
    }
}

/// The reminder, to change before you send it yourself.
private struct ReminderSheet: View {
    @State var message: String
    @State private var copiedCount = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section { TextField("Message", text: $message, axis: .vertical).lineLimit(4...12) } footer: {
                        Text("Change it however you like. Nothing is sent until you choose an app and send it.").foregroundStyle(AppTheme.muted)
                    }
                    Section {
                        ShareLink("Share", item: message)
                        Button(copiedCount > 0 ? "Copied" : "Copy", systemImage: copiedCount > 0 ? "checkmark" : "doc.on.doc") {
                            Platform.copy(message)
                            copiedCount += 1
                        }
                    }
                    .disabled(message.trimmed.isEmpty)
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheetSize()
        .presentationDetents([.medium, .large])
        .sensoryFeedback(.success, trigger: copiedCount)
    }
}

/// A person's name and the names their bank uses.
private struct PersonEditorSheet: View {
    let person: DebtPerson
    @State private var name = ""
    @State private var aliases = ""
    @State private var isSuggested = true
    @State private var failure: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Name", text: $name).textContentType(.name)
                    } footer: { if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) } }
                    Section {
                        TextField("JUAN DELA CRUZ", text: $aliases, axis: .vertical).textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .accessibilityLabel("Names in bank messages")
                    } header: { Text("Names in bank messages").foregroundStyle(AppTheme.muted) } footer: {
                        Text("When money arrives from one of these names, CashSnap offers to apply it here. Separate names with commas.").foregroundStyle(AppTheme.muted)
                    }
                    Section { Toggle("Suggest this person", isOn: $isSuggested) }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Edit person")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.trimmed.isEmpty) }
            }
        }
        .sheetSize()
        .presentationDetents([.medium, .large])
        .onAppear {
            name = person.displayName
            aliases = person.matchAliases.joined(separator: ", ")
            isSuggested = !person.isArchived
        }
    }

    private func save() {
        do {
            try DebtLedgerService(context: context).update(person, name: name, aliases: aliases.components(separatedBy: CharacterSet(charactersIn: ",;\n")), isSuggested: isSuggested)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

#Preview("Partly paid: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) {
    ModesPreview { PreviewContainer { NavigationStack { PersonPreview(index: 1) } } }
}
#Preview("Overdue: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 800)) {
    ModesPreview { PreviewContainer { NavigationStack { PersonPreview(index: 0) } } }
}
#Preview("Largest text") { PreviewContainer { NavigationStack { PersonPreview(index: 1) } }.dynamicTypeSize(.accessibility5) }

private struct PersonPreview: View {
    let index: Int
    @Query private var people: [DebtPerson]
    var body: some View {
        let shown = DebtSummary(people).people
        if shown.indices.contains(index) { PersonDebtDetailView(person: shown[index].person) }
    }
}
