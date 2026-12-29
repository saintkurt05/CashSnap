import CryptoKit
import Foundation
// Multipeer predates Sendable. Its objects are only created and used on the main actor here;
// the delegates below pass on what they are given and touch nothing else.
@preconcurrency import MultipeerConnectivity
import Observation
import Security
#if os(iOS)
import UIKit
#endif

/// Finds, pairs and syncs with nearby devices over local Wi-Fi.
///
/// From top to bottom: the service, one conversation with one device, the cryptography,
/// the Keychain, and Multipeer behind `PeerRadio` and `PeerLink` so tests can do without it.
@MainActor
@Observable
final class LocalPeerSyncService: PeerSyncTransporting {
    private(set) var state = PeerSyncState.idle
    private(set) var nearby: [NearbyPeer] = []
    private(set) var trusted: [TrustedPeer] {
        didSet { defaults.set(try? JSONEncoder().encode(trusted), forKey: Self.trustedKey) }
    }
    var staysReady: Bool {
        didSet { defaults.set(staysReady, forKey: Self.staysReadyKey); refresh() }
    }

    private static let trustedKey = "syncTrustedPeers"
    private static let staysReadyKey = "syncStaysReady"

    @ObservationIgnored private let merger: any SyncMerging
    @ObservationIgnored private let me: PeerCard
    @ObservationIgnored private let radio: any PeerRadio
    @ObservationIgnored private let keys: any PeerKeyStoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: SyncTiming

    @ObservationIgnored private var openScreens = 0
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var isRadioOn = false
    @ObservationIgnored private var inRange: [String: PeerCard] = [:]
    /// One at a time. Nothing may change `state` for a conversation that is no longer this one.
    @ObservationIgnored private var current: Conversation?
    /// `syncNow()` is waiting for a trusted device to appear.
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var lastMerge: Task<SyncMergeReport, any Error>?
    /// Trusted devices that said, or seemed, to have lost the key. Anyone could have sent that,
    /// so nothing is forgotten: the next tap only starts pairing, which both people must confirm.
    @ObservationIgnored private var needsPairing: Set<String> = []
    @ObservationIgnored private var incomingPairings = AttemptLimit()
    @ObservationIgnored private var outgoingPairings = AttemptLimit()

    init(merger: any SyncMerging, me: PeerCard = PeerCard(id: DeviceIdentity.id, name: DeviceIdentity.name),
         radio: (any PeerRadio)? = nil, keys: any PeerKeyStoring = KeychainPeerKeys(), defaults: UserDefaults = .standard,
         timing: SyncTiming = SyncTiming()) {
        self.merger = merger
        self.me = me.checked ?? me
        self.radio = radio ?? MultipeerRadio()
        self.keys = keys
        self.defaults = defaults
        self.timing = timing
        let known = defaults.data(forKey: Self.trustedKey).flatMap { try? JSONDecoder().decode([TrustedPeer].self, from: $0) } ?? []
        trusted = known
        staysReady = defaults.bool(forKey: Self.staysReadyKey)
        // The Keychain outlives a deleted app. A key without its device is of no use to anyone.
        keys.deleteAll(except: Set(known.map(\.id)))
        self.radio.onEvent = { [weak self] in self?.handle($0) }
        refresh()
    }

    // MARK: What the screen asks for

    func start() {
        openScreens += 1
        refresh()
    }

    func stop() {
        openScreens = max(0, openScreens - 1)
        guard openScreens == 0 else { return }
        endSearch()
        switch state {
        // Nobody is there to answer any more. A sync that is running may finish.
        case .pairing, .choosingLedger: cancel()
        case .upToDate, .failed: state = .idle
        default: break
        }
        refresh()
    }

    func setActive(_ isActive: Bool) {
        guard isActive != self.isActive else { return }
        self.isActive = isActive
        if !isActive {
            let wasSearching = search != nil
            endSearch()
            if let current, !current.isFinished {
                drop(current, saying: .left)
                if current.isVisible { state = .failed("The sync didn’t finish because CashSnap left the screen. Keep it open on both devices, then sync again.") }
            } else if wasSearching {
                state = .idle
            }
            current = nil
        }
        refresh()
    }

    func connect(to peerID: String) {
        if let current, !current.isFinished {
            // It reached us first: that is the sync the person wants.
            if !current.isVisible, current.peer.id == peerID { return show(.connecting(peerName: name(of: current.peer)), for: current) }
            // Someone unproven must not keep the person waiting.
            guard !current.isVisible else { return }
            drop(current, saying: .cancelled)
        }
        endSearch()
        guard let peer = inRange[peerID] else {
            return giveUp("That device isn’t in range any more. Open Sync in CashSnap on it, then try again.")
        }
        guard peer.version == me.version else {
            return giveUp(peer.version > me.version ? SyncError.newerVersion.localizedDescription : StopCode.newerVersion.sentence(about: name(of: peer)))
        }
        let wantsPairing = !isTrusted(peerID) || needsPairing.contains(peerID)
        if wantsPairing, !outgoingPairings.allows(within: timing.pairingWindow) {
            return giveUp(StopCode.tooManyAttempts.sentence(about: name(of: peer)))
        }
        guard let hello = try? JSONEncoder().encode(Hello(sender: me, wantsPairing: wantsPairing)),
              let link = radio.invite(peerID, hello: hello, timeout: timing.invitation) else {
            return giveUp(StopCode.timedOut.sentence(about: name(of: peer)))
        }
        let conversation = Conversation(with: peer, over: link, isInitiator: true, wantsPairing: wantsPairing, timing: timing)
        begin(conversation)
        show(.connecting(peerName: name(of: peer)), for: conversation)
    }

    func syncNow() {
        if let current, current.isVisible, !current.isFinished { return }
        guard search == nil else { return }
        guard !trusted.isEmpty else {
            return giveUp("No device is paired yet. Open Sync in CashSnap on both devices, then tap the other one when it appears.")
        }
        guard trusted.contains(where: { !needsPairing.contains($0.id) }) else {
            return giveUp("\(namesOfTrusted) must be paired again. Open Sync in CashSnap on both devices, then tap it when it appears.")
        }
        if let peer = trusted.first(where: { inRange[$0.id] != nil && !needsPairing.contains($0.id) }) { return connect(to: peer.id) }
        state = .searching
        search = Task { [weak self, limit = timing.search] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self else { return }
            giveUp("Couldn’t find \(namesOfTrusted). Open Sync in CashSnap on it, and check that both devices use the same Wi-Fi.")
        }
        refresh()
    }

