import SwiftData
import SwiftUI

/// Everything waiting out a pause, and what became of the rest.
struct CoolOffVaultView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case active = "Active", skipped = "Skipped", bought = "Bought"
        var id: String { rawValue }
    }
    /// Its own id, because a deleted item must not be asked for one.
    private struct Sheet: Identifiable {
        enum Kind { case add, edit(CoolOffItem), decide(CoolOffItem), hourlyPay }
        let id = UUID()
        let kind: Kind
    }

    /// Set by a tapped reminder, and cleared once taken, so tapping the same one again works.
    @Binding var opening: UUID?
    let onLogExpense: (CoolOffItem) -> Void
    let onMoveToSavings: (Decimal) -> Void

    @Query(sort: \CoolOffItem.unlockAt) private var stored: [CoolOffItem]
    @State private var filter = Filter.active
    @State private var sheet: Sheet?
    /// From a notification, until its sheet can open.
    @State private var requested: UUID?
    @State private var removal: CoolOffItem?
    @State private var failure: String?
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(opening: Binding<UUID?> = .constant(nil), onLogExpense: @escaping (CoolOffItem) -> Void, onMoveToSavings: @escaping (Decimal) -> Void) {
        _opening = opening
        self.onLogExpense = onLogExpense
        self.onMoveToSavings = onMoveToSavings
    }

    private var items: [CoolOffItem] { stored.filter(\.isInLedger) }

    var body: some View {
        // Reading the phase redraws the screen on return, so the time left is never old.
        let _ = scenePhase
        // Redraws once a minute, and only while on screen. The time itself is read fresh: the timeline's own is the last full minute.
        TimelineView(.everyMinute) { _ in list(now: .now) }
            .navigationTitle("Cool-off")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    PrivacyButton()
                    // A sheet on the Mac shows only the first of these, so there the rest sit in the list.
                    if !Platform.isMac {
                        Menu("More", systemImage: "ellipsis.circle") { Button("Hourly pay", systemImage: "clock") { show(.hourlyPay) } }
                        Button("Pause an item", systemImage: "plus") { show(.add) }
                    }
                }
            }
            .sheet(item: $sheet, onDismiss: openRequested) { sheet in
                switch sheet.kind {
                case .add: AddCoolOffSheet { filter = .active }
                case let .edit(item): AddCoolOffSheet(editing: item)
                case let .decide(item): CoolOffDecisionSheet(item: item, onLogExpense: onLogExpense, onMoveToSavings: onMoveToSavings)
                case .hourlyPay: HourlyPaySheet()
                }
            }
            .alert("Delete this item?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { item in
                Button("Delete", role: .destructive) { attempt(item) { try $0.delete($1) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(removalMessage($0)) }
            .alert("That didn’t work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {} message: { Text(failure ?? "") }
            .sensoryFeedback(.selection, trigger: filter)
            .onChange(of: opening, initial: true) {
                guard let id = opening else { return }
                (requested, opening) = (id, nil)
                openRequested()
            }
    }

    private func list(now: Date) -> some View {
        let items = items
        let waiting = items.filter { $0.status == .cooling }
        let ready = waiting.filter { $0.isReady(at: now) }
        return GroupedList {
            Group {
                if !items.isEmpty { hero(CoolOffImpactCalculator().stats(for: items, now: now)) }
                // Segments don't grow with the text size, so the largest sizes get a menu.
                if typeSize.isAccessibilitySize { picker.pickerStyle(.menu).labelsHidden() }
                else { picker.pickerStyle(.segmented).labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden) }
                switch filter {
                case .active: active(ready: ready, cooling: waiting.filter { !$0.isReady(at: now) }, now: now)
                case .skipped: history(.skipped, items)
                case .bought: history(.bought, items)
                }
            }
            .themedRows()
        }
        .themedScreen()
        .animation(reducesMotion ? nil : .smooth(duration: 0.35), value: ready.map(\.persistentModelID))
    }

    private var picker: some View { Picker("Show", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } } }

    private func hero(_ stats: CoolOffStats) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(Format.money(stats.totalSavedAllTimePHP)).font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).contentTransition(reducesMotion ? .opacity : .numericText())
                    .animation(.smooth(duration: 0.4), value: stats.totalSavedAllTimePHP)
                    .privacyMasked(width: 180)
                Text("kept by pausing")
                if stats.skippedCount == 0 {
                    Text("Skip something and its price adds up here.").font(.subheadline).foregroundStyle(AppTheme.muted)
                } else if stats.totalSavedThisMonthPHP == 0 {
                    Text("None of it this month").font(.subheadline).foregroundStyle(AppTheme.muted)
                } else {
                    // The amount ends the line, so its bar has nothing to run into. Large text gets a line for each.
                    let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(spacing: Space.xs))
                    line {
                        Text("This month:")
                        Text(Format.money(stats.totalSavedThisMonthPHP)).monospacedDigit().lineLimit(1).fixedSize().privacyMasked()
                    }
                    .font(.subheadline).foregroundStyle(AppTheme.muted)
                }
            }
            .padding(.vertical, Space.s)
            .accessibilityElement(children: .combine)
            if Platform.isMac {
                HStack {
                    Button("Pause an item…", systemImage: "plus") { show(.add) }
                    Button("Hourly pay…", systemImage: "clock") { show(.hourlyPay) }
                }
            }
        }
    }

    // MARK: Active

    @ViewBuilder private func active(ready: [CoolOffItem], cooling: [CoolOffItem], now: Date) -> some View {
        if ready.isEmpty, cooling.isEmpty {
            ContentUnavailableView {
                Label("Nothing paused", systemImage: "hourglass")
            } description: {
                Text("Tempted to buy something? Pause it here and decide in a day or two.").foregroundStyle(AppTheme.muted)
            } actions: {
                Button { show(.add) } label: { Text("Pause an item").frame(minHeight: 30) }
                    .buttonStyle(.borderedProminent).tint(AppTheme.action).buttonBorderShape(.capsule)
            }
            .listRowBackground(Color.clear)
        }
        if !ready.isEmpty {
            Section(muted: "Ready to decide") {
                ForEach(ready) { item in
                    ItemRow(item: item) {
                        Text("Paused \(DebtText.day(item.createdAt))").font(.subheadline).foregroundStyle(AppTheme.muted)
                    } below: { decisionButtons(item) }
                        .modifier(ItemActions(edit: { show(.edit(item)) }, delete: { removal = item }))
                }
            }
        }
        if !cooling.isEmpty {
            Section(muted: "Cooling off") {
                ForEach(cooling) { item in
                    Button { show(.decide(item)) } label: {
                        ItemRow(item: item) { EmptyView() } below: { CoolOffTimeLeft(start: item.createdAt, end: item.unlockAt, now: now) }.contentShape(.rect)
                    }
                    .rowButtonStyle().foregroundStyle(AppTheme.ink)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(sentence(item, CoolOffText.timeLeft(until: item.unlockAt, now: now, isSpoken: true)))
                    .accessibilityHint("Opens your choices")
                    .accessibilityAddTraits(.isButton)
                    .modifier(ItemActions(edit: { show(.edit(item)) }, delete: { removal = item }))
                }
            }
        }
    }

    private func decisionButtons(_ item: CoolOffItem) -> some View {
        // Side by side, or stacked when large text leaves no room. A 30 point label makes a 44 point button.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) { buttons(item) }
            VStack(alignment: .leading, spacing: Space.s) { buttons(item) }
        }
        .buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
    }

    @ViewBuilder private func buttons(_ item: CoolOffItem) -> some View {
        Button { attempt(item) { try $0.skipAndKeep($1) } } label: { Text("Skip & keep").frame(minHeight: 30) }
            .buttonStyle(.borderedProminent).tint(AppTheme.action)
            .accessibilityLabel("Skip \(item.title) and keep the money").accessibilityInputLabels(["Skip and keep", "Skip"])
        Button { show(.decide(item)) } label: { Text("Review").frame(minHeight: 30) }
            .buttonStyle(.bordered)
            .accessibilityLabel("Review \(item.title)")
    }

    // MARK: History

    @ViewBuilder private func history(_ status: CoolOffStatus, _ items: [CoolOffItem]) -> some View {
        let decided = items.filter { $0.status == status }.sorted { ($0.decidedAt ?? $0.createdAt) > ($1.decidedAt ?? $1.createdAt) }
        if decided.isEmpty {
            ContentUnavailableView {
                Label(status == .skipped ? "Nothing skipped yet" : "Nothing bought yet", systemImage: "tray")
            } description: {
                Text(status == .skipped ? "What you decide against is listed here, with the money you kept."
                     : "What you still want after the pause is listed here once you log the expense.").foregroundStyle(AppTheme.muted)
            }
            .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(decided) { item in
                    let day = DebtText.day(item.decidedAt ?? item.createdAt)
                    Button { show(.edit(item)) } label: {
                        ItemRow(item: item, isQuiet: true) {
                            Text([day, item.sourceNote].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(AppTheme.muted)
                        } below: { EmptyView() }.contentShape(.rect)
                    }
                    .rowButtonStyle().foregroundStyle(AppTheme.ink)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(sentence(item, "\(status == .skipped ? "skipped" : "bought") \(day)"))
                    .accessibilityHint("Edits this item")
                    .accessibilityAddTraits(.isButton)
                    .modifier(ItemActions(edit: { show(.edit(item)) }, delete: { removal = item }))
                }
            } footer: {
                if status == .bought { Text("The prices you paused. What you paid is in Activity.").foregroundStyle(AppTheme.muted) }
            }
        }
    }

    // MARK: Actions

    private func sentence(_ item: CoolOffItem, _ rest: String) -> String {
        [item.title, isHidden ? "amount hidden" : Format.money(item.estimatedPricePHP), rest].joined(separator: ", ")
    }

    private func show(_ kind: Sheet.Kind) { sheet = Sheet(kind: kind) }

    /// Waits for an open sheet, so nothing half typed is lost.
    private func openRequested() {
        guard sheet == nil, let id = requested else { return }
        requested = nil
        guard let item = items.first(where: { $0.id == id }), item.status == .cooling else { return }
        filter = .active
        show(.decide(item))
    }

    private func removalMessage(_ item: CoolOffItem) -> String {
        guard item.isInLedger else { return "It’s already gone." }
        return switch item.status {
        case .cooling: "“\(item.title)” leaves the vault, and you won’t be reminded. This can’t be undone."
        case .skipped: "“\(item.title)” leaves the vault, and its price no longer counts in what you kept. This can’t be undone."
        case .bought: "“\(item.title)” leaves the vault. Its expense stays in Activity. This can’t be undone."
        }
    }

    private func attempt(_ item: CoolOffItem, _ change: (CoolOffVaultService, CoolOffItem) throws -> Void) {
        // Already removed by a sync: nothing left to do.
        guard item.isInLedger else { return }
        do {
            try withAnimation(reducesMotion ? nil : .smooth(duration: 0.35)) {
                try change(CoolOffVaultService(context: context, scheduler: CoolOffNotificationScheduler.shared), item)
            }
            Platform.playSuccess()
        } catch { failure = error.localizedDescription }
    }
}

