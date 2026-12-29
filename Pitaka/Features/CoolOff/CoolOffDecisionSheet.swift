import SwiftData
import SwiftUI

/// One parked item and its three ways out: skip it, wait more, or log it as an expense.
struct CoolOffDecisionSheet: View {
    private enum Next { case logExpense, moveToSavings(Decimal) }

    private let item: CoolOffItem
    private let onLogExpense: (CoolOffItem) -> Void
    private let onMoveToSavings: (Decimal) -> Void
    /// Empty as soon as the item is deleted, which is what closes this sheet.
    @Query private var found: [CoolOffItem]
    /// The price it was skipped at. Set once that is saved.
    @State private var kept: Decimal?
    @State private var next: Next?
    @State private var failure: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(item: CoolOffItem, onLogExpense: @escaping (CoolOffItem) -> Void, onMoveToSavings: @escaping (Decimal) -> Void) {
        self.item = item
        self.onLogExpense = onLogExpense
        self.onMoveToSavings = onMoveToSavings
        // The one id that is safe to ask of a deleted item.
        let id = item.persistentModelID
        _found = Query(filter: #Predicate<CoolOffItem> { $0.persistentModelID == id })
    }

    private var current: CoolOffItem? { found.first.flatMap { $0.isInLedger ? $0 : nil } }

    var body: some View {
        NavigationStack {
            GroupedList {
                Group {
                    if let kept { skipped(kept) } else if let current { if current.status == .cooling { choices(current) } else { decided(current) } }
                }
                .themedRows()
            }
            .themedScreen()
            .navigationTitle(kept == nil ? "Decide" : "Skipped")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { if kept == nil { Button("Close") { dismiss() } } }
                ToolbarItem(placement: .topBarTrailing) { PrivacyButton() }
            }
        }
        .sheetSize()
        .onChange(of: current == nil, initial: true) { _, isGone in if isGone, kept == nil { dismiss() } }
        // By now the sheet is gone, so the caller can open another.
        .onDisappear {
            switch next {
            case .logExpense: if item.isInLedger { onLogExpense(item) }
            case let .moveToSavings(amount): onMoveToSavings(amount)
            case nil: break
            }
        }
    }

    // MARK: Deciding

    @ViewBuilder private func choices(_ item: CoolOffItem) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(item.title).font(.headline)
                Text(Format.money(item.estimatedPricePHP)).font(.title.weight(.semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).privacyMasked(width: 140)
                Text(["Paused \(CoolOffText.moment(item.createdAt))", item.sourceNote].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(AppTheme.muted)
            }
            .padding(.vertical, Space.xs)
            .accessibilityElement(children: .combine)
            TimelineView(.everyMinute) { _ in CoolOffTimeLeft(start: item.createdAt, end: item.unlockAt, now: .now) }
        }
        CoolOffImpactSection(price: item.estimatedPricePHP)
        Section {
            VStack(spacing: Space.m) {
                if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution).frame(maxWidth: .infinity, alignment: .leading) }
                Button { skip(item) } label: { wide(isHidden ? "Skip and keep the money" : "Skip and keep \(Format.moneyShort(item.estimatedPricePHP))") }
                    .buttonStyle(.borderedProminent).tint(AppTheme.action).keyboardShortcut(.defaultAction)
                Button { wait(item) } label: { wide("Wait another 24h") }.buttonStyle(.bordered).accessibilityLabel("Wait another 24 hours")
                Button { next = .logExpense; dismiss() } label: { wide("Still want it: log expense") }.buttonStyle(.bordered)
            }
            .buttonRow()
        }
    }

    /// With the style's own padding, comfortably past 44 points.
    private func wide(_ title: String) -> some View {
        Text(title).font(.body.weight(.semibold)).monospacedDigit().multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 36)
    }

    private func skip(_ item: CoolOffItem) {
        attempt {
            let price = item.estimatedPricePHP
            try $0.skipAndKeep(item)
            withAnimation(reducesMotion ? nil : .smooth(duration: 0.35)) { kept = price }
            AccessibilityNotification.Announcement("Skipped").post()
        }
    }

    private func wait(_ item: CoolOffItem) {
        attempt {
            try $0.extendCooldown(item)
            AccessibilityNotification.Announcement("Waiting another 24 hours").post()
            dismiss()
        }
    }

    private func attempt(_ change: (CoolOffVaultService) throws -> Void) {
        do {
            guard item.isInLedger else { throw CoolOffError.changedMeanwhile }
            try change(CoolOffVaultService(context: context, scheduler: CoolOffNotificationScheduler.shared))
            failure = nil
            Platform.playSuccess()
        } catch { failure = error.localizedDescription }
    }

    // MARK: Decided

    @ViewBuilder private func skipped(_ price: Decimal) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(Format.moneyShort(price)).font(.system(.largeTitle, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).privacyMasked(width: 180)
                Label("Skipped. The money stays with you.", systemImage: "checkmark.circle").labelStyle(.compact).foregroundStyle(AppTheme.gain)
            }
            .padding(.vertical, Space.s)
            .accessibilityElement(children: .combine)
        }
        Section {
            VStack(spacing: Space.m) {
                Button { dismiss() } label: { wide("Done") }.buttonStyle(.borderedProminent).tint(AppTheme.action).keyboardShortcut(.defaultAction)
                Button { next = .moveToSavings(price); dismiss() } label: { wide(isHidden ? "Move it to savings" : "Move \(Format.moneyShort(price)) to savings") }
                    .buttonStyle(.bordered)
            }
            .buttonRow()
        } footer: { Text("Moving it is optional. It would be a transfer between your own accounts.").foregroundStyle(AppTheme.muted) }
    }

    /// Settled on another device while this was open.
    private func decided(_ item: CoolOffItem) -> some View {
        Section {
            Text(item.title).font(.headline)
            Text(item.status == .skipped ? "You already skipped this one." : "You already logged this one as an expense.").foregroundStyle(AppTheme.muted)
        }
    }
}

