import CryptoKit
import Foundation
import Testing
@testable import Pitaka

// MARK: Fakes

@MainActor final class Air {
    var radios: [String: MemoryRadio] = [:]
    /// Called per frame: (from id, frame, index within link direction). Return frames to deliver.
    var tamper: ((String, Data, Int) -> [Data])?
    /// Cut the link after this many frames in total.
    var cutAfter: Int?
    var total = 0
    var frames: [(from: String, data: Data)] = []
    var latency = Duration.milliseconds(1)
    var dropsInvitations = false
}
@MainActor final class MemoryLink: PeerLink {
    var onEvent: ((LinkEvent) -> Void)?
    var other: MemoryLink?
    let owner: String
    let air: Air
    var isClosed = false, index = 0
    var queue: [LinkEvent] = []
    var pumping = false
    init(_ owner: String, _ air: Air) { self.owner = owner; self.air = air }
    func arrive(_ e: LinkEvent) {
        queue.append(e)
        guard !pumping else { return }
        pumping = true
        Task { while !queue.isEmpty { try? await Task.sleep(for: air.latency); let e = queue.removeFirst(); onEvent?(e) }; pumping = false }
    }
    func send(_ frame: Data) throws {
        guard !isClosed, let other else { throw CocoaError(.fileNoSuchFile) }
        air.frames.append((owner, frame)); air.total += 1
        if let cut = air.cutAfter, air.total > cut { cutLink(); return }
        let out = air.tamper?(owner, frame, index) ?? [frame]; index += 1
        out.forEach { other.arrive(.frame($0)) }
    }
    func cutLink() { guard !isClosed else { return }; isClosed = true; other?.isClosed = true; arrive(.closed); other?.arrive(.closed) }
    func close() { onEvent = nil; guard !isClosed else { return }; isClosed = true; other?.isClosed = true; other?.arrive(.closed) }
}
@MainActor final class MemoryRadio: PeerRadio {
    var onEvent: ((RadioEvent) -> Void)?
    let air: Air
    var me: PeerCard?
    var failsToStart = false
    var links: [MemoryLink] = []
    init(_ air: Air) { self.air = air }
    func start(as me: PeerCard) {
        if failsToStart { Task { onEvent?(.failed) }; return }
        self.me = me
        air.radios[me.id] = self
        for (id, r) in air.radios where id != me.id { let c = r.me!; Task { r.onEvent?(.found(me)); self.onEvent?(.found(c)) } }
    }
    func stop() {
        guard let me else { return }
        if air.radios[me.id] === self { air.radios[me.id] = nil }
        self.me = nil
        for r in air.radios.values { let id = me.id; Task { r.onEvent?(.lost(id)) } }
    }
    func invite(_ peerID: String, hello: Data, timeout: Duration) -> (any PeerLink)? {
        guard let target = air.radios[peerID], let me else { return nil }
        let a = MemoryLink(me.id, air), b = MemoryLink(peerID, air)
        a.other = b; b.other = a
        links.append(a); target.links.append(b)
        guard !air.dropsInvitations else { return a }
        Task {
            try? await Task.sleep(for: air.latency)
            guard let ask = target.onEvent else { return a.arrive(.closed) }
            if a.isClosed { return }
            ask(.invited(hello: hello) { yes in
                guard yes else { a.isClosed = true; a.arrive(.closed); return nil }
                a.arrive(.opened); b.arrive(.opened)
                return b
            })
        }
        return a
    }
}
final class MemoryKeys: PeerKeyStoring {
    private let box = Mutex<[String: SymmetricKey]>([:])
    func save(_ s: SymmetricKey, for id: String) throws { box.withLock { $0[id] = s } }
    func secret(for id: String) -> SymmetricKey? { box.withLock { $0[id] } }
    func delete(_ id: String) { box.withLock { $0[id] = nil } }
    func deleteAll(except ids: Set<String>) { box.withLock { $0 = $0.filter { ids.contains($0.key) } } }
    var count: Int { box.withLock { $0.count } }
}
import Synchronization

