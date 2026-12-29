import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Getting data out of CashSnap, back in, or gone.
struct DataSection: View {
    private enum Outcome: Equatable { case done(String), failed(String) }

    /// Closes Settings after erasing.
    let close: () -> Void

    @Environment(MarketStore.self) private var market
    @Environment(\.modelContext) private var context
    @Environment(\.peerSync) private var sync
    @Environment(\.syncMerging) private var merging
    @State private var outcome: Outcome?
    @State private var file: BackupFile?
    @State private var isSaving = false
    @State private var isChoosing = false
    @State private var found: LedgerBackup?
    @State private var confirmsRestore = false
    @State private var confirmsErase = false

    var body: some View {
        Section {
            NavigationLink("Export summary") { ExportView() }
        } header: { Text("Your data").foregroundStyle(AppTheme.muted) } footer: {
            Text("Monthly totals for Claude or a spreadsheet, without names or balances.").foregroundStyle(AppTheme.muted)
        }

        Section {
            Button("Back up", action: prepareBackup)
                .fileExporter(isPresented: $isSaving, document: file, contentType: .json, defaultFilename: file?.name) { result in
                    switch result {
                    case .success: outcome = .done("Backup saved.")
                    case .failure: outcome = .failed("The backup wasn’t saved. Choose another place and try again.")
                    }
                    file = nil
                }
            Button("Restore from a backup") { outcome = nil; isChoosing = true }
                .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.json], onCompletion: open)
                .alert("Replace everything in CashSnap?", isPresented: $confirmsRestore, presenting: found) { backup in
                    Button("Replace", role: .destructive) { restore(backup) }
                    Button("Cancel", role: .cancel) {}
                } message: { backup in
                    Text("The backup from \(backup.createdAt.formatted(date: .abbreviated, time: .shortened)) holds \(backup.contents). It replaces all your current data. This can’t be undone.")
                }
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                switch outcome {
                case let .done(text): Label(text, systemImage: "checkmark.circle").foregroundStyle(AppTheme.gain)
                case let .failed(text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                case nil: EmptyView()
                }
                Text("A backup holds everything, including names, balances and notes. It isn’t encrypted, so keep the file somewhere private.")
            }
            .foregroundStyle(AppTheme.muted)
        }

        Section {
            Button("Erase all data", role: .destructive) { confirmsErase = true }.foregroundStyle(AppTheme.loss)
                .confirmationDialog("Erase every account, bill and entry?", isPresented: $confirmsErase, titleVisibility: .visible) {
                    Button("Erase everything", role: .destructive, action: erase)
                } message: { Text("CashSnap starts again with its default accounts at zero. \(sync?.trusted.isEmpty ?? true ? "" : "Your other device keeps its copy. ")This can’t be undone.") }
        } footer: {
            Text("Your ledger stays on this \(Platform.deviceKind)\(sync?.trusted.isEmpty ?? true ? "" : " and the devices you sync with"). \(AppDefaults.cryptoEnabled ? "Only coin names and searches are sent out, to look up prices." : "Only exchange rate requests are sent out.")").foregroundStyle(AppTheme.muted)
        }
    }

    private func prepareBackup() {
        outcome = nil
        do {
            let backup = try LedgerBackup(of: context)
            file = BackupFile(name: backup.fileName, data: try backup.encoded())
            isSaving = true
        } catch { outcome = .failed("The backup couldn’t be made. Restart CashSnap and try again.") }
    }

    private func open(_ result: Result<URL, any Error>) {
        do {
            found = try LedgerBackup.read(contentsOf: result.get())
            confirmsRestore = true
        } catch let error as BackupError {
            outcome = .failed(error.localizedDescription)
        } catch {
            outcome = .failed("That file couldn’t be opened. Check that it has finished downloading, then try again.")
        }
    }

    private func restore(_ backup: LedgerBackup) {
        do {
            try backup.restore(into: context)
            outcome = .done("Restored \(backup.contents).")
            Task {
                await market.forgetCharts()
                await market.refresh(in: context)
            }
        } catch { outcome = .failed(error.localizedDescription) }
    }

    private func erase() {
        do {
            try SeedData.eraseEverything(in: context)
            OwnAccounts().clear()
            AppConfiguration.defaults.removeObject(forKey: CoolOffHourlyRate.storageKey)
            close()
            Task {
                // Copies made before a sync hold the same entries.
                await merging?.deleteBackups()
                await market.refresh(in: context)
            }
        } catch { outcome = .failed(error.localizedDescription) }
    }
}

private struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let name: String
    let data: Data

    init(name: String, data: Data) { self.name = name; self.data = data }
    init(configuration: ReadConfiguration) throws {
        name = configuration.file.filename ?? ""
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
