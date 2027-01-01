import SwiftData
import SwiftUI

/// Parks something you want to buy, or corrects one. Shows what buying it now would do while you type.
struct AddCoolOffSheet: View {
    private let item: CoolOffItem?
    private let onParked: () -> Void
    @State private var title: String
    @State private var priceText: String
    @State private var categoryID: String
    @State private var duration = CoolOffDurationOption.hours48
    @State private var note: String
    @State private var failure: String?
    @State private var isReady = false
    /// Not when correcting something already decided.
    @State private var showsImpact = true
    @State private var isSaved = false
    @State private var confirmsDiscard = false
    @FocusState private var isTyping: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let categories = AppDefaults.categories.filter { $0.kind == .expense }

    init(title: String = "", price: Decimal? = nil, categoryID: String? = nil, note: String = "", editing: CoolOffItem? = nil, onParked: @escaping () -> Void = {}) {
        item = editing
        self.onParked = onParked
        _title = State(initialValue: title)
        _priceText = State(initialValue: price.map(Format.editable) ?? "")
        let known = [categoryID, "shopping"].compactMap { $0 }.first { id in Self.categories.contains { $0.id == id } }
        _categoryID = State(initialValue: known ?? Self.categories.first?.id ?? "")
        _note = State(initialValue: note)
    }

