import SwiftUI

/// Pairs with a nearby device, syncs with it, and undoes a sync. A sheet on both platforms.
/// Shows no amounts or names from the ledger, so there is nothing here to hide.
struct DeviceSyncView: View {
    /// Starts with the paired device as soon as it is in range, instead of waiting for a press.
    var syncsNow = false

    @Environment(\.peerSync) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var isRestoring = false

    var body: some View {
        NavigationStack {
            Group {
                if let sync { content(sync) } else {
                    ContentUnavailableView("Sync isn’t available", systemImage: "arrow.triangle.2.circlepath", description: Text("Restart CashSnap and try again."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppTheme.canvas)
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // "Done" beside a question would read as an answer to it, and on the Mac the Return key would press it.
                if sync?.state.needsAnswer == true {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(isRestoring) }
                }
            }
        }
        .sheetSize(width: 460, height: 560)
        .interactiveDismissDisabled(isRestoring)
        .onAppear {
            sync?.start()
            if syncsNow { sync?.syncIfPaired() }
        }
        .onDisappear {
            // Nobody is left to answer, so don't keep the other device waiting.
            if sync?.state.needsAnswer == true { sync?.cancel() }
            sync?.stop()
        }
        .sensoryFeedback(trigger: sync?.state) { _, new in
            switch new {
            case .upToDate: .success
            case .failed: .warning
            case .pairing(let request) where !request.isConfirmed: .impact(weight: .light)
            default: nil
            }
        }
        .onChange(of: sync?.state) { _, new in
            guard let words = new?.announcement else { return }
            AccessibilityNotification.Announcement(words).post()
        }
    }

    @ViewBuilder private func content(_ sync: any PeerSyncTransporting) -> some View {
        switch sync.state {
        case let .pairing(request): PairingStep(request: request, sync: sync).id(request)
        case let .choosingLedger(name): LedgerStep(peerName: name, sync: sync)
        default: SyncList(sync: sync, isRestoring: $isRestoring)
        }
    }
}

extension PeerSyncState {
    /// Waiting for the person, on this device.
    fileprivate var needsAnswer: Bool {
        switch self {
        case .pairing, .choosingLedger: true
        default: false
        }
    }

    /// What VoiceOver says when the screen changes by itself.
    fileprivate var announcement: String? {
        switch self {
        case .idle, .searching: nil
        case let .pairing(request): request.isConfirmed ? "Waiting for \(request.peerName)" : "Pair with \(request.peerName). Code \(request.spokenCode)"
        case let .connecting(name), let .exchanging(name), let .merging(name): "\(SyncStep(self)?.title ?? "Syncing") with \(name)"
        case .choosingLedger: "Choose which ledger to keep"
        case let .upToDate(report, name): report.summary(peerName: name)
        case let .failed(message): message
        }
    }
}

extension PeerSyncTransporting {
    /// Nothing to sync with before the first pairing, and a sync under way is left alone.
    func syncIfPaired() {
        if !trusted.isEmpty, !state.isBusy, !state.needsAnswer { syncNow() }
    }
}

extension PairingRequest {
    /// Digit by digit, not "four thousand".
    fileprivate var spokenCode: String { code.map(String.init).joined(separator: ", ") }
}

extension SyncMergeReport {
    /// What changed on this device, in one line.
    func summary(peerName: String) -> String {
        if replacedLedger { return "This \(Platform.deviceKind) now has the ledger from \(peerName)." }
        let parts = [
            Self.count(addedTransactions, "new entry", "new entries"),
            Self.count(changedTransactions, "entry changed", "entries changed"),
            Self.count(updatedAccounts, "account updated", "accounts updated"),
            Self.count(mergedBills, "bill update", "bill updates"),
            Self.count(mergedIOUs, "IOU update", "IOU updates"),
            Self.count(mergedCoolOffs, "paused purchase", "paused purchases"),
            Self.count(mergedGoals, "goal update", "goal updates"),
            Self.count(removedDuplicates, "duplicate removed", "duplicates removed"),
        ].compactMap { $0 }
        return parts.isEmpty ? "Already up to date" : parts.joined(separator: ", ")
    }