    func confirmPairing(_ matches: Bool) {
        guard case var .pairing(request) = state, !request.isConfirmed, let current else { return }
        if matches {
            request.isConfirmed = true
            state = .pairing(request)
        }
        current.deliver(.answer(matches))
    }

    func choose(_ choice: LedgerChoice) {
        guard case let .choosingLedger(name) = state, let current else { return }
        state = .exchanging(peerName: name)
        current.deliver(.choice(choice))
    }

    func cancel() {
        endSearch()
        // A finished one only waits for the other side to hang up, and does that by itself.
        if let current, !current.isFinished { drop(current, saying: .cancelled) }
        current = nil
        state = .idle
        refresh()
    }

    func revoke(_ peerID: String) {
        keys.delete(peerID)
        trusted.removeAll { $0.id == peerID }
        needsPairing.remove(peerID)
        if let current, current.peer.id == peerID, !current.isFinished {
            drop(current, saying: .unpaired)
            state = .idle
        }
        refresh()
    }

    // MARK: Looking

    /// Turns the radio on or off to match what is wanted now. Safe to call at any time.
    private func refresh() {
        let isWanted = isActive && (openScreens > 0 || search != nil || current != nil || (staysReady && !trusted.isEmpty))
        if isWanted, !isRadioOn {
            isRadioOn = true
            radio.start(as: me)
        } else if !isWanted, isRadioOn {
            isRadioOn = false
            radio.stop()
            inRange = [:]
        }
        if state == .idle || state == .searching { state = isRadioOn ? .searching : .idle }
        nearby = inRange.values
            .map { NearbyPeer(id: $0.id, name: name(of: $0), isTrusted: isTrusted($0.id) && !needsPairing.contains($0.id)) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    private func handle(_ event: RadioEvent) {
        switch event {
        case let .found(peer):
            guard isRadioOn, peer.id != me.id else { return }
            inRange[peer.id] = peer
            refresh()
            if search != nil, isTrusted(peer.id), !needsPairing.contains(peer.id) { connect(to: peer.id) }
        case let .lost(peerID):
            inRange[peerID] = nil
            refresh()
        case let .invited(hello, answer):
            consider(hello, answer)
        case .failed:
            radio.stop()
            isRadioOn = false
            inRange = [:]
            nearby = []
            // Kept quiet while the screen is closed: nobody asked for anything.
            guard current == nil, openScreens > 0 || search != nil else { return }
            endSearch()
            #if os(macOS)
            let settings = "System Settings"
            #else
            let settings = "Settings"
            #endif
            state = .failed("CashSnap can’t look for devices. Turn it on in \(settings) > Privacy & Security > Local Network, then try again.")
        }
    }

    /// Someone wants to talk. What they say about themselves isn't proven yet.
    private func consider(_ data: Data, _ answer: (Bool) -> (any PeerLink)?) {
        func refuse() { _ = answer(false) }
        guard isActive, isRadioOn, data.count <= Greeting.maximumBytes, let hello = try? JSONDecoder().decode(Hello.self, from: data),
              let peer = hello.sender.checked, peer.id != me.id, peer.version == me.version else { return refuse() }
        // With the sync screen closed, only a device that says it is paired gets as far as having to prove it.
        guard openScreens > 0 || (isTrusted(peer.id) && !hello.wantsPairing) else { return refuse() }

        var isExpected = false
        if let current, !current.isFinished {
            // Both people tapped at once. Both devices reach the same answer: the lower id leads.
            guard current.isInitiator, !current.isOpen, current.peer.id == peer.id, me.id > peer.id else { return refuse() }
            current.hangUp()
            isExpected = true
        }
        guard let link = answer(true) else { return }
        let conversation = Conversation(with: peer, over: link, isInitiator: false, wantsPairing: hello.wantsPairing, timing: timing)
        begin(conversation)
        if isExpected { show(.connecting(peerName: name(of: peer)), for: conversation) }
    }

    private func isTrusted(_ peerID: String) -> Bool { trusted.contains { $0.id == peerID } }
    private func name(of peer: PeerCard) -> String { trusted.first { $0.id == peer.id }?.name ?? peer.name }
    private var namesOfTrusted: String { trusted.count == 1 ? trusted[0].name : "your other device" }

    /// Nothing was started, and this is why.
    private func giveUp(_ sentence: String) {
        endSearch()
        state = .failed(sentence)
        refresh()
    }

    private func endSearch() {
        search?.cancel()
        search = nil
    }

    // MARK: One conversation, from hello to goodbye

    private func begin(_ conversation: Conversation) {
        current = conversation
        refresh()
        Task {
            do {
                try await converse(conversation)
            } catch {
                fail(conversation, error)
            }
            if current === conversation { current = nil }
            refresh()
        }
    }

    private func converse(_ conversation: Conversation) async throws {
        do {
            try await conversation.waitUntilOpen()
        } catch Halt.lost where conversation.isInitiator {
            // Turned down. Perhaps the other person tapped at the same time and leads: give their invitation a moment.
            if me.id > conversation.peer.id { try? await Task.sleep(for: timing.crossing) }
            throw Halt.told(.timedOut)
        }
        var secret: SymmetricKey?
        if conversation.wantsPairing {
            secret = try await pair(conversation)
        } else if isTrusted(conversation.peer.id) {
            secret = await Self.secret(for: conversation.peer.id, in: keys)
        }
        guard let secret else { throw Halt.local(.unpaired) }
        try await conversation.authenticate(as: me, with: secret)
        try await sync(conversation)
    }

    private func show(_ new: PeerSyncState, for conversation: Conversation) {
        guard current === conversation else { return }
        conversation.isVisible = true
        endSearch()
        state = new
    }

    /// Ends it from this side and tells the other one why.
    private func drop(_ conversation: Conversation, saying code: StopCode) {
        if current === conversation { current = nil }
        conversation.end(saying: code)
    }

    private func fail(_ conversation: Conversation, _ error: any Error) {
        guard current === conversation else { return conversation.hangUp() }
        guard !conversation.isFinished else { return conversation.hangUp() }
        let peerName = name(of: conversation.peer)
        let sentence: String
        switch error {
        case let Halt.told(code):
            sentence = code.sentence(about: peerName)
            conversation.hangUp()
        case let Halt.local(code):
            sentence = code == .declined
                ? "Pairing stopped, and nothing was shared. Try again when both screens show the same code."
                : code.sentence(about: peerName)
            conversation.end(saying: code)
        case let error as SyncError:
            // Can only come after the question: a ledger was replaced on the other side meanwhile.
            sentence = error == .separateLedgers ? "The ledgers changed during the sync. Nothing was changed here. Sync again." : error.localizedDescription
            conversation.end(saying: StopCode(error))
        case Halt.lost:
            sentence = "The connection to \(peerName) was lost. Your entries are safe. Bring the devices closer, then sync again."
            conversation.hangUp()
        default:
            sentence = "The sync couldn’t finish, so nothing was changed here. Try again."
            conversation.end(saying: .failed)
        }
        // Only a device that was reached can be out of step. The person decides what to do about it.
        switch error {
        case Halt.told(.unpaired), Halt.local(.unpaired):
            if conversation.isInitiator || conversation.isAuthenticated, isTrusted(conversation.peer.id) { needsPairing.insert(conversation.peer.id) }
        default: break
        }
        if conversation.isVisible { state = .failed(sentence) }
    }

    // MARK: Pairing

    /// Both devices agree on a new secret, and two people check that nobody sits in between.
    ///
    /// The side that starts commits to its key and nonce before it sees the other's, so neither side, nor anyone in
    /// the middle, can search for a key that gives a wanted code. One guess in 10,000 is left, and guesses are limited.
    private func pair(_ conversation: Conversation) async throws -> SymmetricKey {
        let peer = conversation.peer
        if !conversation.isInitiator, !incomingPairings.allows(within: timing.pairingWindow) { throw Halt.local(.tooManyAttempts) }
        // Counted from here, before any code is on screen: giving up early must not buy another guess.
        if conversation.isInitiator { outgoingPairings.count() } else { incomingPairings.count() }

        let mine = PairingShare()
        let theirs: PairingShare.Public
        if conversation.isInitiator {
            try conversation.say(.commit(mine.public.commitment(by: me)))
            guard case let .share(share) = try await conversation.hear() else { throw Halt.local(.damaged) }
            theirs = share
            try conversation.say(.share(mine.public))
        } else {
            guard case let .commit(commitment) = try await conversation.hear() else { throw Halt.local(.damaged) }
            try conversation.say(.share(mine.public))
            guard case let .share(share) = try await conversation.hear(), share.commitment(by: peer) == commitment else { throw Halt.local(.damaged) }
            theirs = share
        }
        let agreement = try PairingAgreement(mine: mine, theirs: theirs, me: me, peer: peer, isInitiator: conversation.isInitiator)
        show(.pairing(PairingRequest(peerID: peer.id, peerName: peer.name, code: agreement.code)), for: conversation)
        try await conversation.confirmBothSides(agreement)

        do { try keys.save(agreement.secret, for: peer.id) } catch { throw Halt.local(.noKeychain) }
        trusted.removeAll { $0.id == peer.id }
        trusted.append(TrustedPeer(id: peer.id, name: peer.name, pairedAt: .now))
        needsPairing.remove(peer.id)
        if conversation.isInitiator { outgoingPairings.clear() } else { incomingPairings.clear() }
        refresh()
        return agreement.secret
    }

    // MARK: Syncing

    /// Starter: send, take the answer, confirm. Other side: merge, answer, wait for the confirmation.
    ///
    /// Only the starter's person is ever asked which ledger to keep, and the answer always travels with that ledger.
    /// The starter merges what the other side has *after* applying the choice, never its earlier copy. So whichever
    /// ledger loses is the only one replaced, and a connection lost halfway can't make the two change places.
    private func sync(_ conversation: Conversation) async throws {
        let peerName = name(of: conversation.peer)
        show(.exchanging(peerName: peerName), for: conversation)
        let report: SyncMergeReport

        if conversation.isInitiator {
            var choice: LedgerChoice?
            try await sendLedger(to: conversation, choice: nil)
            var answer = try await conversation.message(.ledger, .question)
            if answer.kind == .question {
                show(.choosingLedger(peerName: peerName), for: conversation)
                choice = try await conversation.chosenLedger()
                try await sendLedger(to: conversation, choice: choice)
                answer = try await conversation.message(.ledger)
            }
            show(.merging(peerName: peerName), for: conversation)
            report = try await merge(answer.body.dropFirst(), from: conversation, choice: choice)
            try await conversation.send(.done)
        } else {
            let first = try await conversation.message(.ledger).body
            guard first.first == Self.byte(for: nil) else { throw Halt.local(.damaged) }
            show(.merging(peerName: peerName), for: conversation)
            do {
                report = try await merge(first.dropFirst(), from: conversation, choice: nil)
            } catch SyncError.separateLedgers {
                try await conversation.send(.question)
                show(.exchanging(peerName: peerName), for: conversation)
                let second = try await conversation.message(.ledger).body
                let options: [LedgerChoice] = [.keepMine, .keepTheirs]
                guard let theirs = options.first(where: { Self.byte(for: $0) == second.first }) else { throw Halt.local(.damaged) }
                show(.merging(peerName: peerName), for: conversation)
                report = try await merge(second.dropFirst(), from: conversation, choice: theirs.fromTheOtherSide)
            }
            try await sendLedger(to: conversation, choice: nil)
            _ = try await conversation.message(.done)
        }

        guard current === conversation else { return conversation.hangUp() }
        if let index = trusted.firstIndex(where: { $0.id == conversation.peer.id }) { trusted[index].lastSyncedAt = report.syncedAt }
        conversation.isFinished = true
        show(.upToDate(report, peerName: peerName), for: conversation)
        // Hanging up at once could lose the confirmation on its way out.
        if conversation.isInitiator { await conversation.waitForGoodbye() }
        conversation.hangUp()
    }

    private static func byte(for choice: LedgerChoice?) -> UInt8 {
        switch choice {
        case nil: 0
        case .keepMine: 1
        case .keepTheirs: 2
        }
    }

    private func sendLedger(to conversation: Conversation, choice: LedgerChoice?) async throws {
        _ = await lastMerge?.result
        let lastSync = trusted.first { $0.id == conversation.peer.id }?.lastSyncedAt
        let envelope = try await merger.makeEnvelope(lastKnownPeerSyncAt: lastSync)
        try await conversation.send(.ledger, Data([Self.byte(for: choice)]) + Self.pack(envelope))
    }

    private func merge(_ data: Data, from conversation: Conversation, choice: LedgerChoice?) async throws -> SyncMergeReport {
        let envelope = try await Self.unpack(data)
        guard envelope.senderDeviceID == conversation.peer.id else { throw SyncError.corrupted }
        // An earlier merge may still be saving after its conversation was cancelled.
        _ = await lastMerge?.result
        try await conversation.checkStillWanted()
        #if os(iOS)
        // Leaving the app now would freeze the merge halfway. It would be undone, but it is better finished.
        let extraTime = ExtraTime()
        defer { extraTime.end() }
        #endif
        // Its own task, so nothing that happens to the conversation can stop it halfway.
        let merging = Task { [merger] in try await merger.merge(envelope, choice: choice) }
        lastMerge = merging
        return try await merging.value
    }

    // Kept off the main thread: a big ledger takes a moment, and the Keychain may too.
    @concurrent private static func pack(_ envelope: SyncEnvelope) async throws -> Data { try envelope.compressed() }
    @concurrent private static func unpack(_ data: Data) async throws -> SyncEnvelope { try SyncEnvelope(compressed: Data(data)) }
    @concurrent private static func secret(for peerID: String, in keys: any PeerKeyStoring) async -> SymmetricKey? { keys.secret(for: peerID) }
}

/// How long to wait for what. Tests use shorter ones.
struct SyncTiming: Sendable {
    /// For the other device to pick up.
    var invitation = Duration.seconds(15)
    /// For each step that needs no person.
    var handshake = Duration.seconds(10)
    /// For the other invitation, when both people tapped at once.
    var crossing = Duration.seconds(3)
    /// For two people to compare codes.
    var pairing = Duration.seconds(120)
    /// Pairings are limited to a few in this time.
    var pairingWindow = Duration.seconds(300)
    /// `syncNow()` gives up looking.
    var search = Duration.seconds(30)
    /// A sign of life is sent this often, and missed after `silence`.
    var pulse = Duration.seconds(5)
    var silence = Duration.seconds(20)
    /// For the person to choose a ledger, and for any one answer, however alive the other side is.
    var choosing = Duration.seconds(240)
    var answer = Duration.seconds(300)
    /// For the last message to arrive before hanging up.
    var goodbye = Duration.seconds(2)
}

/// At most five pairings per window, so a one in 10,000 guess stays one.
private struct AttemptLimit {
    private var attempts: [ContinuousClock.Instant] = []

    mutating func allows(within window: Duration) -> Bool {
        attempts.removeAll { $0.duration(to: .now) > window }
        return attempts.count < 5
    }
    mutating func count() { attempts.append(.now) }
    mutating func clear() { attempts = [] }
}

// MARK: - Messages

/// What a device tells anyone nearby about itself. Nothing here is secret, and nothing is proof.
struct PeerCard: Codable, Hashable, Sendable {
    static let currentVersion = 1
    var version = currentVersion
    var id: String
    var name: String

    /// Nil when it makes no sense. The name ends up on screen, so it is cut down to something harmless.
    var checked: PeerCard? {
        guard UUID(uuidString: id)?.uuidString == id else { return nil }
        let plain = String(name.unicodeScalars.filter { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == " ") }.prefix(20))
            .trimmingCharacters(in: .whitespaces)
        return PeerCard(version: version, id: id, name: plain.isEmpty ? "Other device" : plain)
    }
}

/// Travels with the invitation.
private struct Hello: Codable {
    var sender: PeerCard
    var wantsPairing: Bool
}

/// Everything said before there is a key.
private enum Greeting: Codable {
    static let maximumBytes = 1024