actor FakeLedger: SyncMerging {
    let device: String
    var ledger = UUID(), pristine = false
    var entries: Set<UUID>
    var error: SyncError?
    var delay = Duration.zero
    var merges = 0, finished = 0
    var log: [String] = []
    init(_ device: String, entries: Int, pristine: Bool = false) { self.device = device; self.pristine = pristine; self.entries = Set((0..<entries).map { _ in UUID() }) }
    func set(error: SyncError?) { self.error = error }
    func set(delay: Duration) { self.delay = delay }
    func add() { entries.insert(UUID()) }
    func makeEnvelope(lastKnownPeerSyncAt: Date?) async throws -> SyncEnvelope {
        let list = entries.map { DeletionDTO(id: $0, kind: .transaction, deletedAt: .now, deviceID: device) }
        let backup = LedgerBackup(createdAt: .now, baseCurrencyCode: "PHP", accounts: [], bills: [], coins: [], transactions: [], rates: [])
        return try SyncEnvelope(SyncPayload(ledgerID: ledger, isPristine: pristine, ledger: backup, deletions: list, preferences: .init(countsOwedToYou: false)),
                                lastKnownPeerSyncAt: lastKnownPeerSyncAt, deviceID: device, deviceName: "x")
    }
    func merge(_ e: SyncEnvelope, choice: LedgerChoice?) async throws -> SyncMergeReport {
        merges += 1
        if delay > .zero { try? await Task.sleep(for: delay) }
        if let error { throw error }
        let p = try JSONDecoder().decode(SyncPayload.self, from: e.payload)
        let theirs = Set(p.deletions.map(\.id))
        defer { finished += 1 }
        if p.ledgerID != ledger {
            if pristine || (!p.isPristine && choice == .keepTheirs) { ledger = p.ledgerID; entries = theirs; pristine = p.isPristine; log.append("replaced"); return SyncMergeReport(replacedLedger: true, syncedAt: .now) }
            if p.isPristine || choice == .keepMine { log.append("kept"); return SyncMergeReport(syncedAt: .now) }
            throw SyncError.separateLedgers
        }
        let new = theirs.subtracting(entries); entries.formUnion(theirs); log.append("merged")
        return SyncMergeReport(addedTransactions: new.count, syncedAt: .now)
    }
    func latestBackupDate() async -> Date? { nil }
    func givenUpLedgerDate() async -> Date? { nil }
    func restoreGivenUpLedger() async throws {}
    func restoreLatestBackup() async throws {}
    func deleteBackups() async {}
}

@MainActor final class Device {
    let id: String, ledger: FakeLedger, keys = MemoryKeys(), radio: MemoryRadio, defaults: UserDefaults
    let service: LocalPeerSyncService
    init(_ name: String, id: String, air: Air, entries: Int = 3, pristine: Bool = false, timing: SyncTiming = .fast) {
        self.id = id
        ledger = FakeLedger(id, entries: entries, pristine: pristine)
        radio = MemoryRadio(air)
        defaults = UserDefaults(suiteName: "peer-test-\(UUID())")!
        service = LocalPeerSyncService(merger: ledger, me: PeerCard(id: id, name: name), radio: radio, keys: keys, defaults: defaults, timing: timing)
    }
    var code: String? { if case let .pairing(r) = service.state { r.code } else { nil } }
    var failure: String? { if case let .failed(s) = service.state { s } else { nil } }
    var isDone: Bool { if case .upToDate = service.state { true } else { false } }
    var isChoosing: Bool { if case .choosingLedger = service.state { true } else { false } }
}
extension SyncTiming {
    static let fast = SyncTiming(invitation: .milliseconds(400), handshake: .milliseconds(400), crossing: .milliseconds(150), pairing: .milliseconds(900), pairingWindow: .seconds(300),
                                 search: .milliseconds(400), pulse: .milliseconds(60), silence: .milliseconds(500), choosing: .milliseconds(1500), answer: .seconds(3), goodbye: .milliseconds(80))
}
@MainActor func until(_ limit: Duration = .seconds(30), _ what: @MainActor () async -> Bool, line: Int = #line) async {
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end { if await what() { return }; try? await Task.sleep(for: .milliseconds(3)) }
    Issue.record("timed out waiting, line \(line)")
}
let low = "11111111-1111-4111-8111-111111111111", high = "EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE", third = "99999999-9999-4999-8999-999999999999"