    private static func count(_ number: Int, _ one: String, _ many: String) -> String? { number == 0 ? nil : "\(number) \(number == 1 ? one : many)" }
}

// MARK: Devices and results

private struct SyncList: View {
    let sync: any PeerSyncTransporting
    @Binding var isRestoring: Bool
    @State private var needsHelp = false
    /// Where "Try again" goes.
    @State private var attempted: String?

    /// Everything else would only distract from a sync under way.
    private var isBusy: Bool { sync.state.isBusy }

    var body: some View {
        GroupedList {
            Group {
                statusSection
                if !isBusy {
                    nearbySection
                    if !sync.trusted.isEmpty { trustedSection }
                    BackupSection(isRestoring: $isRestoring)
                }
            }
            .themedRows()
        }
        .themedScreen()
        .task(id: sync.nearby.isEmpty) {
            needsHelp = false
            guard sync.nearby.isEmpty, (try? await Task.sleep(for: .seconds(10))) != nil else { return }
            needsHelp = true
        }
    }

    @ViewBuilder private var statusSection: some View {
        switch sync.state {
        case let .connecting(name), let .exchanging(name), let .merging(name):
            Section {
                ProgressRow(step: SyncStep(sync.state) ?? .connecting, peerName: name)
                // A merge is one save, so there is nothing left to stop.
                if SyncStep(sync.state) != .merging { Button("Cancel") { sync.cancel() }.frame(minHeight: Platform.rowHeight) }
            }
        case let .upToDate(report, name):
            Section {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Label("\(report.changedNothing ? "Already up" : "Up") to date with \(name)", systemImage: "checkmark.circle.fill").font(.headline).labelStyle(TintedIcon(color: AppTheme.gain))
                    if !report.changedNothing { Text(report.summary(peerName: name)).font(.subheadline).foregroundStyle(AppTheme.muted).monospacedDigit() }
                }
                .padding(.vertical, Space.xs).accessibilityElement(children: .combine)
            }
        case let .failed(message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle").labelStyle(TintedIcon(color: AppTheme.caution)).padding(.vertical, Space.xs)
                Button("Try again", action: tryAgain).frame(minHeight: Platform.rowHeight)
            }
        default: EmptyView()
        }
    }

    private func tryAgain() {
        if let attempted, sync.nearby.contains(where: { $0.id == attempted }) { sync.connect(to: attempted) }
        else if sync.trusted.isEmpty { sync.cancel() }
        else { sync.syncNow() }
    }

    // MARK: Nearby

    private var nearbySection: some View {
        Section {
            if sync.nearby.isEmpty {
                HStack(spacing: Space.m) {
                    ProgressView().controlSize(.small)
                    Text(sync.trusted.count == 1 ? "Looking for \(sync.trusted[0].name)" : "Looking for your other device")
                }
                .frame(minHeight: Platform.rowHeight).accessibilityElement(children: .combine)
            }
            ForEach(sync.nearby) { peer in
                AdaptiveRow {
                    DeviceLabel(name: peer.name, detail: peer.isTrusted ? "Ready" : "New device")
                } trailing: {
                    Button {
                        attempted = peer.id
                        sync.connect(to: peer.id)
                    } label: { Text(peer.isTrusted ? "Sync" : "Pair").frame(minHeight: Platform.rowHeight) }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(AppTheme.action).disabled(isRestoring)
                    .accessibilityLabel("\(peer.isTrusted ? "Sync" : "Pair") with \(peer.name)")
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            }
        } header: { Text("Nearby").foregroundStyle(AppTheme.muted) } footer: {
            if sync.nearby.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Open CashSnap on your other device and leave its Sync screen showing.")
                    if needsHelp {
                        Text("Not showing up? Check that both are on the same Wi-Fi. On each, open Settings > Privacy & Security > Local Network and turn on CashSnap.")
                        #if os(iOS)
                        if let url = URL(string: UIApplication.openSettingsURLString) { Link("Open CashSnap’s settings", destination: url).foregroundStyle(.tint).frame(minHeight: 44) }
                        #endif
                    }
                }
                .foregroundStyle(AppTheme.muted)
            }
        }
    }

    // MARK: Paired

    private var trustedSection: some View {
        Section {
            ForEach(sync.trusted) { peer in
                AdaptiveRow {
                    TimelineView(.everyMinute) { _ in DeviceLabel(name: peer.name, detail: SyncAge(peer.lastSyncedAt).sentence) }
                } trailing: {
                    // No confirmation: pairing again undoes it.
                    Button("Forget", role: .destructive) { withAnimation { sync.revoke(peer.id) } }
                        .buttonStyle(.borderless).foregroundStyle(AppTheme.loss).frame(minHeight: Platform.rowHeight)
                        .accessibilityLabel("Forget \(peer.name)")
                }
            }
            Toggle("Stay ready to sync", isOn: Binding(get: { sync.staysReady }, set: { sync.staysReady = $0 }))
        } header: { Text("Paired devices").foregroundStyle(AppTheme.muted) } footer: {
            Text("When on, paired devices can find this \(Platform.deviceKind) whenever CashSnap is open, not only on this screen.").foregroundStyle(AppTheme.muted)
        }
    }
}