    case commit(Data)
    case share(PairingShare.Public)
    case confirm(Data)
    case challenge(Data)
    case proof(nonce: Data, code: Data)
    case answer(Data)
    case stop(StopCode)
}

/// Everything said once both sides have proven themselves, always sealed.
private enum MessageKind: UInt8 {
    case ledger = 1, question, done, working, stop

    var maximumBytes: Int { self == .ledger ? SyncEnvelope.maximumBytes + 1 : 64 }
}

/// Why a device stopped, without details. Raw values travel between versions: never reuse one.
private enum StopCode: String, Codable {
    case cancelled, declined, unpaired, tooManyAttempts, noKeychain, left, timedOut
    case damaged, newerVersion, unusable, oversold, notSaved, failed

    init(_ error: SyncError) {
        self = switch error {
        case .corrupted: .damaged
        case .newerVersion: .newerVersion
        case .unusable: .unusable
        case .oversold: .oversold
        case .notSaved: .notSaved
        case .separateLedgers, .noBackup: .failed
        }
    }

    /// For the person whose own device did nothing wrong. This side may already have merged, so none of these
    /// says that nothing was changed.
    func sentence(about name: String) -> String {
        switch self {
        case .cancelled: "The sync was cancelled on \(name). Sync again when both are ready."
        case .declined: "The codes didn’t match, says \(name). Nothing was shared. Try pairing again."
        case .unpaired: "\(name) and this device no longer recognize each other. Open Sync on both, then tap \(name) to pair again."
        case .tooManyAttempts: "There were too many tries to pair. Wait five minutes, then try again."
        case .noKeychain: "The pairing couldn’t be saved in the Keychain. Unlock both devices, then pair again."
        case .left: "CashSnap was closed on \(name). Keep it open on both devices, then sync again."
        case .timedOut: "\(name) didn’t answer. Open Sync in CashSnap on it, then try again."
        case .damaged: "Something arrived damaged on the way between this device and \(name). Sync again."
        case .newerVersion: "\(name) has an older version of CashSnap. Update it, then sync again."
        case .unusable: "\(name) couldn’t use the data from this device. Its screen says why."
        case .oversold: "Together, both devices sold more of a coin than you had. \(name) says which one. Correct a sale, then sync again."
        case .notSaved: "\(name) couldn’t save the sync. Free up storage on it, then sync again."
        case .failed: "The sync couldn’t finish on \(name). Try again."
        }
    }
}

private enum Halt: Error {
    /// This device stopped, and the other one should know.
    case local(StopCode)
    /// The other device stopped.
    case told(StopCode)
    /// The connection is gone.
    case lost
}

// MARK: - Conversation

/// One connection to one device. Everything that happens lines up in one inbox, and every wait has an end.
@MainActor
private final class Conversation {
    enum Input {
        case opened, frame(Data), answer(Bool), choice(LedgerChoice)
    }