private extension View {
    /// Full-width buttons on the canvas, lined up with the cards around them.
    func buttonRow() -> some View {
        modifier(ButtonRow())
    }
}

private struct ButtonRow: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        // Wrapped lines of large text would run into the round ends of a capsule.
        content.buttonBorderShape(typeSize.isAccessibilitySize ? .roundedRectangle(radius: Space.xl) : .capsule)
            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

/// How long is left, in words, over a thin track. The words carry it; the track is only for the eye.
struct CoolOffTimeLeft: View {
    let start: Date
    let end: Date
    let now: Date

    var body: some View {
        if now >= end {
            Label("The pause is over", systemImage: "checkmark.circle").labelStyle(.compact).font(.subheadline).foregroundStyle(AppTheme.ink)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(CoolOffText.timeLeft(until: end, now: now)).font(.subheadline).monospacedDigit().foregroundStyle(AppTheme.muted)
                    .accessibilityLabel(CoolOffText.timeLeft(until: end, now: now, isSpoken: true))
                ProgressView(value: min(max(now.timeIntervalSince(start), 0) / max(end.timeIntervalSince(start), 1), 1)).tint(AppTheme.muted.opacity(0.6)).accessibilityHidden(true)
            }
        }
    }
}

#Preview("Ready to decide: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 844)) { ModesPreview { PreviewContainer { DecisionPreview(hoursAgo: 50) } } }
#Preview("Still cooling") { PreviewContainer { DecisionPreview(hoursAgo: 17) } }
#Preview("Largest text") { PreviewContainer { DecisionPreview(hoursAgo: 50) }.dynamicTypeSize(.accessibility5) }

private struct DecisionPreview: View {
    let hoursAgo: Double
    @State private var item: CoolOffItem?
    @Environment(\.modelContext) private var context

    var body: some View {
        ZStack { if let item { CoolOffDecisionSheet(item: item, onLogExpense: { _ in }, onMoveToSavings: { _ in }) } }
            .onAppear {
                let new = CoolOffItem(title: "Wireless headphones", estimatedPricePHP: 4299, sourceNote: "Shopee 12.12", now: .now.addingTimeInterval(-hoursAgo * 3600))
                context.insert(new)
                item = new
            }
    }
}
