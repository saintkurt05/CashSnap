import SwiftData
import SwiftUI

/// On the Accounts tab: what people owe you, apart from your own money.
struct OwedToMeCard: View {
    @Query private var people: [DebtPerson]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let owed = DebtSummary(people)
        NavigationLink { PeopleIOUView() } label: {
            HStack(spacing: Space.m) {
                if !typeSize.isAccessibilitySize { IconTile(symbolName: "person.2") }
                AdaptiveRow {
                    Text("Owed to me").font(.headline)
                    if owed.overdueCount > 0 {
                        Label("\(owed.overdueCount) overdue", systemImage: "clock").labelStyle(.compact).font(.subheadline).foregroundStyle(AppTheme.caution)
                    }
                } trailing: {
                    if owed.people.isEmpty {
                        Text("Nothing owed").foregroundStyle(AppTheme.muted)
                    } else {
                        Text(Format.money(owed.total)).font(.headline).contentTransition(.numericText()).privacyMasked()
                        Text(owed.peopleText).font(.subheadline).foregroundStyle(AppTheme.muted)
                    }
                }
                .monospacedDigit()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.muted).accessibilityHidden(true)
            }
            .foregroundStyle(AppTheme.ink)
            .padding(Space.l).frame(maxWidth: .infinity, minHeight: CardMetrics.hitTarget).themedCard().contentShape(.rect)
        }
        .buttonStyle(PressedStyle())
        .accessibilityElement(children: .combine)
    }
}