    let peer: PeerCard
    let isInitiator: Bool
    let wantsPairing: Bool
    /// The person asked for it, or it has proven itself, or a pairing code is on screen. Until then it changes nothing here.
    var isVisible = false
    /// The result is on screen. Only the goodbye is left.
    var isFinished = false
    private(set) var isOpen = false
    var isAuthenticated: Bool { seal != nil }

    private let link: any PeerLink
    private let timing: SyncTiming
    private var inbox: [Input] = []
    private var waiter: CheckedContinuation<Void, Never>?
    /// Ended here. Nothing more is sent or read.
    private var isOver = false
    /// Ended there. What already arrived is still read.
    private var isClosed = false
    private var waitingBytes = 0
    private var seal: SessionSeal?
    /// Frames are numbered, so nothing else may go out while a large message is being sealed.
    private var isSealing = false

    init(with peer: PeerCard, over link: any PeerLink, isInitiator: Bool, wantsPairing: Bool, timing: SyncTiming) {
        self.peer = peer
        self.link = link
        self.isInitiator = isInitiator
        self.wantsPairing = wantsPairing
        self.timing = timing
        link.onEvent = { [weak self] in self?.handle($0) }
    }

    // MARK: Inbox

    private func handle(_ event: LinkEvent) {
        guard !isOver, !isClosed else { return }
        switch event {
        case .opened: open()
        case let .frame(data):
            open()
            // A stranger gets room for a few small messages, a proven device for one ledger.
            waitingBytes += data.count
            guard waitingBytes <= (isAuthenticated ? SyncEnvelope.maximumBytes + 4 * SessionSeal.chunk : 8 * Greeting.maximumBytes) else {
                inbox = []
                isClosed = true
                link.close()
                return wake()
            }
            deliver(.frame(data))
        case .closed:
            isClosed = true
            wake()
        }
    }

