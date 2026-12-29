import SwiftData
import SwiftUI

/// Shows exactly what will be shared before it is shared.
struct ExportView: View {
    @Environment(MarketStore.self) private var market
    @Environment(\.isPrivacyModeEnabled) private var isPrivate
    @Query private var transactions: [Transaction]
    @Query private var bills: [RecurringBill]
    @State private var period = SnapshotExport.Period.lastYear
    @State private var format = SnapshotExport.FileFormat.json

    var body: some View {
        let export = SnapshotExport(transactions: transactions, bills: bills, rate: market.liveRate, period: period, format: format)
        GroupedList {
            Group {
                Section {
                    Picker("Period", selection: $period) { ForEach(SnapshotExport.Period.allCases) { Text($0.title).tag($0) } }
                    Picker("Format", selection: $format) { ForEach(SnapshotExport.FileFormat.allCases) { Text($0.title).tag($0) } }
                } footer: {
                    Text("Only monthly totals, categories and fixed costs. Account names, balances, bill names, notes, dates and coins are never included.").foregroundStyle(AppTheme.muted)
                }
                if export.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text("Nothing to share yet").font(.headline)
                            Text(period == .lastYear ? "Log some income or spending first." : "No income or spending was logged in this period. Try the last 12 months.")
                                .font(.subheadline).foregroundStyle(AppTheme.muted)
                        }
                        .padding(.vertical, Space.xs)
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    Section {
                        ShareLink(item: export, preview: SharePreview(export.fileName)) { Label("Share summary", systemImage: "square.and.arrow.up") }
                    } footer: {
                        if export.fixedCostsPerMonth.dollarBillsLeftOut > 0 {
                            Label("Fixed costs leave out dollar bills until there’s an exchange rate.", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(AppTheme.caution)
                        }
                    }
                    preview(export)
                }
            }
            .themedRows()
        }
        .themedScreen()
        .navigationTitle("Export summary")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func preview(_ export: SnapshotExport) -> some View {
        Section(muted: "What will be shared") {
            if isPrivate {
                Text("Hidden while balances are hidden. The shared file still has the amounts.").foregroundStyle(AppTheme.muted)
            } else {
                // Any larger and lines break inside words, which no longer shows the text as it is.
                Text(export.text).font(.caption.monospaced()).textSelection(.enabled).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
    }
}

#Preview("Light") { PreviewContainer { NavigationStack { ExportView() } }.preferredColorScheme(.light) }
#Preview("Dark") { PreviewContainer { NavigationStack { ExportView() } }.preferredColorScheme(.dark) }
#Preview("Nothing logged") { PreviewContainer(sampleActivity: false) { NavigationStack { ExportView() } } }