private struct DeviceLabel: View {
    let name: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            // The largest text needs the icon's room for the words.
            if typeSize.isAccessibilitySize { words } else {
                Label { words } icon: {
                    Image(systemName: name.hasPrefix("MacBook") ? "laptopcomputer" : name.hasPrefix("Mac") ? "desktopcomputer" : name.hasPrefix("iPad") ? "ipad" : "iphone")
                        .foregroundStyle(AppTheme.muted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            Text(detail).font(.subheadline).foregroundStyle(AppTheme.muted).monospacedDigit()
        }
    }
}

private struct TintedIcon: LabelStyle {
    let color: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if !typeSize.isAccessibilitySize { configuration.icon.foregroundStyle(color).accessibilityHidden(true) }
            configuration.title
        }
    }
}

// MARK: Progress

private enum SyncStep: Int, CaseIterable {
    case connecting, exchanging, merging, upToDate

    init?(_ state: PeerSyncState) {
        switch state {
        case .connecting: self = .connecting
        case .exchanging: self = .exchanging
        case .merging: self = .merging
        case .upToDate: self = .upToDate
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .connecting: "Connecting"
        case .exchanging: "Exchanging"
        case .merging: "Merging"
        case .upToDate: "Up to date"
        }
    }
}

/// Four steps on one line.
private struct ProgressRow: View {
    let step: SyncStep
    let peerName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Syncing with \(peerName)").font(.headline)
            // The names go when large text leaves no room for them. The current one is then written out.
            ViewThatFits(in: .horizontal) {
                line { Text($0.title).font(.caption).foregroundStyle($0 == step ? AppTheme.ink : AppTheme.muted).lineLimit(1).fixedSize() }
                VStack(alignment: .leading, spacing: Space.s) {
                    line { _ in EmptyView() }
                    Text(step.title).font(.subheadline).foregroundStyle(AppTheme.muted)
                }
            }
        }
        .padding(.vertical, Space.s)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Syncing with \(peerName)")
        .accessibilityValue("\(step.title), step \(step.rawValue + 1) of \(SyncStep.allCases.count)")
    }

    private func line(@ViewBuilder _ label: @escaping (SyncStep) -> some View) -> some View {
        HStack(alignment: .top, spacing: Space.xs) {
            ForEach(SyncStep.allCases, id: \.self) { each in
                VStack(alignment: .leading, spacing: Space.s) {
                    Capsule().fill(each.rawValue <= step.rawValue ? AppTheme.action : AppTheme.fill).frame(height: 4)
                    label(each)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: Questions

/// One question in the middle of the sheet. Scrolls when large text needs it.
private struct Question<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xl) { content }
                .multilineTextAlignment(.center).frame(maxWidth: 420).padding(Space.xl).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .buttonBorderShape(.roundedRectangle).controlSize(.large)
    }
}

private struct PairingStep: View {
    let request: PairingRequest
    let sync: any PeerSyncTransporting
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 60

    var body: some View {
        Question {
            Text("Pair with \(request.peerName)").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(request.code)
                .font(.system(size: digitSize, weight: .semibold, design: .monospaced)).kerning(digitSize / 6)
                .lineLimit(1).minimumScaleFactor(0.4)
                // Kerning also follows the last digit, which would push the code off center.
                .padding(.leading, digitSize / 6)
                .accessibilityLabel("Code \(request.spokenCode)")
            if request.isConfirmed {
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(request.peerName)")
                }
                .accessibilityElement(children: .combine)
                Text("Confirm the code there too.").foregroundStyle(AppTheme.muted)
                Button("Cancel") { sync.cancel() }.buttonStyle(.bordered)
            } else {
                Text("Do both devices show this code?")
                VStack(spacing: Space.m) {
                    Button { sync.confirmPairing(true) } label: { Text("Yes, they match").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).tint(AppTheme.action)
                    Button { sync.confirmPairing(false) } label: { Text("They don’t match").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
            }
        }
    }
}

/// Two ledgers that were never one. One of them has to go, so nothing is chosen for the person.
private struct LedgerStep: View {
    let peerName: String
    let sync: any PeerSyncTransporting
    /// Only what the confirmation is about. Nothing is chosen until it is confirmed.
    @State private var considered = LedgerChoice.keepMine
    @State private var confirms = false
    @State private var isDecided = false

    private let here = "this \(Platform.deviceKind)"

    var body: some View {
        Question {
            VStack(spacing: Space.s) {
                Text("Which ledger do you want to keep?").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("\(peerName) and \(here) each have their own entries, and the two can’t be combined. The one you keep replaces the other.")
                    .foregroundStyle(AppTheme.muted)
            }
            if isDecided {
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(peerName)")
                }
                .accessibilityElement(children: .combine)
            } else {
                VStack(spacing: Space.m) {
                    option(.keepMine)
                    option(.keepTheirs)
                }
                Button("Decide later") { sync.cancel() }.buttonStyle(.borderless).frame(minHeight: 44)
            }
        }
        .alert("Replace everything on \(loser(considered))?", isPresented: $confirms) {
            Button("Replace", role: .destructive) {
                isDecided = true
                sync.choose(considered)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every account, bill, IOU and entry on \(loser(considered)) is replaced by what’s on \(keeper(considered)). A backup of what was there stays on \(loser(considered)).")
        }
    }

    private func keeper(_ choice: LedgerChoice) -> String { choice == .keepMine ? here : peerName }
    private func loser(_ choice: LedgerChoice) -> String { choice == .keepMine ? peerName : here }

    private func option(_ choice: LedgerChoice) -> some View {
        Button {
            considered = choice
            confirms = true
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Keep the one on \(keeper(choice))").font(.headline).foregroundStyle(AppTheme.ink)
                Text("Replaces everything on \(loser(choice)), which keeps a backup.").font(.subheadline).foregroundStyle(AppTheme.muted)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l).themedCard().contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

// MARK: Backup

/// Puts this device back to before the last sync, or to the ledger it gave up. Takes no room without a backup.
private struct BackupSection: View {
    private enum Outcome: Equatable { case done(Date), failed(String) }
    private enum Kind { case latest, givenUp }
    private struct Backup: Equatable { let kind: Kind, date: Date }

    @Binding var isRestoring: Bool
    @Environment(\.syncMerging) private var merging
    @Environment(\.peerSync) private var sync
    @State private var backups: [Backup] = []
    @State private var outcome: Outcome?
    @State private var chosen: Backup?
    @State private var confirms = false

    var body: some View {
        // A section of its own even when empty, so the dates get loaded.
        Section {
            ForEach(backups, id: \.kind) { backup in
                Button { chosen = backup; confirms = true } label: {
                    HStack(spacing: Space.s) {
                        Text(backup.kind == .latest ? "Restore pre-sync backup" : "Restore the ledger you replaced")
                        if isRestoring, chosen == backup { ProgressView().controlSize(.small) }
                    }
                    .frame(minHeight: Platform.rowHeight)
                }
                .disabled(isRestoring)
            }
            .alert(chosen?.kind == .givenUp ? "Bring back the ledger you replaced?" : "Go back to before the last sync?", isPresented: $confirms, presenting: chosen) { backup in
                Button("Restore", role: .destructive) { restore(backup) }
                Button("Cancel", role: .cancel) {}
            } message: { backup in
                Text("This \(Platform.deviceKind) returns to how it was on \(Self.words(backup.date)). Entries made or synced since then are removed from this \(Platform.deviceKind). The next sync asks which ledger to keep.")
            }
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                switch outcome {
                case let .done(date): Label("Restored to \(Self.words(date)).", systemImage: "checkmark.circle").foregroundStyle(AppTheme.gain)
                case let .failed(message): Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution)
                case nil: EmptyView()
                }
                ForEach(backups, id: \.kind) { backup in
                    Text(backup.kind == .latest ? "Made just before a sync, on \(Self.words(backup.date)). It stays on this \(Platform.deviceKind)."
                         : "You kept the other device’s ledger on \(Self.words(backup.date)). The one it replaced is still here.").monospacedDigit()
                }
            }
            .foregroundStyle(AppTheme.muted)
        }
        .task(id: sync?.state) { await load() }
    }

    private static func words(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    private func load() async {
        let latest = await merging?.latestBackupDate(), givenUp = await merging?.givenUpLedgerDate()
        var found: [Backup] = []
        if let latest { found.append(Backup(kind: .latest, date: latest)) }
        // Right after the choice, both are the same copy.
        if let givenUp, givenUp != latest { found.append(Backup(kind: .givenUp, date: givenUp)) }
        backups = found
    }

    private func restore(_ backup: Backup) {
        guard let merging, !isRestoring else { return }
        isRestoring = true
        outcome = nil
        Task {
            do {
                switch backup.kind {
                case .latest: try await merging.restoreLatestBackup()
                case .givenUp: try await merging.restoreGivenUpLedger()
                }
                outcome = .done(backup.date)
                AccessibilityNotification.Announcement("Backup restored").post()
            } catch {
                // The shared message speaks of a sync, which this isn't.
                let message = error as? SyncError == .notSaved ? "The backup couldn’t be restored, so nothing was changed. Free up storage if it’s low, then try again." : error.localizedDescription
                outcome = .failed(message)
                AccessibilityNotification.Announcement(message).post()
            }
            await load()
            isRestoring = false
        }
    }
}

// MARK: Status elsewhere

/// How long ago the last sync was. Draw it inside a `TimelineView`, or it stops counting.
private struct SyncAge {
    let date: Date?
    init(_ date: Date?) { self.date = date }

    var sentence: String {
        guard let date else { return "Not synced yet" }
        // "In 0 seconds" and a clock that was set back both read as now.
        guard Date.now.timeIntervalSince(date) >= 60 else { return "Last synced just now" }
        return "Last synced \(date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))"
    }
}

/// The two lines the pill and the Settings row share.
private struct SyncStatus {
    let title: String
    let detail: String?
    var isBusy = false
    var needsAttention = false

    @MainActor init(_ sync: (any PeerSyncTransporting)?) {
        switch sync?.state {
        case let .connecting(name), let .exchanging(name), let .merging(name): (title, detail, isBusy) = ("Syncing", name, true)
        case let .choosingLedger(name): (title, detail, needsAttention) = ("Choose a ledger", name, true)
        case .failed: (title, detail, needsAttention) = ("Last sync didn’t finish", nil, true)
        default:
            let last = sync?.lastSync
            (title, detail) = (SyncAge(last?.date).sentence, last?.peerName)
        }
    }

    var icon: some View {
        ZStack {
            // Keeps its width, so the words don't move when a sync starts.
            Image(systemName: needsAttention ? "exclamationmark.triangle" : "arrow.triangle.2.circlepath")
                .foregroundStyle(needsAttention ? AppTheme.caution : AppTheme.muted).opacity(isBusy ? 0 : 1)
            if isBusy { ProgressView().controlSize(.small) }
        }
        .accessibilityHidden(true)
    }
}

/// The Mac sidebar's sync status, which opens the sync screen.
struct SyncPill: View {
    @Environment(\.peerSync) private var sync
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let status = SyncStatus(sync)
            Button { navigation.isSyncing = true } label: {
                HStack(spacing: Space.s) {
                    status.icon
                    VStack(alignment: .leading, spacing: 0) {
                        Text(status.title).foregroundStyle(AppTheme.ink)
                        if let detail = status.detail { Text(detail).foregroundStyle(AppTheme.muted) }
                    }
                    .font(.caption).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.s).padding(.vertical, Space.s)
                .contentShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Sync now (⇧⌘S)")
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(["Sync", status.title, status.detail].compactMap { $0 }.joined(separator: ", "))
        }
    }
}

/// The same status as a Settings row's label.
struct SyncStatusRow: View {
    @Environment(\.peerSync) private var sync

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let status = SyncStatus(sync)
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync with another device")
                    Text([status.title, status.detail].compactMap { $0 }.joined(separator: " • ")).font(.subheadline).foregroundStyle(AppTheme.muted).monospacedDigit()
                }
            } icon: { status.icon }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: Previews

#if DEBUG
/// Any state, without a network. Buttons move it along the way a real sync would.
@MainActor
@Observable
private final class FakePeerSync: PeerSyncTransporting {
    var state: PeerSyncState
    var nearby: [NearbyPeer]
    var trusted: [TrustedPeer]
    var staysReady = false

    init(_ state: PeerSyncState = .searching, nearby: [NearbyPeer] = [.phone], trusted: [TrustedPeer] = [.phone]) {
        self.state = state
        self.nearby = nearby
        self.trusted = trusted
    }

    func start() {}
    func stop() {}
    func setActive(_ isActive: Bool) {}
    func connect(to peerID: String) { state = trusted.isEmpty ? .pairing(.sample) : .connecting(peerName: "iPhone 13") }
    func syncNow() { state = .connecting(peerName: "iPhone 13") }
    func confirmPairing(_ matches: Bool) {
        var request = PairingRequest.sample
        request.isConfirmed = true
        state = matches ? .pairing(request) : .searching
    }
    func choose(_ choice: LedgerChoice) { state = .merging(peerName: "iPhone 13") }
    func cancel() { state = .searching }
    func revoke(_ peerID: String) { trusted.removeAll { $0.id == peerID } }
}

private struct FakeMerging: SyncMerging {
    var backup: Date? = Date(timeIntervalSinceNow: -86_400)
    func makeEnvelope(lastKnownPeerSyncAt: Date?) async throws -> SyncEnvelope { throw SyncError.corrupted }
    func merge(_ envelope: SyncEnvelope, choice: LedgerChoice?) async throws -> SyncMergeReport { throw SyncError.corrupted }
    func latestBackupDate() async -> Date? { backup }
    func restoreLatestBackup() async throws {}
    func givenUpLedgerDate() async -> Date? { backup?.addingTimeInterval(-86_400) }
    func restoreGivenUpLedger() async throws {}
    func deleteBackups() async {}
}

extension NearbyPeer { fileprivate static let phone = NearbyPeer(id: "phone", name: "iPhone 13", isTrusted: true) }
extension TrustedPeer { fileprivate static let phone = TrustedPeer(id: "phone", name: "iPhone 13", pairedAt: .now, lastSyncedAt: Date(timeIntervalSinceNow: -250)) }
extension PairingRequest { fileprivate static let sample = PairingRequest(peerID: "phone", peerName: "iPhone 13", code: "4827") }
extension SyncMergeReport { fileprivate static let sample = SyncMergeReport(addedTransactions: 4, mergedIOUs: 1, syncedAt: .now) }

/// Light and dark, side by side.
private struct SyncPreview: View {
    let sync: FakePeerSync
    var body: some View {
        HStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in DeviceSyncView().environment(\.colorScheme, scheme) }
        }
        .environment(\.peerSync, sync).environment(\.syncMerging, FakeMerging())
    }
}

#Preview("Searching, first time", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(nearby: [], trusted: [])) }
#Preview("Searching, found", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync()) }
#Preview("Pairing", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.pairing(.sample))) }
#Preview("Exchanging", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.exchanging(peerName: "iPhone 13"))) }
#Preview("Up to date", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.upToDate(.sample, peerName: "iPhone 13"))) }
#Preview("Choosing a ledger", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.choosingLedger(peerName: "iPhone 13"))) }
#Preview("Failed", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.failed("The connection to iPhone 13 was lost, so nothing was changed. Move closer and try again."))) }
#Preview("Largest text", traits: .fixedLayout(width: 920, height: 700)) { SyncPreview(sync: FakePeerSync(.pairing(.sample))).dynamicTypeSize(.accessibility5) }
#endif