    private func open() {
        guard !isOpen else { return }
        isOpen = true
        deliver(.opened)
    }

    func deliver(_ input: Input) {
        inbox.append(input)
        wake()
    }

    private func wake() {
        waiter?.resume()
        waiter = nil
    }

    private func next(within limit: Duration) async throws -> Input {
        if inbox.isEmpty, !isOver, !isClosed {
            let timer = Task { [weak self] in
                try? await Task.sleep(for: limit)
                if !Task.isCancelled { self?.wake() }
            }
            await withCheckedContinuation { waiter = $0 }
            timer.cancel()
        }
        if isOver { throw Halt.lost }
        guard !inbox.isEmpty else { throw isClosed ? Halt.lost : Halt.local(.timedOut) }
        let input = inbox.removeFirst()
        if case let .frame(data) = input { waitingBytes -= data.count }
        return input
    }

    func waitUntilOpen() async throws {
        let limit = isInitiator ? timing.invitation + timing.crossing : timing.handshake
        guard case .opened = try await next(within: limit) else { throw Halt.local(.damaged) }
    }

    // MARK: Ending

    func hangUp() {
        guard !isOver else { return }
        isOver = true
        link.close()
        wake()
    }

    /// Says why, then hangs up as soon as that had time to arrive.
    func end(saying code: StopCode) {
        guard !isOver else { return }
        guard isOpen, !isClosed, !isSealing else { return hangUp() }
        if seal != nil {
            if let frame = try? seal?.seal(.stop, Data(code.rawValue.utf8)) { try? link.send(frame) }
        } else {
            try? say(.stop(code))
        }
        isOver = true
        wake()
        Task { [link, timing] in
            try? await Task.sleep(for: timing.goodbye)
            link.close()
        }
    }

    /// The other side hangs up once it has the last message.
    func waitForGoodbye() async {
        let end = ContinuousClock.now + timing.goodbye
        while ContinuousClock.now < end, (try? await next(within: timing.goodbye)) != nil {}
    }

    // MARK: Before there is a key

    func say(_ greeting: Greeting) throws {
        guard !isOver, !isClosed else { throw Halt.lost }
        try link.send(JSONEncoder().encode(greeting))
    }

    func hear() async throws -> Greeting {
        while true {
            if case let .frame(data) = try await next(within: timing.handshake) { return try read(data) }
        }
    }

    private func read(_ data: Data) throws -> Greeting {
        guard data.count <= Greeting.maximumBytes, let greeting = try? JSONDecoder().decode(Greeting.self, from: data) else { throw Halt.local(.damaged) }
        if case let .stop(code) = greeting { throw Halt.told(code) }
        return greeting
    }

    /// Returns once this person and the other one have both said that the codes match.
    func confirmBothSides(_ agreement: PairingAgreement) async throws {
        let end = ContinuousClock.now + timing.pairing
        var isMineGiven = false, isTheirsGiven = false
        while !(isMineGiven && isTheirsGiven) {
            switch try await next(within: max(.zero, ContinuousClock.now.duration(to: end))) {
            case .answer(true):
                try say(.confirm(agreement.confirmation(byInitiator: isInitiator)))
                isMineGiven = true
            case .answer(false): throw Halt.local(.declined)
            case let .frame(data):
                guard case let .confirm(code) = try read(data), !isTheirsGiven,
                      agreement.isConfirmation(code, byInitiator: !isInitiator) else { throw Halt.local(.damaged) }
                isTheirsGiven = true
            case .opened, .choice: break
            }
        }
    }

    /// Each side proves that it holds the pair's secret, over nonces from both. Ids alone can be copied by anyone.
    func authenticate(as me: PeerCard, with secret: SymmetricKey) async throws {
        let nonce = Data.randomNonce()
        if isInitiator {
            try say(.challenge(nonce))
            guard case let .proof(theirNonce, code) = try await hear() else { throw Halt.local(.damaged) }
            let session = try SessionKeys(secret: secret, initiator: me.id, responder: peer.id, initiatorNonce: nonce, responderNonce: theirNonce)
            guard session.isProof(code, byInitiator: false) else { throw Halt.local(.unpaired) }
            try say(.answer(session.proof(byInitiator: true)))
            seal = session.seal(forInitiator: true)
        } else {
            guard case let .challenge(theirNonce) = try await hear() else { throw Halt.local(.damaged) }
            let session = try SessionKeys(secret: secret, initiator: peer.id, responder: me.id, initiatorNonce: theirNonce, responderNonce: nonce)
            try say(.proof(nonce: nonce, code: session.proof(byInitiator: false)))
            guard case let .answer(code) = try await hear() else { throw Halt.local(.damaged) }
            guard session.isProof(code, byInitiator: true) else { throw Halt.local(.unpaired) }
            seal = session.seal(forInitiator: false)
        }
        // Tells a busy device from one that is gone.
        Task { [weak self, pulse = timing.pulse] in
            while let self, !self.isOver, !self.isClosed {
                if !self.isSealing, let frame = try? self.seal?.seal(.working, Data()) { try? self.link.send(frame) }
                try? await Task.sleep(for: pulse)
            }
        }
    }