/// Everyone you lent to or borrowed from.
struct PeopleIOUView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case owedToMe = "Owed to me", iOwe = "I owe", settled = "Settled"
        var id: String { rawValue }
        var direction: DebtDirection? { self == .settled ? nil : self == .iOwe ? .iOwe : .owedToMe }
    }

    @State private var filter: Filter
    @State private var isLogging = false
    @Query(sort: \DebtPerson.displayName) private var people: [DebtPerson]
    @Environment(\.dynamicTypeSize) private var typeSize

    init(filter: Filter = .owedToMe) { _filter = State(initialValue: filter) }

    var body: some View {
        GroupedList {
            Group {
                // Segments don't grow with the text size, so the largest sizes get a menu.
                if typeSize.isAccessibilitySize { picker.pickerStyle(.menu).labelsHidden() }
                else { picker.pickerStyle(.segmented).labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                if let direction = filter.direction { open(direction) } else { settled }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                PrivacyButton()
                Button("Log an IOU", systemImage: "person.badge.plus") { isLogging = true }
            }
        }
        .sheet(isPresented: $isLogging) { LogIOUSheet(direction: filter.direction ?? .owedToMe) }
        .sensoryFeedback(.selection, trigger: filter)
    }

    private var picker: some View { Picker("Show", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } } }

    @ViewBuilder private func open(_ direction: DebtDirection) -> some View {
        let summary = DebtSummary(people, direction)
        if summary.people.isEmpty {
            ContentUnavailableView {
                Label(direction == .owedToMe ? "Nobody owes you" : "You’re all paid up", systemImage: "checkmark.circle")
            } description: {
                Text(direction == .owedToMe ? "Log money you lend, or split a bill when you log an expense." : "Log money you borrow, so you know what to pay back.")
            } actions: {
                Button("Log an IOU") { isLogging = true }
            }
            .listRowBackground(Color.clear)
        } else {
            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(direction == .owedToMe ? "Still owed to you" : "Still to pay back").font(.subheadline).foregroundStyle(AppTheme.muted)
                    Text(Format.money(summary.total)).font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText()).privacyMasked(width: 180)
                    Text("\(summary.entryCount == 1 ? "1 IOU" : "\(summary.entryCount) IOUs"), \(summary.peopleText)").font(.subheadline).foregroundStyle(AppTheme.muted)
                    if summary.overdueCount > 0 {
                        Label(summary.overdueCount == 1 ? "1 is past its promised date" : "\(summary.overdueCount) are past their promised date", systemImage: "clock")
                            .labelStyle(.compact).font(.subheadline).foregroundStyle(AppTheme.caution)
                    }
                }
                .padding(.vertical, Space.s)
                .accessibilityElement(children: .combine)
            } footer: {
                if direction == .owedToMe { Text("Not counted in Safe to spend until it’s paid.").foregroundStyle(AppTheme.muted) }
            }
            Section {
                ForEach(summary.people) { item in
                    NavigationLink { PersonDebtDetailView(person: item.person) } label: { PersonRow(item: item) }
                }
            }
        }
    }

    @ViewBuilder private var settled: some View {
        let groups = people.map { ($0, $0.entries.filter(\.isSettled).sorted { $0.dateLent > $1.dateLent }) }.filter { !$0.1.isEmpty }
        if groups.isEmpty {
            ContentUnavailableView("Nothing settled yet", systemImage: "tray", description: Text("IOUs move here once they’re paid back or written off."))
                .listRowBackground(Color.clear)
        }
        ForEach(groups, id: \.0.id) { person, entries in
            Section(muted: person.displayName) {
                ForEach(entries) { entry in
                    NavigationLink { PersonDebtDetailView(person: person) } label: {
                        AdaptiveRow {
                            Text(entry.title)
                            Label(entry.isForgiven ? "Written off" : "Paid", systemImage: entry.isForgiven ? "xmark.circle" : "checkmark.circle")
                                .labelStyle(.compact).font(.subheadline).foregroundStyle(entry.isForgiven ? AppTheme.muted : AppTheme.gain)
                        } trailing: {
                            Text(Format.money(entry.principalAmount)).foregroundStyle(AppTheme.muted).privacyMasked()
                        }
                        .monospacedDigit().accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

extension DebtSummary {
    var peopleText: String { people.count == 1 ? "1 person" : "\(people.count) people" }
}

private struct PersonRow: View {
    let item: DebtSummary.Person
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            if !typeSize.isAccessibilitySize { PersonBadge(person: item.person) }
            VStack(alignment: .leading, spacing: Space.s) {
                AdaptiveRow {
                    Text(item.person.displayName)
                    if let days = item.daysOverdue {
                        Label(DebtText.overdue(days), systemImage: "clock").labelStyle(.compact).font(.subheadline).foregroundStyle(AppTheme.caution)
                    } else {
                        Text("Since \(DebtText.day(item.since))").font(.subheadline).foregroundStyle(AppTheme.muted)
                    }
                } trailing: {
                    Text(Format.money(item.remaining)).fontWeight(.semibold).privacyMasked()
                    if item.entries.count > 1 { Text("\(item.entries.count) IOUs").font(.subheadline).foregroundStyle(AppTheme.muted) }
                }
                .monospacedDigit()
                if item.paid > 0 { RepaidBar(progress: item.progress) }
            }
            .rowSeparatorStartsHere()
        }
        .accessibilityElement(children: .combine)
    }
}

/// How much was paid back. Hidden with the balances, because it hints at them.
struct RepaidBar: View {
    let progress: Decimal
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    var body: some View {
        if !isHidden {
            ProgressView(value: progress.plotted).tint(AppTheme.gain).accessibilityLabel("Paid back").accessibilityValue(Format.percent(progress * 100))
        }
    }
}

enum DebtText {
    static func day(_ date: Date) -> String {
        let isThisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
    static func overdue(_ days: Int) -> String { days == 1 ? "1 day overdue" : "\(days) days overdue" }
}

#Preview("People: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 900)) { ModesPreview { PreviewContainer { NavigationStack { PeopleIOUView() } } } }
#Preview("Settled: light, dark, privacy", traits: .fixedLayout(width: 1180, height: 700)) { ModesPreview { PreviewContainer { NavigationStack { PeopleIOUView(filter: .settled) } } } }
#Preview("Nobody owes you") { PreviewContainer(sampleActivity: false) { NavigationStack { PeopleIOUView() } } }
#Preview("Largest text") { PreviewContainer { NavigationStack { PeopleIOUView() } }.dynamicTypeSize(.accessibility5) }
