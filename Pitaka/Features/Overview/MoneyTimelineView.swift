import Charts
import SwiftData
import SwiftUI

/// Today's money going down day by day, with every bill and debt on its day.
struct MoneyTimelineView: View {
    /// Closes the sheet this is shown in.
    let close: () -> Void
    @AppStorage(SafeToSpendCalculator.bufferKey) private var storedBuffer = ""
    @AppStorage(MoneyForecast.dailyAmountKey) private var storedDaily = ""
    /// Which of the three month ends to show.
    @State private var month = 1
    @State private var picked: Date?
    @Environment(MarketStore.self) private var market
    @Environment(\.isPrivacyModeEnabled) private var isHidden
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \RecurringBill.sortOrder) private var bills: [RecurringBill]
    @Query private var people: [DebtPerson]
    @Query private var goals: [SavingsGoal]

    private var daily: Decimal { max(0, DecimalStorage.decode(storedDaily)) }
    private var buffer: Decimal { max(0, DecimalStorage.decode(storedBuffer)) }

    var body: some View {
        let ends = PaydaySchedule.monthEnds()
        let forecast = SafeToSpendCalculator(payday: .flexible(through: ends[month]), buffer: buffer, setAside: goals.setAsideTotal).forecast(accounts: accounts, bills: bills, people: people, rate: market.usdRate)
        let timeline = forecast.timeline(spending: daily, through: ends[month])
        GroupedList {
            Group {
                chart(timeline, ends)
                summary(timeline, forecast)
                ForEach(timeline.weeks) { WeekSection(week: $0, isHeaviest: $0 == timeline.heaviestWeek) }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Day by day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        .onChange(of: month) { picked = nil }
        .sensoryFeedback(.selection, trigger: month)
    }

    private func chart(_ timeline: MoneyTimeline, _ ends: [Date]) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Space.l) {
                Picker("Show until the end of", selection: $month) {
                    ForEach(ends.indices, id: \.self) { Text(ends[$0].formatted(.dateTime.month(.abbreviated))).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                if isHidden {
                    Text("Show balances to see the chart.").foregroundStyle(AppTheme.muted)
                } else {
                    let day = picked.flatMap { date in timeline.days.last { $0.date <= date } }
                    DayReadout(day: day ?? timeline.days[timeline.days.count - 1])
                    TimelineChart(timeline: timeline, day: day, picked: $picked).frame(height: 200)
                    legend(timeline)
                }
            }
            .padding(.vertical, Space.xs)
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                if daily == 0 { Text("Shows bills and debts only. Go back and enter daily spending to include it.") }
                else { Text(isHidden ? "Includes your daily spending." : "Includes spending \(Format.moneyShort(daily)) a day.") }
                let kept = [buffer > 0 ? "safety buffer" : nil, goals.setAsideTotal > 0 ? "savings goals" : nil].compactMap { $0 }
                Text(kept.isEmpty ? "Counts on nothing new coming in." : "Leaves your \(kept.formatted(.list(type: .and))) alone, and counts on nothing new coming in.")
            }
            .foregroundStyle(AppTheme.muted)
        }
    }

    @ViewBuilder private func legend(_ timeline: MoneyTimeline) -> some View {
        let days = timeline.days.filter { !$0.dues.isEmpty }
        if !days.isEmpty {
            HStack(spacing: Space.l) {
                if days.contains(where: { !$0.hasDebt }) { HStack(spacing: Space.xs) { DueMark(isDebt: false); Text("Bills") } }
                if days.contains(where: \.hasDebt) { HStack(spacing: Space.xs) { DueMark(isDebt: true); Text("Includes a debt") } }
            }
            .font(.caption).foregroundStyle(AppTheme.muted).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
        }
    }

    // MARK: What to watch for

    @ViewBuilder private func summary(_ timeline: MoneyTimeline, _ forecast: MoneyForecast) -> some View {
        let undated = SafeToSpendSnapshot.Debt.unpaid(people).filter { $0.dueDate == nil }
        let short = isHidden ? nil : timeline.firstShortDay
        if short != nil || timeline.heaviestWeek != nil || !forecast.uncounted.isEmpty || !undated.isEmpty || usesRate(forecast) {
            Section {
                if let short {
                    Label("Not enough from \(short.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).", systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                }
                if let week = timeline.heaviestWeek {
                    ValueRow("Most due, \(week.span)") { Text(Format.money(week.totalDue)).privacyMasked() }
                }
            } footer: {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if !undated.isEmpty {
                        Text("Debts without a pay-back date aren’t shown: \(Array(Set(undated.map(\.personName))).sorted().formatted(.list(type: .and))).").foregroundStyle(AppTheme.muted)
                    }
                    if !forecast.uncounted.isEmpty {
                        Text("Not counted: \(forecast.uncounted.formatted(.list(type: .and))). There’s no exchange rate for dollar bills yet.").foregroundStyle(AppTheme.caution)
                    } else if usesRate(forecast) { MarketStatus() }
                }
            }
        }
    }

    private func usesRate(_ forecast: MoneyForecast) -> Bool { forecast.uncounted.isEmpty && bills.contains { $0.isActive && !$0.isInBaseCurrency } }
}