    // MARK: Sealed

    func send(_ kind: MessageKind, _ body: Data = Data()) async throws {
        guard !isOver, !isClosed, var sealing = seal else { throw Halt.lost }
        guard body.count <= kind.maximumBytes else { throw SyncError.unusable("This ledger is too large to sync. Use Back up in Settings to move it instead.") }
        isSealing = true
        defer { isSealing = false }
        let (frames, sent) = try await SessionSeal.sealAll(kind, body, with: sealing)
        sealing.sent = sent
        seal?.sent = sealing.sent
        guard !isOver, !isClosed else { throw Halt.lost }
        for frame in frames { try link.send(frame) }
    }

    /// The next whole message, which must be one of these.
    func message(_ expected: MessageKind...) async throws -> (kind: MessageKind, body: Data) {
        let end = ContinuousClock.now + timing.answer
        while ContinuousClock.now < end {
            guard case let .frame(frame) = try await next(within: timing.silence) else { continue }
            guard let first = try await unseal(frame) else { continue }
            guard expected.contains(first.kind) else { throw Halt.local(.damaged) }
            var body = first.body, isLast = first.isLast
            while !isLast {
                guard ContinuousClock.now < end else { throw Halt.local(.timedOut) }
                guard case let .frame(frame) = try await next(within: timing.silence) else { continue }
                guard let part = try await unseal(frame), part.kind == first.kind, !part.body.isEmpty,
                      body.count + part.body.count <= first.kind.maximumBytes else { throw Halt.local(.damaged) }
                body.append(part.body)
                isLast = part.isLast
            }
            return (first.kind, body)
        }
        throw Halt.local(.timedOut)
    }

    /// The person's answer. The other side is watched meanwhile, so the question goes away if it does.
    func chosenLedger() async throws -> LedgerChoice {
        let end = ContinuousClock.now + timing.choosing
        while ContinuousClock.now < end {
            switch try await next(within: min(timing.silence, ContinuousClock.now.duration(to: end))) {
            case let .choice(choice): return choice
            case let .frame(frame): guard try await unseal(frame) == nil else { throw Halt.local(.damaged) }
            case .opened, .answer: break
            }
        }
        throw Halt.local(.timedOut)
    }

    /// A cancel that arrived together with the data still counts.
    func checkStillWanted() async throws {
        while case let .frame(frame)? = inbox.first {
            _ = try await next(within: .zero)
            guard try await unseal(frame) == nil else { throw Halt.local(.damaged) }
        }
        if isOver { throw Halt.lost }
    }

    /// Nil for a sign of life.
    private func unseal(_ frame: Data) async throws -> SessionSeal.Part? {
        guard let sealing = seal else { throw Halt.lost }
        let part = try await SessionSeal.open(frame, with: sealing)
        if isOver { throw Halt.lost }
        guard let part else { throw Halt.local(.damaged) }
        seal?.received += 1
        guard part.body.count <= part.kind.maximumBytes else { throw Halt.local(.damaged) }
        switch part.kind {
        case .working: return nil
        case .stop: throw Halt.told(StopCode(rawValue: String(decoding: part.body, as: UTF8.self)) ?? .failed)
        default: return part
        }
    }
}

// MARK: - Cryptography

private extension Data {
    static func randomNonce() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    /// Joins parts so that no two different lists give the same bytes.
    static func joined(_ parts: [Data]) -> Data {
        parts.reduce(into: Data()) { result, part in
            Swift.withUnsafeBytes(of: UInt32(part.count).bigEndian) { result.append(contentsOf: $0) }
            result.append(part)
        }
    }
}

/// One side's part of a pairing, used once.
private struct PairingShare {
    struct Public: Codable, Equatable {
        var key: Data
        var nonce: Data

        func commitment(by sender: PeerCard) -> Data {
            Data(SHA256.hash(data: Data.joined([Data("pitaka-pair-commit-1".utf8), Data(sender.id.utf8), Data(sender.name.utf8), key, nonce])))
        }
    }

    let privateKey = Curve25519.KeyAgreement.PrivateKey()
    let `public`: Public

    init() { `public` = Public(key: privateKey.publicKey.rawRepresentation, nonce: .randomNonce()) }
}

/// What both sides know once keys were exchanged. A different key anywhere gives a different code.
private struct PairingAgreement {
    let code: String
    let secret: SymmetricKey
    private let confirmationKey: SymmetricKey

    init(mine: PairingShare, theirs: PairingShare.Public, me: PeerCard, peer: PeerCard, isInitiator: Bool) throws {
        guard theirs.nonce.count == 32, theirs != mine.public, let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs.key),
              let shared = try? mine.privateKey.sharedSecretFromKeyAgreement(with: key) else { throw Halt.local(.damaged) }
        let own = [Data(me.id.utf8), Data(me.name.utf8), mine.public.key, mine.public.nonce]
        let other = [Data(peer.id.utf8), Data(peer.name.utf8), theirs.key, theirs.nonce]
        let transcript = Data(SHA256.hash(data: Data.joined([Data("pitaka-pair-1".utf8)] + (isInitiator ? own + other : other + own))))

        // 64 bits down to 10,000 values: the bias is far too small to matter.
        let number = SHA256.hash(data: Data("code".utf8) + transcript).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 10_000
        let digits = String(number)
        code = String(repeating: "0", count: 4 - digits.count) + digits
        secret = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data("pair secret".utf8), outputByteCount: 32)
        confirmationKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data("confirmation".utf8), outputByteCount: 32)
    }

    func confirmation(byInitiator: Bool) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data([byInitiator ? 1 : 2]), using: confirmationKey)) }
    func isConfirmation(_ code: Data, byInitiator: Bool) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: Data([byInitiator ? 1 : 2]), using: confirmationKey)
    }
}