/// Icon, name and price, with room for more under the name and under the whole line.
private struct ItemRow<Detail: View, Below: View>: View {
    let item: CoolOffItem
    var isQuiet = false
    @ViewBuilder var detail: Detail
    @ViewBuilder var below: Below
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Can be asked to redraw once more on its way out.
        if item.isInLedger {
            HStack(alignment: .top, spacing: Space.m) {
                if !typeSize.isAccessibilitySize { IconTile(symbolName: Category.find(item.categoryRaw)?.symbolName ?? "bag") }
                VStack(alignment: .leading, spacing: Space.s) {
                    AdaptiveRow {
                        Text(item.title)
                        detail
                    } trailing: {
                        Text(Format.money(item.estimatedPricePHP)).foregroundStyle(isQuiet ? AppTheme.muted : AppTheme.ink).privacyMasked()
                    }
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                    below
                }
                .rowSeparatorStartsHere()
            }
        }
    }
}

/// Edit and delete, by swipe or by holding the row. No destructive role: the list would drop the row before you confirm.
private struct ItemActions: ViewModifier {
    let edit: () -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button("Delete", systemImage: "trash", action: delete).tint(.red)
                Button("Edit", systemImage: "pencil", action: edit).tint(AppTheme.action)
            }
            .contextMenu {
                Button("Edit", systemImage: "pencil", action: edit)
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            }
    }
}

