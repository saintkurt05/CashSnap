import SwiftData
import SwiftUI

/// Type or dictate several entries at once, check what was read, save them together.
struct BrainDumpView: View {
    @Bindable var model: BrainDumpModel
    let finish: () -> Void
    @State private var editing: ExpenseDraft?
    @State private var readCount = 0
    @State private var savedCount = 0
    @FocusState private var isWriting: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.stage == .review { review } else { writing }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { mainButton }
        .background(AppTheme.canvas)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.stage)
        .sensoryFeedback(.success, trigger: savedCount)
        .sensoryFeedback(.impact(weight: .light), trigger: model.stage == .review) { _, isReview in isReview }
        .sensoryFeedback(.warning, trigger: model.message) { _, new in new != nil }
        .onChange(of: model.message) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
        .onChange(of: model.stage) { _, new in
            guard new == .review else { return }
            let read = model.drafts.count == 1 ? "Read 1 entry" : "Read \(model.drafts.count) entries"
            AccessibilityNotification.Announcement(model.unparsed.isEmpty ? read : "\(read). Some text couldn’t be read.").post()
        }
        // Tied to the view, so closing the sheet stops the reading.
        .task(id: readCount) { if readCount > 0 { await model.read() } else { await model.readIfWaiting() } }
        .sheet(item: $editing) { DraftEditor(draft: $0, model: model) }
    }

    // MARK: Writing

    private var writing: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                TextField("300 grab, 200 lunch gcash, 60 snack cash", text: $model.text, axis: .vertical)
                    .font(.body).lineLimit(5...14).focused($isWriting).disabled(model.stage == .reading)
                    .padding(Space.l).themedCard()
                    .contentShape(.rect).onTapGesture { isWriting = true }
                    .accessibilityLabel("Entries")
                if let message = model.message {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                } else {
                    Text("Type, dictate or paste a bank alert. Nothing is saved until you check it.").foregroundStyle(AppTheme.muted)
                }
            }
            .font(.footnote).padding(Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { isWriting = model.stage == .writing && model.text.isEmpty }
    }

    // MARK: Review

    private var review: some View {
        List {
            Group {
                Section {
                    ForEach(model.drafts) { draft in
                        Button { editing = draft } label: { DraftRow(draft: draft, problem: model.problem(draft), warning: model.warning(draft)) }
                            .buttonStyle(.plain)
                            .swipeActions { Button("Remove", systemImage: "trash", role: .destructive) { withAnimation { model.remove(draft) } } }
                    }
                } footer: {
                    if let message = model.message { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    else if model.spent > 0 { Text("\(Format.money(model.spent)) spent in all. Tap an entry to change it.").monospacedDigit().foregroundStyle(AppTheme.muted) }
                    else { Text("Tap an entry to change it.").foregroundStyle(AppTheme.muted) }
                }
                if !model.unparsed.isEmpty {
                    Section { ForEach(Array(model.unparsed.enumerated()), id: \.offset) { Text($0.element) } } header: { Text("Couldn’t read").foregroundStyle(AppTheme.muted) } footer: {
                        Text("These stay here after you save the rest.").foregroundStyle(AppTheme.muted)
                    }
                }
                Section { Button("Edit text", systemImage: "pencil") { model.backToText() } } footer: { Text("Parsed locally").foregroundStyle(AppTheme.muted) }
            }
            .themedRows()
        }
        .themedScreen()
    }

    // MARK: Main button

    private var mainButton: some View {
        let isReview = model.stage == .review, isReady = isReview ? model.canSave : model.canRead
        return Button { if isReview { save() } else { readCount += 1 } } label: {
            HStack(spacing: Space.s) {
                if model.stage == .reading { ProgressView() }
                Text(title).fontWeight(.semibold)
            }
            .foregroundStyle(isReady ? AppTheme.onAction : AppTheme.muted)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(isReady ? AppTheme.action : AppTheme.fill, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(PressedStyle())
        .disabled(!isReady)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        .background(AppTheme.canvas)
    }

    private var title: String {
        switch model.stage {
        case .writing: "Parse"
        case .reading: "Reading"
        case .review: model.canSave ? "Save \(model.drafts.count == 1 ? "1 entry" : "\(model.drafts.count) entries")" : "Fix the marked entries"
        }
    }

    private func save() {
        let count = model.drafts.count
        let isDone = model.save(with: LedgerService(context: context))
        guard isDone || model.stage == .writing else { return }
        savedCount += 1
        guard isDone else { return }
        AccessibilityNotification.Announcement(count == 1 ? "Saved" : "Saved \(count) entries").post()
        finish()
    }
}

/// One entry as it will be saved, with anything doubtful in words.
private struct DraftRow: View {
    let draft: ExpenseDraft
    let problem: String?
    let warning: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.m))
        layout {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol).foregroundStyle(AppTheme.muted).frame(width: 28, height: 24).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.title.isEmpty ? category?.name ?? "Transfer" : draft.title)
                Text(details).font(.footnote).foregroundStyle(AppTheme.muted)
                if let text = problem ?? warning {
                    // Not a Label: a list gives its icon a wide column.
                    HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        Text(text)
                    }
                    .font(.footnote).foregroundStyle(AppTheme.caution)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: Space.s) }
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                Text((draft.type == "income" ? "+" : "") + Format.money(draft.amount)).fontWeight(.semibold)
                    .foregroundStyle(draft.type == "income" ? AnyShapeStyle(AppTheme.gain) : AnyShapeStyle(.primary))
                if let fee = draft.fee, fee > 0, draft.type != "income" { Text("\(Format.money(fee)) fee").font(.footnote).foregroundStyle(AppTheme.muted) }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(minHeight: 44).contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this entry for changes")
    }

    private var category: Category? { Category.find(draft.suggestedCategory) }
    private var symbol: String { draft.type == "transfer" ? "arrow.left.arrow.right" : category?.symbolName ?? "ellipsis.circle" }
    private var details: String {
        let place = draft.type == "transfer" ? "\(draft.suggestedAccountName ?? "?") to \(draft.suggestedDestinationName ?? "?")" : draft.suggestedAccountName
        let day = draft.date.flatMap { Calendar.current.isDateInToday($0) ? nil : $0.formatted(.dateTime.month(.abbreviated).day()) }
        return [draft.type == "transfer" ? nil : category?.name, place, day].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Every part of one entry.
private struct DraftEditor: View {
    @State private var draft: ExpenseDraft
    @State private var amount: String
    @State private var fee: String
    let model: BrainDumpModel
    @Environment(\.dismiss) private var dismiss

    init(draft: ExpenseDraft, model: BrainDumpModel) {
        _draft = State(initialValue: draft)
        _amount = State(initialValue: Format.editable(draft.amount))
        _fee = State(initialValue: draft.fee.map(Format.editable) ?? "")
        self.model = model
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Picker("Type", selection: $draft.type) { Text("Expense").tag("expense"); Text("Income").tag("income"); Text("Transfer").tag("transfer") }
                            .pickerStyle(.segmented).labelsHidden()
                        LabeledContent("Amount") { number("0", $amount) }
                        if draft.type != "income" { LabeledContent("Fee") { number("None", $fee) } }
                        LabeledContent("Name") { TextField("Optional", text: $draft.title).multilineTextAlignment(.trailing) }
                    } footer: {
                        if edited == nil { Text("Use numbers only, like 1250.50").foregroundStyle(AppTheme.caution) }
                    }
                    Section {
                        if draft.type != "transfer" {
                            Picker("Category", selection: $draft.suggestedCategory) { ForEach(categories) { Text($0.name).tag($0.id) } }
                        }
                        account(draft.type == "income" ? "Goes to" : draft.type == "transfer" ? "From" : "Paid from", $draft.suggestedAccountName)
                        if draft.type == "transfer" { account("To", $draft.suggestedDestinationName) }
                        DatePicker("Date", selection: Binding(get: { draft.date ?? .now }, set: { draft.date = $0 }), in: ...Date.now, displayedComponents: .date)
                        if let reference = draft.referenceNumber { LabeledContent("Reference", value: reference).monospacedDigit() }
                    }
                    Section { Button("Remove entry", role: .destructive) { model.remove(draft); dismiss() } }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Entry").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if let edited { model.update(edited); dismiss() } }.disabled(edited == nil)
                }
            }
            .onChange(of: draft.type) {
                if !categories.contains(where: { $0.id == draft.suggestedCategory }) { draft.suggestedCategory = categories.last?.id ?? "" }
            }
        }
        .sheetSize()
    }

    /// Nil while a number can't be read.
    private var edited: ExpenseDraft? {
        guard let value = Format.parse(amount), value > 0, let cost = fee.trimmed.isEmpty ? 0 : Format.parse(fee), cost >= 0 else { return nil }
        var result = draft
        result.amount = value
        result.fee = cost > 0 ? cost : nil
        return result
    }

    private var categories: [Category] { AppDefaults.categories.filter { $0.kind == (draft.type == "income" ? .income : .expense) } }

    private func number(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
    }

    private func account(_ label: String, _ selection: Binding<String?>) -> some View {
        Picker(label, selection: selection) {
            if selection.wrappedValue == nil { Text("Choose").tag(String?.none) }
            ForEach(model.accountNames, id: \.self) { Text($0).tag(Optional($0)) }
        }
    }
}

#Preview("Brain dump") { PreviewContainer { NavigationStack { BrainDumpView(model: BrainDumpModel(model: nil)) {} } } }