private extension MoneyTimeline.Day { var hasDebt: Bool { dues.contains(where: \.isDebt) } }
private extension MoneyTimeline.Week {
    var span: String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return days.count == 1 ? start.formatted(style) : "\(start.formatted(style)) to \(end.formatted(style))"
    }
}

/// The day under the finger, or the last one.
private struct DayReadout: View {
    let day: MoneyTimeline.Day

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())).font(.subheadline).foregroundStyle(AppTheme.muted)
            Text(day.left < 0 ? "\(Format.money(-day.left)) short" : "\(Format.money(day.left)) left")
                .font(.title2.weight(.semibold)).foregroundStyle(day.left < 0 ? AppTheme.caution : AppTheme.ink).lineLimit(1).minimumScaleFactor(0.5)
            // Keeps its line when empty, so the chart stays put under the finger.
            Text(day.dues.isEmpty ? " " : "Pays \(day.dues.map(\.name).formatted(.list(type: .and)))").font(.subheadline).foregroundStyle(AppTheme.muted).lineLimit(1)
                .accessibilityHidden(day.dues.isEmpty)
        }
        .monospacedDigit()
        // Has to stay in view with the chart. The weeks below grow all the way.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .combine)
    }
}

private struct TimelineChart: View {
    let timeline: MoneyTimeline
    let day: MoneyTimeline.Day?
    @Binding var picked: Date?

    private var high: Decimal { max(0, timeline.days.map(\.left).max() ?? 0) }
    private var low: Decimal { min(0, timeline.days.map(\.left).min() ?? 0) }
    /// Zero is always there, so a small drop never looks like running out.
    private var axis: [Decimal] { (high > 0 ? [high, high / 2, 0] : [0]) + (low < -high / 4 ? [low] : []) }