    private var price: Decimal? { Format.parse(priceText).flatMap { $0 > 0 ? $0 : nil } }
    private var hasInput: Bool { item == nil && !isSaved && !(title + priceText + note).trimmed.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
                    Section {
                        // Wraps at the largest sizes, where one line shows only a word or two.
                        TextField("What is it?", text: $title, axis: typeSize.isAccessibilitySize ? .vertical : .horizontal).focused($isTyping)
                        NumberField(label: "Price", unit: AppDefaults.baseCurrencyCode, text: $priceText, isTyping: $isTyping)
                    }
                    if item == nil { pauseSection }
                    if let price, showsImpact { CoolOffImpactSection(price: price) }
                    Section {
                        Picker("Category", selection: $categoryID) {
                            // Also covers an item whose category was since removed from AppDefaults.
                            if !Self.categories.contains(where: { $0.id == categoryID }) { Text("Choose").tag(categoryID) }
                            ForEach(Self.categories) { Text($0.name).tag($0.id) }
                        }
                        TextField("Store or note (optional)", text: $note, axis: typeSize.isAccessibilitySize ? .vertical : .horizontal).focused($isTyping)
                    }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(item == nil ? "Pause an item" : "Edit item")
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
                ToolbarItem(placement: .confirmationAction) {
                    Button(item == nil ? "Pause" : "Save", action: save).disabled(price == nil || title.trimmed.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize()
        .sensoryFeedback(.selection, trigger: duration)
        .onAppear(perform: prepare)
        // By now the sheet is gone, so the caller can open another.
        .onDisappear { if isSaved, item == nil { onParked() } }
    }

    private var pauseSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Wait before deciding")
                // In a row, or two by two when large text leaves no room.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) { chips }
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: Space.s) { chips }
                }
            }
            .padding(.vertical, Space.xs)
        } footer: {
            TimelineView(.everyMinute) { _ in
                let end = Date.now.addingTimeInterval(TimeInterval(duration.rawValue * 3600))
                Text("Ready to decide \(CoolOffText.moment(end)).").foregroundStyle(AppTheme.muted)
            }
        }
    }

    private var chips: some View {
        ForEach(CoolOffDurationOption.allCases) { option in
            ChoiceChip(title: option.title, isSelected: duration == option) { duration = option }.accessibilityLabel(option.spokenTitle)
        }
    }

    private func prepare() {
        guard !isReady else { return }
        isReady = true
        guard let item, item.isInLedger else { return }
        title = item.title
        priceText = Format.editable(item.estimatedPricePHP)
        categoryID = item.categoryRaw
        note = item.sourceNote ?? ""
        showsImpact = item.status == .cooling
    }

    private func save() {
        guard let price, !isSaved else { return }
        let service = CoolOffVaultService(context: context, scheduler: CoolOffNotificationScheduler.shared)
        // A field that wraps also takes line breaks.
        let title = title.replacing("\n", with: " ").trimmed, note = note.replacing("\n", with: " ").trimmed
        let sourceNote = note.isEmpty ? nil : note
        do {
            if let item {
                guard item.isInLedger else { throw CoolOffError.changedMeanwhile }
                try service.update(item, title: title, price: price, categoryID: categoryID, sourceNote: sourceNote)
            } else {
                _ = try service.parkItem(title: title, price: price, categoryID: categoryID, sourceNote: sourceNote, duration: duration, now: .now)
            }
            isSaved = true
            Platform.playSuccess()
            AccessibilityNotification.Announcement(item == nil ? "Paused for \(duration.spokenTitle)" : "Saved").post()
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

extension CoolOffItem {
    /// False once it was deleted, here or by a sync. Its other properties must not be read then.
    var isInLedger: Bool { modelContext != nil && !isDeleted }
}

/// What buying something now would do. Only lists what is known.
struct CoolOffImpactSection: View {
    let price: Decimal
    @AppStorage(PaydaySchedule.storageKey) private var payday = AppDefaults.payday
    @AppStorage(SafeToSpendCalculator.bufferKey) private var buffer = ""
    @AppStorage(CoolOffHourlyRate.storageKey) private var hourlyRate = ""
    @Environment(MarketStore.self) private var market
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query private var transactions: [Transaction]
    @Query private var people: [DebtPerson]
    @Query private var goals: [SavingsGoal]

    var body: some View {
        // Even the days and hours would give away what you spend and earn.
        if isHidden {
            section { Text("Show balances to see what it would change.").foregroundStyle(AppTheme.muted) }
        } else {
            let safe = safe, impact = impact(safe), days = tenths(impact.runwayDays), hours = tenths(impact.workHours)
            // An empty ledger says nothing about what is safe.
            if !transactions.isEmpty || days != nil || hours != nil {
                section {
                    if !transactions.isEmpty { pace(impact, safe) }
                    if let days { row("Equals", "≈ \(days == 1 ? "1 day" : "\(Format.quantity(days)) days") of usual spending") }
                    if let hours { row("At your pay", "≈ \(hours == 1 ? "1 hour" : "\(Format.quantity(hours)) hours") of work") }
                }
                .animation(.smooth(duration: 0.3), value: impact)
            }
        }
    }

    private var safe: SafeToSpendSnapshot {
        SafeToSpendCalculator(payday: payday, buffer: DecimalStorage.decode(buffer), setAside: goals.setAsideTotal).snapshot(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
    }

    private func impact(_ safe: SafeToSpendSnapshot) -> CoolOffImpactSnapshot {
        CoolOffImpactCalculator(hourlyRate: DecimalStorage.decode(Optional(hourlyRate)))
            .impact(of: price, safeToSpend: safe, monthlySpending: Runway(transactions, spendable: safe.spendablePool)?.monthlySpending)
    }

    private func section(@ViewBuilder _ rows: () -> some View) -> some View {
        Section { rows() } header: { Text("If you buy it now").foregroundStyle(AppTheme.muted) }
    }

    @ViewBuilder private func pace(_ impact: CoolOffImpactSnapshot, _ safe: SafeToSpendSnapshot) -> some View {
        let before = Format.moneyWhole(impact.paceBefore), after = Format.moneyWhole(impact.paceAfter)
        if impact.paceBefore > 0 {
            if impact.paceDrop > 0 {
                row("Safe to spend", "\(before) → \(after) a day")
                    .accessibilityLabel("Safe to spend goes from \(before) to \(after) a day")
            } else {
                row("Safe to spend", "Stays at \(before) a day")
            }
        }
        if impact.shortfallAfter > 0 {
            let limit = safe.isPayday ? "before payday" : "up to \(safe.lastDay.formatted(.dateTime.month(.abbreviated).day()))"
            // Short by more than the price means it was short already.
            Label(impact.shortfallAfter >= impact.price ? "You’re already short \(limit)" : "\(Format.moneyShort(impact.shortfallAfter)) more than is safe \(limit)",
                  systemImage: "calendar").labelStyle(.compact).font(.subheadline).foregroundStyle(AppTheme.caution).monospacedDigit().rowSeparatorStartsHere()
        }
    }

    private func row(_ label: String, _ words: String) -> some View {
        let value = Text(words).foregroundStyle(AppTheme.ink).contentTransition(reducesMotion ? .opacity : .numericText())
        return Group {
            // `ValueRow` keeps a value on one line, and these are sentences.
            if typeSize.isAccessibilitySize { VStack(alignment: .leading, spacing: Space.xs) { Text(label); value }.monospacedDigit() }
            else { ValueRow(label) { value } }
        }
        .foregroundStyle(AppTheme.muted).accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(words.replacing("≈", with: "about"))")
    }

    /// To one decimal. Nil when that leaves nothing to say.
    private func tenths(_ value: Decimal?) -> Decimal? { value.map { $0.rounded(.plain, digits: 1) }.flatMap { $0 > 0 ? $0 : nil } }
}

/// Times, in the words all three screens share.
enum CoolOffText {
    /// "42 min left", "31h left", "6d 4h left". Rounded up, so a fresh 48-hour pause says 48.
    static func timeLeft(until end: Date, now: Date, isSpoken: Bool = false) -> String {
        func count(_ value: Int, _ short: String, _ long: String) -> String { isSpoken ? "\(value) \(long)\(value == 1 ? "" : "s")" : "\(value)\(short)" }
        let seconds = max(0, end.timeIntervalSince(now)), hours = Int((seconds / 3600).rounded(.up))
        if seconds < 3600 { return "\(count(max(1, Int((seconds / 60).rounded(.up))), " min", "minute")) left" }
        if hours <= 72 { return "\(count(hours, "h", "hour")) left" }
        let rest = hours % 24
        return "\(count(hours / 24, "d", "day"))\(rest > 0 ? " \(count(rest, "h", "hour"))" : "") left"
    }

    /// "today at 9:41 AM", "Thu, Dec 31 at 9:41 AM".
    static func moment(_ date: Date) -> String {
        let calendar = Calendar.current, time = date.formatted(date: .omitted, time: .shortened)
        let day = calendar.isDateInToday(date) ? "today" : calendar.isDateInTomorrow(date) ? "tomorrow" : calendar.isDateInYesterday(date) ? "yesterday"
            : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "\(day) at \(time)"
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 844)) { ModesPreview { PreviewContainer { AddCoolOffSheet(title: "Headphones", price: 4299) } } }
#Preview("Empty") { PreviewContainer(sampleActivity: false) { AddCoolOffSheet() } }
#Preview("Largest text") { PreviewContainer { AddCoolOffSheet(title: "Headphones", price: 4299) }.dynamicTypeSize(.accessibility5) }