/// Keys for one session, bound to the pair's secret, both ids, both nonces and who started.
private struct SessionKeys {
    private let proofKey: SymmetricKey
    private let fromInitiator: SymmetricKey
    private let fromResponder: SymmetricKey

    init(secret: SymmetricKey, initiator: String, responder: String, initiatorNonce: Data, responderNonce: Data) throws {
        guard initiatorNonce.count == 32, responderNonce.count == 32 else { throw Halt.local(.damaged) }
        func key(_ purpose: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, salt: initiatorNonce + responderNonce,
                                   info: Data.joined(["pitaka-session-1", purpose, initiator, responder].map { Data($0.utf8) }), outputByteCount: 32)
        }
        proofKey = key("proof")
        fromInitiator = key("initiator to responder")
        fromResponder = key("responder to initiator")
    }

    func proof(byInitiator: Bool) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data([byInitiator ? 1 : 2]), using: proofKey)) }
    func isProof(_ code: Data, byInitiator: Bool) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: Data([byInitiator ? 1 : 2]), using: proofKey)
    }
    func seal(forInitiator: Bool) -> SessionSeal {
        SessionSeal(sending: forInitiator ? fromInitiator : fromResponder, receiving: forInitiator ? fromResponder : fromInitiator)
    }
}

/// Seals frames with AES-GCM. The frame's number is the nonce and never travels: a frame that is repeated, missing,
/// out of order, or sent back to its sender doesn't open.
private struct SessionSeal: Sendable {
    /// Multipeer takes larger messages, but small ones can be checked, and refused, one by one.
    static let chunk = 256 * 1024
    /// A kind, a last-part flag and the tag come on top.
    static let maximumFrame = chunk + 2 + 16

    struct Part: Sendable {
        var kind: MessageKind
        var isLast: Bool
        var body: Data
    }

    let sending: SymmetricKey
    let receiving: SymmetricKey
    var sent: UInt64 = 0
    var received: UInt64 = 0

    mutating func seal(_ kind: MessageKind, _ body: Data, isLast: Bool = true) throws -> Data {
        let box = try AES.GCM.seal(Data([kind.rawValue, isLast ? 1 : 0]) + body, using: sending, nonce: Self.nonce(sent))
        sent += 1
        return Data(box.ciphertext) + box.tag
    }

    private static func nonce(_ number: UInt64) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.bigEndian) { Data($0) })
    }

    @concurrent static func sealAll(_ kind: MessageKind, _ body: Data, with seal: SessionSeal) async throws -> (frames: [Data], sent: UInt64) {
        var seal = seal, frames: [Data] = [], start = body.startIndex
        repeat {
            let end = min(start + chunk, body.endIndex)
            try frames.append(seal.seal(kind, body[start..<end], isLast: end == body.endIndex))
            start = end
        } while start < body.endIndex
        return (frames, seal.sent)
    }

    /// Nil when it isn't exactly the next frame from the other side.
    @concurrent static func open(_ frame: Data, with seal: SessionSeal) async throws -> Part? {
        guard (18...maximumFrame).contains(frame.count),
              let box = try? AES.GCM.SealedBox(nonce: nonce(seal.received), ciphertext: frame.dropLast(16), tag: frame.suffix(16)),
              let plain = try? AES.GCM.open(box, using: seal.receiving),
              let kind = MessageKind(rawValue: plain[plain.startIndex]) else { return nil }
        return Part(kind: kind, isLast: plain[plain.startIndex + 1] == 1, body: Data(plain.dropFirst(2)))
    }
}

// MARK: - Keys

protocol PeerKeyStoring: Sendable {
    func save(_ secret: SymmetricKey, for peerID: String) throws
    func secret(for peerID: String) -> SymmetricKey?
    func delete(_ peerID: String)
    func deleteAll(except peerIDs: Set<String>)
}

/// One Keychain item per paired device, never synced to iCloud and readable only while the device is unlocked.
///
/// The Mac's data protection keychain needs an application identifier, which a build signed by a free team doesn't
/// always carry. The login keychain takes over then: encrypted with the login password, and open to this app alone.
struct KeychainPeerKeys: PeerKeyStoring {
    struct Failure: Error { let status: OSStatus }
    var service = (Bundle.main.bundleIdentifier ?? "Pitaka") + ".sync-peer"

    func save(_ secret: SymmetricKey, for peerID: String) throws {
        delete(peerID)
        var status = errSecMissingEntitlement
        for keychain in Self.keychains where status == errSecMissingEntitlement {
            status = SecItemAdd(query(peerID, in: keychain).merging([
                kSecValueData: secret.withUnsafeBytes { Data($0) },
                kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            ]) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func secret(for peerID: String) -> SymmetricKey? {
        for keychain in Self.keychains {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query(peerID, in: keychain).merging([kSecReturnData: true]) { $1 } as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data, data.count == 32 { return SymmetricKey(data: data) }
        }
        return nil
    }

    func delete(_ peerID: String) {
        for keychain in Self.keychains { SecItemDelete(query(peerID, in: keychain) as CFDictionary) }
    }

    func deleteAll(except peerIDs: Set<String>) {
        for keychain in Self.keychains {
            var result: CFTypeRef?
            let everything = query(nil, in: keychain).merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 }
            guard SecItemCopyMatching(everything as CFDictionary, &result) == errSecSuccess, let items = result as? [[CFString: Any]] else { continue }
            for case let peerID as String in items.map({ $0[kSecAttrAccount] as Any }) where !peerIDs.contains(peerID) { delete(peerID) }
        }
    }

    /// What tells one keychain from another in a query, best first.
    private static var keychains: [[CFString: Any]] {
        #if os(macOS)
        [[kSecUseDataProtectionKeychain: true], [kSecUseDataProtectionKeychain: false]]
        #else
        [[:]]
        #endif
    }

    private func query(_ peerID: String?, in keychain: [CFString: Any]) -> [CFString: Any] {
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrSynchronizable: false]
        query[kSecAttrAccount] = peerID
        return query.merging(keychain) { $1 }
    }
}

// MARK: - Radio

/// Finds devices and opens links to them. Multipeer in the app, plain memory in tests.
@MainActor
protocol PeerRadio: AnyObject {
    var onEvent: ((RadioEvent) -> Void)? { get set }
    func start(as me: PeerCard)
    /// Links that are open stay open.
    func stop()
    /// Nil when that device isn't in range.
    func invite(_ peerID: String, hello: Data, timeout: Duration) -> (any PeerLink)?
}

enum RadioEvent {
    case found(PeerCard)
    case lost(String)
    /// Call `answer` once. True gives the link.
    case invited(hello: Data, answer: (Bool) -> (any PeerLink)?)
    case failed
}

/// A reliable, ordered connection to one device.
@MainActor
protocol PeerLink: AnyObject {
    var onEvent: ((LinkEvent) -> Void)? { get set }
    func send(_ frame: Data) throws
    func close()
}

enum LinkEvent: Sendable {
    case opened, frame(Data), closed
}

/// Advertises and browses at the same time, so either device can start.
@MainActor
private final class MultipeerRadio: PeerRadio {
    /// Matches `NSBonjourServices` in Info.plist.
    static let service = "cashsnap-sync"
    var onEvent: ((RadioEvent) -> Void)?