/// Sets or clears your pay per hour, which shows a price as hours of work.
private struct HourlyPaySheet: View {
    @AppStorage(CoolOffHourlyRate.storageKey) private var stored = ""
    @State private var text = ""
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    private var rate: Decimal? { Format.parse(text).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        // A saved amount, so it hides like a balance.
                        if isHidden, !stored.isEmpty { ValueRow("Pay per hour") { Text(text).privacyMasked() } }
                        else { NumberField(label: "Pay per hour", unit: AppDefaults.baseCurrencyCode, prompt: "Not set", text: $text, isTyping: $isTyping) }
                    } footer: {
                        Text("Shows a price as hours of work. It stays on this \(Platform.deviceKind): never synced, backed up or exported.").foregroundStyle(AppTheme.muted)
                    }
                    if !stored.isEmpty { Section { Button("Clear hourly pay") { stored = ""; dismiss() } } }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle("Hourly pay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let rate else { return }
                        stored = DecimalStorage.encode(rate)
                        dismiss()
                    }
                    .disabled(rate == nil)
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { isTyping = false } }
            }
        }
        .sheetSize(height: 320)
        .presentationDetents([.medium, .large])
        .onAppear { if let rate = DecimalStorage.decode(Optional(stored)) { text = Format.editable(rate) } }
    }
}