@MainActor struct Pair {
    let air = Air(), a: Device, b: Device
    init(aEntries: Int = 3, bEntries: Int = 3, bPristine: Bool = true, timing: SyncTiming = .fast) {
        a = Device("iPhone 13", id: low, air: air, entries: aEntries, timing: timing)
        b = Device("MacBook", id: high, air: air, entries: bEntries, pristine: bPristine, timing: timing)
    }
    func open() async { a.service.start(); b.service.start(); await until { !a.service.nearby.isEmpty && !b.service.nearby.isEmpty } }
    func pair() async {
        await open()
        a.service.connect(to: b.id)
        await until { a.code != nil && b.code != nil }
        #expect(a.code == b.code); #expect(a.code?.count == 4)
        a.service.confirmPairing(true); b.service.confirmPairing(true)
        await until { a.isDone && b.isDone }
    }
    func settled() async { await until { !a.service.state.isBusy && !b.service.state.isBusy && a.code == nil && b.code == nil && !a.isChoosing && !b.isChoosing } }
    func same() async -> Bool { let x = await a.ledger.entries, y = await b.ledger.entries; let i = await a.ledger.ledger, j = await b.ledger.ledger; return x == y && i == j }
}

// MARK: Tests

@MainActor @Suite(.serialized) struct PeerSyncTests {
    @Test func pairsAndSyncs() async {
        let p = Pair(timing: SyncTiming())
        await p.pair()
        #expect(await p.same())
        #expect(p.a.service.trusted.map(\.id) == [high]); #expect(p.b.service.trusted.map(\.id) == [low])
        #expect(p.a.service.trusted.first?.lastSyncedAt != nil && p.b.service.trusted.first?.lastSyncedAt != nil)
        #expect(p.a.keys.count == 1 && p.b.keys.count == 1)
        // Later, from the other side, one tap.
        await p.b.ledger.add(); await p.a.ledger.add()
        p.b.service.syncNow()
        await until { await p.same() }
        await until { p.a.isDone && p.b.isDone }
        #expect(await p.a.ledger.entries.count == 5)
        // nothing secret in defaults
        let secret = p.a.keys.secret(for: high)!.withUnsafeBytes { Data($0) }
        for (_, v) in p.a.defaults.dictionaryRepresentation() { if let d = v as? Data { #expect(d.range(of: secret) == nil && !String(decoding: d, as: UTF8.self).contains(secret.base64EncodedString())) } }
    }
    @Test func pairsFromTheHigherSide() async {
        let p = Pair(); await p.open()
        p.b.service.connect(to: low)
        await until { p.a.code != nil && p.b.code != nil }
        p.b.service.confirmPairing(true); p.b.service.confirmPairing(true)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(p.a.service.trusted.isEmpty && p.b.service.trusted.isEmpty && p.a.keys.count + p.b.keys.count == 0)
        p.a.service.confirmPairing(true)
        await until { p.a.isDone && p.b.isDone }
        #expect(await p.same())
    }
    @Test func simultaneousTaps() async {
        for ms in [0, 1, 2, 3] {
            let p = Pair(); await p.open()
            p.a.service.connect(to: high)
            if ms > 0 { try? await Task.sleep(for: .milliseconds(ms)) }
            p.b.service.connect(to: low); p.b.service.connect(to: low); p.a.service.connect(to: high)
            await until { p.a.code != nil && p.b.code != nil }
            p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
            await until { p.a.isDone && p.b.isDone }
            try? await Task.sleep(for: .milliseconds(250))
            for _ in 0..<3 {
                await p.a.ledger.add(); await p.b.ledger.add()
                p.b.service.syncNow(); if ms > 0 { try? await Task.sleep(for: .milliseconds(ms)) }; p.a.service.syncNow(); p.a.service.syncNow()
                await until { await p.same() }
                await until { p.a.isDone && p.b.isDone }
                try? await Task.sleep(for: .milliseconds(200))
                #expect(p.a.isDone && p.b.isDone)
            }
        }
    }
    @Test func rejectingForgets() async {
        for (who, tapsFirst) in [(0, false), (1, false), (0, true), (1, true)] {
            let p = Pair(); await p.open()
            p.a.service.connect(to: high)
            await until { p.a.code != nil && p.b.code != nil }
            let no = who == 0 ? p.a : p.b, yes = who == 0 ? p.b : p.a
            if tapsFirst { yes.service.confirmPairing(true); try? await Task.sleep(for: .milliseconds(20)) }
            no.service.confirmPairing(false)
            await until { p.a.failure != nil && p.b.failure != nil }
            #expect(p.a.service.trusted.isEmpty && p.b.service.trusted.isEmpty && p.a.keys.count + p.b.keys.count == 0)
            #expect(yes.failure!.contains("codes didn’t match"))
            #expect(await p.a.ledger.merges + p.b.ledger.merges == 0)
        }
    }
    @Test func strangerIsRejectedWithScreenClosed() async {
        let p = Pair(); await p.pair()
        p.b.service.staysReady = true; p.b.service.stop()
        #expect(p.b.service.state == .searching)
        let c = Device("iPhone", id: third, air: p.air); c.service.start()
        await until { c.service.nearby.count == 2 }
        c.service.connect(to: high)
        await until { c.failure != nil }
        #expect(p.b.service.state == .searching && !p.b.isDone)
        // trusted one works with the screen closed
        await p.a.ledger.add(); p.a.service.syncNow()
        await until { p.a.isDone }; await until { await p.same() }
        await until { p.b.isDone }
        // restart keeps staysReady and trust
        let again = LocalPeerSyncService(merger: p.b.ledger, me: PeerCard(id: high, name: "MacBook"), radio: MemoryRadio(p.air), keys: p.b.keys, defaults: p.b.defaults, timing: .fast)
        #expect(again.staysReady && again.trusted.count == 1)
        #expect(p.b.keys.count == 1)
    }
    @Test func copiedIdGetsNothing() async {
        let p = Pair(); await p.pair()
        p.b.service.staysReady = true; p.b.service.stop()
        p.a.service.stop()
        await until { p.b.service.nearby.isEmpty }
        // A stranger with a's id and a wrong key.
        let fake = Device("iPhone 13", id: low, air: p.air)
        fake.keys.box(high)
        fake.defaults.set(try! JSONEncoder().encode([TrustedPeer(id: high, name: "MacBook", pairedAt: .now)]), forKey: "syncTrustedPeers")
        let s = LocalPeerSyncService(merger: fake.ledger, me: PeerCard(id: low, name: "iPhone 13"), radio: MemoryRadio(p.air), keys: fake.keys, defaults: fake.defaults, timing: .fast)
        s.start()
        let merges = await p.b.ledger.merges
        await until { !s.nearby.isEmpty }
        s.connect(to: high)
        await until { if case .failed = s.state { true } else { false } }
        #expect(await p.b.ledger.merges == merges); #expect(await fake.ledger.merges == 0)
        #expect(p.b.service.trusted.count == 1 && p.b.keys.count == 1)
        #expect(p.b.service.state == .searching)
        // Now it asks to pair: screen closed, refused.
        await until { s.nearby.first?.isTrusted == false }
        s.connect(to: high)
        await until { if case .failed = s.state { true } else { false } }
        #expect(p.b.service.state == .searching && p.b.service.trusted.count == 1)
        // The victim dials the impostor: nothing is sent but a nonce; trust stays, but it says so.
        await until { !p.b.service.nearby.isEmpty }
        p.b.service.syncNow()
        await until { p.b.failure != nil }
        #expect(p.b.service.trusted.count == 1 && p.b.keys.count == 1)
        #expect(await fake.ledger.merges == 0)
    }
    @Test func tamperReplayReorderReflect() async {
        for mode in 0..<5 {
            let p = Pair(); await p.pair()
            try? await Task.sleep(for: .milliseconds(150))
            await p.a.ledger.add()
            let before = await p.b.ledger.entries
            var last: Data?, held: Data?
            p.air.tamper = { from, f, i in
                guard from == low, i >= 2 else { return [f] }  // after challenge, answer
                defer { last = f }
                switch mode {
                case 0: var g = Data(f); g[g.count / 2] ^= 1; return [g]
                case 1: return [f, f]
                case 2: if held == nil { held = f; return [] }; return [f, held!]
                case 3: return i == 3 ? [last!] : [f]
                default: return i == 2 ? [] : [f]
                }
            }
            p.a.service.syncNow()
            await until { p.a.failure != nil && !p.b.service.state.isBusy }
            if mode != 1 { #expect(await p.b.ledger.entries == before, "mode \(mode)") }
            #expect(p.b.failure != nil)
            p.air.tamper = nil
            p.a.service.syncNow()
            await until { await p.same() }; await until { p.a.isDone && p.b.isDone }
        }
    }
    @Test func pairingManInTheMiddleSeesDifferentCodes() async {
        let p = Pair(); await p.open()
        // Replace every key share with the attacker's own.
        p.air.tamper = { from, f, _ in
            guard var o = try? JSONSerialization.jsonObject(with: f) as? [String: [String: [String: String]]], var s = o["share"]?["_0"] else { return [f] }
            if from == low { return [f] }
            s["key"] = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
            o["share"]!["_0"] = s
            return [try! JSONSerialization.data(withJSONObject: o)]
        }
        p.a.service.connect(to: high)
        await until { p.a.code != nil && p.b.code != nil }
        #expect(p.a.code != p.b.code)   // 1 in 10,000 flake
        p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
        await until { p.a.failure != nil && p.b.failure != nil }
        #expect(p.a.service.trusted.isEmpty && p.b.service.trusted.isEmpty)
        // The starter's reveal must match its commitment.
        let q = Pair(); await q.open()
        q.air.tamper = { from, f, i in
            guard from == low, i == 1, var o = try? JSONSerialization.jsonObject(with: f) as? [String: [String: [String: String]]] else { return [f] }
            o["share"]!["_0"]!["nonce"] = Data(repeating: 7, count: 32).base64EncodedString()
            return [try! JSONSerialization.data(withJSONObject: o)]
        }
        q.a.service.connect(to: high)
        await until { q.a.failure != nil }
        #expect(q.b.code == nil && q.b.service.trusted.isEmpty)
    }
    @Test func pairingIsRateLimited() async {
        let p = Pair(); await p.open()
        var shown = 0
        for i in 0..<9 {
            let c = Device("iPhone", id: UUID().uuidString, air: p.air); c.service.start()
            await until { c.service.nearby.contains { $0.id == high } }
            c.service.connect(to: high)
            await until { c.code != nil || c.failure != nil }
            if c.code != nil { shown += 1 } else { #expect(i >= 5); #expect(c.failure!.contains("too many")) }
            c.service.cancel(); c.service.stop()
            await until { p.b.code == nil }
        }
        #expect(shown == 5)
        // Strangers can't use up the person's own tries.
        p.b.service.connect(to: low)
        await until { p.a.code != nil && p.b.code != nil }
    }
    @Test func revokeSaysPairAgain() async {
        let p = Pair(); await p.pair()
        try? await Task.sleep(for: .milliseconds(150))
        p.b.service.revoke(low)
        #expect(p.b.keys.count == 0 && p.b.service.trusted.isEmpty)
        p.a.service.syncNow()
        await until { p.a.failure != nil }
        #expect(p.a.failure!.contains("pair again")); #expect(p.a.service.trusted.count == 1 && p.a.keys.count == 1)
        #expect(p.b.failure == nil)
        await until { p.a.service.nearby.first?.isTrusted == false }
        p.a.service.connect(to: high)
        await until { p.a.code != nil && p.b.code != nil }
        p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
        await until { p.a.isDone && p.b.isDone }
        #expect(p.a.service.trusted.count == 1 && p.a.service.nearby.first?.isTrusted == true)
        // And from the side that revoked.
        try? await Task.sleep(for: .milliseconds(150))
        p.a.service.revoke(high)
        p.a.service.connect(to: high)
        await until { p.a.code != nil && p.b.code != nil }
        p.b.service.cancel()
        await until { p.a.failure != nil }
        #expect(p.b.service.trusted.count == 1)
    }
    @Test func revokeDuringSync() async {
        let p = Pair(); await p.pair()
        await p.b.ledger.set(delay: .milliseconds(200))
        p.a.service.syncNow()
        await until { await p.b.ledger.merges == 2 }
        p.a.service.revoke(high)
        await until { p.b.failure != nil }
        #expect(p.a.service.trusted.isEmpty && !p.a.service.state.isBusy)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(p.a.service.trusted.isEmpty)
    }
    @Test func choice() async {
        for (choice, starter) in [(LedgerChoice.keepMine, 0), (.keepTheirs, 0), (.keepMine, 1), (.keepTheirs, 1)] {
            let p = Pair(aEntries: 2, bEntries: 4, bPristine: false); await p.open()
            let i = starter == 0 ? p.a : p.b, r = starter == 0 ? p.b : p.a
            let mine = await i.ledger.entries, theirs = await r.ledger.entries
            i.service.connect(to: r.id)
            await until { p.a.code != nil && p.b.code != nil }
            p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
            await until { i.isChoosing }
            #expect(!r.isChoosing)
            try? await Task.sleep(for: .milliseconds(700)) // longer than `silence`: signs of life keep it open
            #expect(i.isChoosing && r.service.state.isBusy)
            i.service.choose(choice); i.service.choose(.keepTheirs)
            await until { p.a.isDone && p.b.isDone }
            #expect(await p.same())
            #expect(await i.ledger.entries == (choice == .keepMine ? mine : theirs))
        }
    }
    @Test func choiceTimesOutAndCancels() async {
        let p = Pair(bPristine: false); await p.open()
        p.a.service.connect(to: high)
        await until { p.a.code != nil && p.b.code != nil }
        p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
        await until { p.a.isChoosing }
        await until { p.a.failure != nil && p.b.failure != nil }
        p.a.service.syncNow(); await until { p.a.isChoosing }
        p.b.service.cancel()
        await until { p.a.failure != nil }
        #expect(p.a.failure!.contains("cancelled")); #expect(p.b.service.state == .searching)
    }
    @Test func cutAtEveryFrame() async {
        for choice in [nil, LedgerChoice.keepMine, .keepTheirs] {
            var cut = 0, reached = false
            while !reached {
                var slow = SyncTiming.fast; slow.pulse = .milliseconds(250)
                let p = Pair(aEntries: 2, bEntries: 4, bPristine: choice == nil, timing: slow)
                let one = await p.a.ledger.entries, two = await p.b.ledger.entries
                let idA = await p.a.ledger.ledger, idB = await p.b.ledger.ledger
                await p.open()
                p.air.cutAfter = cut
                p.a.service.connect(to: high)
                let end = ContinuousClock.now + .seconds(4)
                while ContinuousClock.now < end, !(p.a.failure != nil && (p.b.failure != nil || p.b.service.state == .searching)), !(p.a.isDone && p.b.isDone), !(p.a.isDone && p.b.failure != nil) {
                    p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
                    if p.a.isChoosing { p.a.service.choose(choice!) }
                    try? await Task.sleep(for: .milliseconds(3))
                }
                await p.settled()
                let a = await p.a.ledger.entries, b = await p.b.ledger.entries
                // Never swapped.
                #expect(!(a == two && b == one), "swapped at \(cut)")
                let la = await p.a.ledger.ledger, lb = await p.b.ledger.ledger
                #expect(!(la == idB && lb == idA))
                if p.a.isDone && p.b.isDone { reached = true; #expect(a == b) }
                // And it recovers.
                p.air.cutAfter = nil; p.air.total = 0
                try? await Task.sleep(for: .milliseconds(100))
                p.a.service.connect(to: high)
                let limit = ContinuousClock.now + .seconds(6)
                while ContinuousClock.now < limit {
                    if p.a.isDone, p.b.isDone, await p.same() { break }
                    p.a.service.confirmPairing(true); p.b.service.confirmPairing(true)
                    if p.a.isChoosing { p.a.service.choose(choice!) }
                    if p.a.failure != nil { p.a.service.connect(to: high) }
                    try? await Task.sleep(for: .milliseconds(3))
                }
                #expect(await p.same(), "not converged after cut \(cut)")
                cut += 1
                #expect(cut < 60)
            }
            print("CUTS \(String(describing: choice)): \(cut)")
        }
    }
    @Test func silenceAtEveryFrame() async {
        // Frames vanish without the link closing: every wait must end by itself.
        for k in 0..<14 {
            let p = Pair(); await p.open()
            p.air.tamper = { [air = p.air] _, f, _ in air.total > k ? [] : [f] }
            p.a.service.connect(to: high)
            let end = ContinuousClock.now + .seconds(5)
            var a = false, b = false
            while ContinuousClock.now < end, !(a && b) {
                if case let .pairing(r) = p.a.service.state, !r.isConfirmed { p.a.service.confirmPairing(true) }
                if case let .pairing(r) = p.b.service.state, !r.isConfirmed { p.b.service.confirmPairing(true) }
                a = p.a.failure != nil || p.a.isDone; b = p.b.failure != nil || p.b.isDone || p.b.service.state == .searching
                try? await Task.sleep(for: .milliseconds(5))
            }
            #expect(a && b, "stuck at \(k): \(p.a.service.state) \(p.b.service.state)")
        }
        let p = Pair(); await p.open(); p.air.dropsInvitations = true
        p.a.service.connect(to: high)
        await until { p.a.failure != nil }
    }
    @Test func syncNowWaits() async {
        let p = Pair(); await p.pair()
        p.b.service.stop()
        p.a.service.stop()
        await until { p.a.service.state == .idle }
        p.a.service.syncNow(); p.a.service.syncNow()
        #expect(p.a.service.state == .searching)
        await until { p.a.failure != nil }
        #expect(p.a.failure!.contains("MacBook"))
        #expect(p.a.radio.me == nil)
        await p.a.ledger.add()
        p.a.service.syncNow()
        try? await Task.sleep(for: .milliseconds(50))
        p.b.service.start()
        await until { p.a.isDone && p.b.isDone }
        #expect(await p.same())
        let c = Device("iPhone", id: third, air: Air()); c.service.syncNow()
        #expect(c.failure!.contains("paired yet"))
    }
    @Test func backgroundAndCancelDuringMerge() async {
        let p = Pair(); await p.pair()
        await p.a.ledger.add(); await p.b.ledger.set(delay: .milliseconds(200))
        p.a.service.syncNow()
        await until { await p.b.ledger.merges == 2 }
        p.b.service.setActive(false)
        #expect(p.b.failure != nil && p.b.service.nearby.isEmpty && p.b.radio.me == nil)
        await until { p.a.failure != nil }
        #expect(p.a.failure!.contains("closed on MacBook"))
        await until { await p.b.ledger.finished == 2 }
        p.b.service.setActive(true); p.b.service.setActive(true)
        await until { !p.a.service.nearby.isEmpty }
        // Cancel here, start again at once: the running merge finishes first.
        await p.a.ledger.add()
        p.a.service.syncNow()
        await until { await p.b.ledger.merges == 3 }
        p.b.service.cancel()
        #expect(p.b.service.state == .searching)
        await until { p.a.failure != nil }
        #expect(await p.b.ledger.finished == 2)
        p.b.service.syncNow()
        await until { p.a.isDone && p.b.isDone }
        #expect(await p.same())
    }
    @Test func errorsReachBothSides() async {
        for error in [SyncError.corrupted, .newerVersion, .unusable("Reason."), .oversold(coin: "BTC"), .notSaved] {
            for side in 0...1 {
                let p = Pair(); await p.pair()
                let bad = side == 0 ? p.a : p.b, ok = side == 0 ? p.b : p.a
                await bad.ledger.set(error: error)
                p.a.service.syncNow()
                await until { p.a.failure != nil && p.b.failure != nil }
                #expect(bad.failure == error.localizedDescription)
                #expect(!ok.failure!.contains("BTC"))
                print("ERR", error, "|", ok.failure!)
            }
        }
    }
    @Test func closingScreenAndRadioFailure() async {
        let p = Pair(); await p.open()
        p.b.service.start(); p.b.service.stop()
        #expect(p.b.service.state == .searching)
        p.a.service.connect(to: high)
        await until { p.b.code != nil && p.a.code != nil }
        p.b.service.stop()
        #expect(p.b.service.state == .idle)
        await until { p.a.failure != nil }
        p.b.radio.failsToStart = true
        p.b.service.start()
        await until { p.b.failure != nil }
        #expect(p.b.failure!.contains("Local Network"))
        p.b.radio.failsToStart = false
        p.b.service.cancel()
        #expect(p.b.service.state == .searching)
        await until { !p.b.service.nearby.isEmpty }
    }
    @Test func floodsAndNonsense() async {
        let p = Pair(); await p.open()
        let stranger = MemoryRadio(p.air); stranger.onEvent = { _ in }
        stranger.start(as: PeerCard(id: third, name: "x"))
        func hello(_ id: String, _ name: String, _ v: Int = 1) -> Data { try! JSONSerialization.data(withJSONObject: ["sender": ["version": v, "id": id, "name": name], "wantsPairing": true]) }
        for bad in [Data(), Data(repeating: 1, count: 5000), hello("nope", "x"), hello(high, "x"), hello(third, "x", 9)] {
            let l = stranger.invite(high, hello: bad, timeout: .seconds(1)) as! MemoryLink
            await until { l.isClosed }
        }
        let l = stranger.invite(high, hello: hello(third, "Hi\n\u{202E}<b>evil name that goes on and on"), timeout: .seconds(1)) as! MemoryLink
        for _ in 0..<40 { try? l.send(Data(repeating: 0x20, count: 1000)) }
        await until { l.isClosed }
        #expect(p.b.service.state == .searching)
        #expect(PeerCard(id: third, name: "Hi\n\u{202E}<b>evil name that goes on and on").checked!.name == "Hibevil name that go")
        #expect(PeerCard(id: third.lowercased().replacingOccurrences(of: "9", with: "a"), name: "").checked == nil)
    }
    @Test func bigLedger() async {
        let p = Pair(aEntries: 60_000, bEntries: 0)
        let start = ContinuousClock.now
        await p.pair()
        #expect(await p.same())
        print("BIG frames", p.air.total, "bytes", p.air.frames.reduce(0) { $0 + $1.data.count }, ContinuousClock.now - start)
    }
}
extension MemoryKeys { func box(_ id: String) { try? save(SymmetricKey(size: .bits256), for: id) } }