    var body: some View {
        let first = timeline.days[0].date, last = timeline.days[timeline.days.count - 1].date
        let room = max((high - low) / 12, 1)
        Chart {
            ForEach(timeline.days) { day in
                AreaMark(x: .value("Day", day.date), yStart: .value("Zero", 0), yEnd: .value("Left", max(day.left, 0).plotted), series: .value("Part", "Above"))
                    .foregroundStyle(Color.accentColor.opacity(0.12))
                AreaMark(x: .value("Day", day.date), yStart: .value("Zero", 0), yEnd: .value("Left", min(day.left, 0).plotted), series: .value("Part", "Below"))
                    .foregroundStyle(AppTheme.caution.opacity(0.2))
                LineMark(x: .value("Day", day.date), y: .value("Left", day.left.plotted))
                    .foregroundStyle(Color.accentColor).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            RuleMark(y: .value("Zero", 0)).foregroundStyle(low < 0 ? AppTheme.caution : AppTheme.muted.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1))
            if let day { RuleMark(x: .value("Day", day.date)).foregroundStyle(AppTheme.muted.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1)) }
            ForEach(timeline.days.filter { !$0.dues.isEmpty }) { day in
                PointMark(x: .value("Day", day.date), y: .value("Left", day.left.plotted)).symbol { DueMark(isDebt: day.hasDebt) }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: first...max(last, first.addingTimeInterval(1)), range: .plotDimension(padding: 8))
        .chartYScale(domain: (low - room).plotted...(high + room).plotted)
        .chartYAxis {
            AxisMarks(position: .trailing, values: axis.map(\.plotted)) { mark in
                AxisGridLine().foregroundStyle(AppTheme.hairline)
                AxisValueLabel(anchor: .leading) {
                    if axis.indices.contains(mark.index) {
                        Text(Format.compact(axis[mark.index].rounded(.plain), code: AppDefaults.baseCurrencyCode)).font(.caption2).monospacedDigit().foregroundStyle(AppTheme.muted).fixedSize()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(AppTheme.hairline)
                AxisValueLabel(format: .dateTime.month(.abbreviated).day(), collisionResolution: .greedy).font(.caption2).foregroundStyle(AppTheme.muted)
            }
        }
        .chartXSelection(value: $picked)
        .sensoryFeedback(.selection, trigger: day?.date) { _, new in new != nil }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // The weeks below read out the same numbers.
        .accessibilityHidden(true)
    }
}

/// A circle for bills, a diamond when a debt is among them. The shape tells them apart, not the color.
private struct DueMark: View {
    let isDebt: Bool

    var body: some View {
        Group {
            if isDebt { Rectangle().fill(AppTheme.ink).stroke(AppTheme.surface, lineWidth: 2).frame(width: 9, height: 9).rotationEffect(.degrees(45)) }
            else { Circle().fill(Color.accentColor).stroke(AppTheme.surface, lineWidth: 2).frame(width: 10, height: 10) }
        }
        .accessibilityHidden(true)
    }
}

private struct WeekSection: View {
    let week: MoneyTimeline.Week
    let isHeaviest: Bool
    @Environment(\.isPrivacyModeEnabled) private var isHidden

    var body: some View {
        Section {
            ForEach(Array(week.dues.enumerated()), id: \.offset) { _, due in
                AdaptiveRow {
                    Text(due.name)
                    Text(caption(due)).font(.subheadline).foregroundStyle(isOverdue(due) ? AppTheme.caution : AppTheme.muted)
                } trailing: { Text(Format.moneySigned(-due.amount)).privacyMasked() }
                    .monospacedDigit().accessibilityElement(children: .combine)
            }
            ValueRow("Left on \(week.end.formatted(.dateTime.month(.abbreviated).day()))") {
                Text(Format.money(week.left)).foregroundStyle(week.left < 0 && !isHidden ? AppTheme.caution : AppTheme.ink).privacyMasked()
            }
            .fontWeight(.semibold)
        } header: {
            Text(isHeaviest ? "\(week.span), most due" : week.span).foregroundStyle(AppTheme.muted)
        }
    }

    private func isOverdue(_ due: MoneyForecast.Due) -> Bool { due.date < Calendar.current.startOfDay(for: .now) }
    private func caption(_ due: MoneyForecast.Due) -> String {
        let day = due.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "\(isOverdue(due) ? "Overdue since \(day)" : day)\(due.isDebt ? ", debt" : "")"
    }
}

#Preview("Light, dark, privacy", traits: .fixedLayout(width: 1180, height: 1100)) {
    let settings = UserDefaults(suiteName: "PitakaPreviewTimeline") ?? .standard
    settings.set("300", forKey: MoneyForecast.dailyAmountKey)
    return ModesPreview { PreviewContainer { NavigationStack { MoneyTimelineView(close: {}) } } }.defaultAppStorage(settings)
}
#Preview("Largest text") { PreviewContainer { NavigationStack { MoneyTimelineView(close: {}) } }.dynamicTypeSize(.accessibility5) }