#Preview("Light") { VaultPreview() }
#Preview("Dark") { VaultPreview().preferredColorScheme(.dark) }
#Preview("Privacy on") { VaultPreview().environment(\.isPrivacyModeEnabled, true) }
#Preview("Empty") { VaultPreview(isEmpty: true) }
#Preview("Largest text") { VaultPreview().dynamicTypeSize(.accessibility5) }

private struct VaultPreview: View {
    var isEmpty = false

    var body: some View { PreviewContainer { Seeded(isEmpty: isEmpty) } }

    private struct Seeded: View {
        let isEmpty: Bool
        @Environment(\.modelContext) private var context

        var body: some View {
            NavigationStack { CoolOffVaultView(onLogExpense: { _ in }, onMoveToSavings: { _ in }) }
                .onAppear {
                    guard !isEmpty else { return }
                    @MainActor func add(_ title: String, _ price: Decimal, hoursAgo: Double, _ duration: CoolOffDurationOption = .hours48) -> CoolOffItem {
                        let item = CoolOffItem(title: title, estimatedPricePHP: price, duration: duration, now: .now.addingTimeInterval(-hoursAgo * 3600))
                        context.insert(item)
                        return item
                    }
                    _ = add("Wireless headphones", 4299, hoursAgo: 50)
                    _ = add("Running shoes", 5495, hoursAgo: 17)
                    _ = add("Desk lamp", 1250, hoursAgo: 20, .days7)
                    add("Mechanical keyboard", 6990, hoursAgo: 90).skip()
                    add("Rain jacket", 2490, hoursAgo: 120).markBought(by: UUID())
                }
        }
    }
}
