import AppIntents
import SwiftUI
import WidgetKit

/// Today's safe amount on the Home Screen.
struct SafeToSpendWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SafeToSpendGlanceStore.widgetKind, provider: SafeToSpendProvider()) { entry in
            SafeToSpendWidgetView(entry: entry).containerBackground(WidgetPalette.surface, for: .widget)
        }
        .configurationDisplayName("Safe to spend")
        .description("What you can spend each day. Stays hidden while balances are hidden or the app lock is on.")
        // Not on the Lock Screen, where anyone could read it.
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SafeToSpendEntry: TimelineEntry {
    let date: Date
    let reading: SafeToSpendGlance.Reading
    var currencyCode = "PHP"

    init(date: Date, glance: SafeToSpendGlance?) {
        self.date = date
        reading = glance?.reading(on: date) ?? .outdated
        currencyCode = glance?.currencyCode ?? ""
    }
    /// Invented, for the widget gallery.
    static let sample = SafeToSpendEntry(date: .now, glance: .known(.init(pool: "6120", end: Calendar.current.date(byAdding: .day, value: 9, to: .now) ?? .now, currencyCode: "PHP", shortNote: "")))
}

struct SafeToSpendProvider: TimelineProvider {
    func placeholder(in context: Context) -> SafeToSpendEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (SafeToSpendEntry) -> Void) {
        completion(context.isPreview ? .sample : SafeToSpendEntry(date: .now, glance: SafeToSpendGlanceStore.load(from: SafeToSpendGlanceStore.shared)))
    }

    /// Now, then each midnight for a week. The app reloads this whenever the figure changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<SafeToSpendEntry>) -> Void) {
        let glance = SafeToSpendGlanceStore.load(from: SafeToSpendGlanceStore.shared), calendar = Calendar.current, now = Date.now
        let midnights = (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)).map(calendar.startOfDay) }
        completion(Timeline(entries: ([now] + midnights).map { SafeToSpendEntry(date: $0, glance: glance) }, policy: .atEnd))
    }
}

struct SafeToSpendWidgetView: View {
    let entry: SafeToSpendEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Safe to spend").font(.footnote.weight(.medium)).foregroundStyle(WidgetPalette.muted).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            switch entry.reading {
            case let .pace(perDay, left, days, lastDay):
                if family == .systemMedium {
                    HStack(alignment: .lastTextBaseline, spacing: 16) {
                        figure(money(perDay), "a day")
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(money(left)) in all").font(.headline).monospacedDigit().privacySensitive()
                            Text("until \(lastDay, format: .dateTime.month(.abbreviated).day())").font(.subheadline).foregroundStyle(WidgetPalette.muted)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                    }
                } else {
                    figure(money(perDay), "a day")
                }
                Spacer(minLength: 4)
                Text(days == 1 ? "1 day left" : "\(days) days left").font(.footnote).foregroundStyle(WidgetPalette.muted).lineLimit(1)
            case let .short(amount, note):
                figure(money(amount), note, color: WidgetPalette.caution)
                Spacer(minLength: 4)
                Label("Not enough", systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.medium)).foregroundStyle(WidgetPalette.caution)
                    .lineLimit(1).minimumScaleFactor(0.8).privacySensitive()
            case .hidden: message("eye.slash", "Balances are hidden")
            case .empty: message("plus.circle", "Add your balances in CashSnap")
            case .outdated: message("arrow.clockwise", "Open CashSnap to update")
            }
        }
        .foregroundStyle(WidgetPalette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        // The small size has no room for a second thing to tap.
        .overlay(alignment: .topTrailing) { if family == .systemMedium { logButton } }
    }

    /// 44 points to tap. The offset lines the circle up with the widget's margin.
    private var logButton: some View {
        Button(intent: OpenQuickLogIntent()) {
            Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(WidgetPalette.onAction)
                .frame(width: 34, height: 34).background(WidgetPalette.action, in: .circle).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).offset(x: 5, y: -5)
        .accessibilityLabel("Quick log")
    }

    private func figure(_ amount: String, _ caption: String, color: Color = WidgetPalette.ink) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(amount).font(.largeTitle.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).foregroundStyle(color).widgetAccentable()
            Text(caption).font(.subheadline).lineLimit(2).minimumScaleFactor(0.7)
        }
        .privacySensitive()
    }

    private func message(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(WidgetPalette.muted).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.medium)).minimumScaleFactor(0.7)
        }
    }

    private func money(_ value: Decimal) -> String {
        value.formatted(.currency(code: entry.currencyCode).presentation(.narrow).precision(.fractionLength(0)))
    }
}

/// The app's `AppTheme` colors, which this extension can't see.
private enum WidgetPalette {
    static let surface = adaptive(0xFFFFFF, 0x1C1D20)
    static let ink = adaptive(0x1B1A18, 0xF3F2EF)
    static let muted = adaptive(0x5C5E66, 0xAEB0BA)
    static let caution = adaptive(0x8F4F00, 0xFCBA59)
    static let action = adaptive(0x17549E, 0x296BBF)
    static let onAction = Color.white

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

#Preview(as: .systemSmall) { SafeToSpendWidget() } timeline: {
    SafeToSpendEntry.sample
    SafeToSpendEntry(date: .now, glance: .hidden)
    SafeToSpendEntry(date: .now, glance: .known(.init(pool: "-1200", end: .now.addingTimeInterval(9 * 86_400), currencyCode: "PHP", shortNote: "needed for bills and debts")))
}