    private var myself = MCPeerID(displayName: "CashSnap")
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var ears: RadioEars?
    /// Tells late news from before a restart apart.
    private var run: UUID?
    private var found: [String: MCPeerID] = [:]

    func start(as me: PeerCard) {
        stop()
        // Multipeer shows this name to everyone in range, so it says nothing about the person.
        myself = MCPeerID(displayName: "CashSnap")
        let run = UUID()
        self.run = run
        let ears = RadioEars { [weak self] event in
            // On the main queue rather than in a task, which wouldn't keep the order.
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.run == run { self?.handle(event) } } }
        }
        self.ears = ears
        let advertiser = MCNearbyServiceAdvertiser(peer: myself, discoveryInfo: ["v": String(me.version), "id": me.id, "name": me.name], serviceType: Self.service)
        let browser = MCNearbyServiceBrowser(peer: myself, serviceType: Self.service)
        advertiser.delegate = ears
        browser.delegate = ears
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
        (self.advertiser, self.browser) = (advertiser, browser)
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        (advertiser, browser, ears, run, found) = (nil, nil, nil, nil, [:])
    }

    func invite(_ peerID: String, hello: Data, timeout: Duration) -> (any PeerLink)? {
        guard let browser, let peer = found[peerID] else { return nil }
        let link = MultipeerLink(from: myself, to: peer)
        browser.invitePeer(peer, to: link.session, withContext: hello, timeout: TimeInterval(timeout.components.seconds))
        return link
    }

    private func handle(_ event: RadioEars.Event) {
        switch event {
        case let .found(peer, info):
            guard let id = info?["id"], let name = info?["name"], let version = info?["v"].flatMap({ Int($0) }),
                  let card = PeerCard(version: version, id: id, name: name).checked else { return }
            // The newest wins: after a restart, the old entry can linger for a while.
            found[id] = peer
            onEvent?(.found(card))
        case let .lost(peer):
            guard let id = found.first(where: { $0.value == peer })?.key else { return }
            found[id] = nil
            onEvent?(.lost(id))
        case let .invited(peer, hello, reply):
            guard let hello, let onEvent else { return reply(false, nil) }
            onEvent(.invited(hello: hello) { [myself] isWelcome in
                guard isWelcome else { reply(false, nil); return nil }
                let link = MultipeerLink(from: myself, to: peer)
                reply(true, link.session)
                return link
            })
        case .failed:
            onEvent?(.failed)
        }
    }
}

/// Multipeer calls back on a queue of its own. This only passes things on.
private final class RadioEars: NSObject, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    enum Event: Sendable {
        case found(MCPeerID, [String: String]?)
        case lost(MCPeerID)
        case invited(MCPeerID, Data?, @Sendable (Bool, MCSession?) -> Void)
        case failed
    }

    private let pass: @Sendable (Event) -> Void
    init(_ pass: @escaping @Sendable (Event) -> Void) { self.pass = pass }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) { pass(.found(peerID, info)) }
    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) { pass(.lost(peerID)) }
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: any Error) { pass(.failed) }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: any Error) { pass(.failed) }
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?,
                    invitationHandler: @escaping @Sendable (Bool, MCSession?) -> Void) {
        pass(.invited(peerID, context, invitationHandler))
    }
}

/// One session per connection, so nothing is left over from the last one.
@MainActor
private final class MultipeerLink: PeerLink {
    var onEvent: ((LinkEvent) -> Void)?
    let session: MCSession
    private let peer: MCPeerID
    private var ears: LinkEars?

    init(from me: MCPeerID, to peer: MCPeerID) {
        self.peer = peer
        // Encrypted, but Multipeer doesn't say to whom. That is what the pair's secret is for.
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        let ears = LinkEars(peer) { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onEvent?(event) } }
        }
        self.ears = ears
        session.delegate = ears
    }

    func send(_ frame: Data) throws { try session.send(frame, toPeers: [peer], with: .reliable) }

    func close() {
        session.delegate = nil
        session.disconnect()
        onEvent = nil
    }
}

/// Listens to one device only. A session is a mesh, so others could try to join it.
private final class LinkEars: NSObject, MCSessionDelegate {
    private let peer: MCPeerID
    private let pass: @Sendable (LinkEvent) -> Void

    init(_ peer: MCPeerID, _ pass: @escaping @Sendable (LinkEvent) -> Void) {
        self.peer = peer
        self.pass = pass
    }

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        guard peerID == peer else { return }
        switch state {
        case .connected: pass(.opened)
        case .notConnected: pass(.closed)
        default: break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard peerID == peer else { return }
        guard data.count <= SessionSeal.maximumFrame else { return refuse(session) }
        pass(.frame(data))
    }

    // CashSnap uses neither streams nor files, and a file would land on the disk.
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {
        stream.close()
        refuse(session)
    }
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        progress.cancel()
        refuse(session)
    }
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: (any Error)?) {
        if let localURL { try? FileManager.default.removeItem(at: localURL) }
    }

    private func refuse(_ session: MCSession) {
        session.disconnect()
        pass(.closed)
    }
}

#if os(iOS)
/// A few more seconds in the background. iOS closes an app that keeps them for too long.
@MainActor
private final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() { id = UIApplication.shared.beginBackgroundTask(withName: "Finish sync") { [weak self] in self?.end() } }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
