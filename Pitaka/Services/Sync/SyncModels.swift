import Compression
import CryptoKit
import Foundation
#if os(macOS)
import IOKit.ps
#endif

// The shared contract for sync: what travels between devices and what the parts tell each other.

/// A `Decimal` as text, so JSON never turns it into a binary floating-point number.
struct ExactDecimalString: Codable, Hashable, Sendable, ExpressibleByStringLiteral {
    let text: String

    init(text: String) { self.text = text }
    init(_ value: Decimal) { text = DecimalStorage.encode(value) }
    init(stringLiteral value: String) { text = value }

    init(from decoder: any Decoder) throws { text = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    /// Zero when the text isn't a number. Check `isValid` on anything from outside.
    var value: Decimal { DecimalStorage.decode(text) }
    var isValid: Bool { text.count <= 200 && text.wholeMatch(of: /-?[0-9]+(\.[0-9]+)?/) != nil }
}

// MARK: Records

/// What every synced record has in common. The newest `(updatedAt, changedBy)` wins.
protocol SyncRecord: Codable, Equatable, Sendable {
    var id: UUID { get set }
    var createdAt: Date { get set }
    var updatedAt: Date? { get set }
    var changedBy: String? { get set }
    /// Lets go of deleted accounts, given as their names by id. Follows from the deletion, so it is no edit of its own.
    mutating func unlinkAccounts(_ names: [UUID: String])
}

extension SyncRecord {
    mutating func unlinkAccounts(_ names: [UUID: String]) {}

    /// The content alone, for telling whether two versions really differ.
    var unstamped: Self {
        var copy = self
        copy.updatedAt = nil
        copy.changedBy = nil
        return copy
    }
}

extension AccountDTO {
    /// A pocket added elsewhere while its institution was deleted becomes an account of its own.
    mutating func unlinkAccounts(_ names: [UUID: String]) { if let parentID, names[parentID] != nil { self.parentID = nil } }
}
extension RecurringBillDTO {
    mutating func unlinkAccounts(_ names: [UUID: String]) { if let fundingAccountID, names[fundingAccountID] != nil { self.fundingAccountID = nil } }
}
extension TransactionDTO {
    /// The entry stays, and keeps the name.
    mutating func unlinkAccounts(_ names: [UUID: String]) {
        if let id = accountID, let name = names[id] { (accountID, accountName) = (nil, name) }
        if let id = destinationAccountID, let name = names[id] { (destinationAccountID, destinationName) = (nil, name) }
    }
}
extension DebtEntryDTO {
    mutating func unlinkAccounts(_ names: [UUID: String]) { if let fundingAccountID, names[fundingAccountID] != nil { self.fundingAccountID = nil } }
}
extension DebtPaymentDTO {
    mutating func unlinkAccounts(_ names: [UUID: String]) { if let accountID, names[accountID] != nil { self.accountID = nil } }
}

// Backups and sync share one set of records, so a field can't be in one and missing from the other.
typealias AccountDTO = LedgerBackup.AccountRecord
typealias TransactionDTO = LedgerBackup.TransactionRecord
typealias RecurringBillDTO = LedgerBackup.BillRecord
/// A paid bill is a transaction with `billID` and `billPeriodKey` set. There is no separate log.
typealias RecurringBillLogDTO = LedgerBackup.TransactionRecord
typealias CryptoHoldingDTO = LedgerBackup.CoinRecord
typealias DebtPersonDTO = LedgerBackup.DebtPersonRecord
typealias DebtEntryDTO = LedgerBackup.DebtRecord
typealias DebtPaymentDTO = LedgerBackup.DebtPaymentRecord
typealias CoolOffItemDTO = LedgerBackup.CoolOffRecord
typealias SavingsGoalDTO = LedgerBackup.SavingsGoalRecord

/// Something that was deleted (a `DeletedRecord`), so the other device deletes it too.
struct DeletionDTO: Codable, Equatable, Sendable {
    var id: UUID
    var kind: SyncRecordKind
    var deletedAt: Date
    var deviceID: String
}

/// The settings that change what the numbers mean. Appearance, privacy and the lock belong to each device.
struct SyncPreferencesDTO: Codable, Equatable, Sendable {
    /// `PaydaySchedule.storageKey`. Nil when it was never chosen.
    var payday: String?
    /// `SafeToSpendCalculator.bufferKey`, as the person typed it. Nil when never set.
    var safetyBuffer: String?
    /// `CategoryLimits.storageKey`. Nil when never set.
    var categoryLimits: String?
    /// `NetWorth.countsOwedKey`.
    var countsOwedToYou: Bool
    var updatedAt: Date?
    var changedBy: String?
}

/// Everything one device knows.
struct SyncPayload: Codable, Equatable, Sendable {
    /// `LedgerIdentity`. Only copies of the same ledger may be merged.
    var ledgerID: UUID
    var isPristine: Bool
    /// Without exchange rates or Contacts identifiers, which stay on the device.
    var ledger: LedgerBackup
    var deletions: [DeletionDTO]
    var preferences: SyncPreferencesDTO
}

// MARK: Envelope

struct SyncEnvelope: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    /// Far above any real ledger. Stops a broken or hostile device from filling the memory.
    static let maximumBytes = 64 * 1024 * 1024

    var schemaVersion: Int
    var senderDeviceID: String
    /// "iPhone 13" or "MacBook", never the name the person gave the device.
    var senderDeviceName: String
    var exportedAt: Date
    var lastKnownPeerSyncAt: Date?
    /// SHA-256 of `payload`, in hex.
    var payloadChecksum: String
    /// A `SyncPayload` as JSON. Kept as the bytes that were hashed.
    var payload: Data

    init(_ payload: SyncPayload, lastKnownPeerSyncAt: Date? = nil, now: Date = .now, deviceID: String = DeviceIdentity.id, deviceName: String = DeviceIdentity.name) throws {
        schemaVersion = Self.currentSchemaVersion
        senderDeviceID = deviceID
        senderDeviceName = deviceName
        exportedAt = now
        self.lastKnownPeerSyncAt = lastKnownPeerSyncAt
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.payload = try encoder.encode(payload)
        payloadChecksum = Self.checksum(of: self.payload)
    }

    static func checksum(of data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// The contents, once the version, the checksum and every record have been checked.
    func verifiedPayload() throws -> SyncPayload {
        guard schemaVersion <= Self.currentSchemaVersion else { throw SyncError.newerVersion }
        guard Self.checksum(of: payload) == payloadChecksum else { throw SyncError.corrupted }
        guard let contents = try? JSONDecoder().decode(SyncPayload.self, from: payload) else { throw SyncError.corrupted }
        guard contents.ledger.version <= LedgerBackup.currentVersion else { throw SyncError.newerVersion }
        do { try contents.ledger.validate() } catch { throw SyncError.unusable(error.localizedDescription) }
        return contents
    }

    /// LZFSE, for sending.
    func compressed() throws -> Data { try (JSONEncoder().encode(self) as NSData).compressed(using: .lzfse) as Data }

    init(compressed data: Data) throws {
        // The output buffer is bounded, so a tiny message can't unpack into gigabytes.
        guard data.count <= Self.maximumBytes, let json = Self.decompress(data, limit: Self.maximumBytes),
              let envelope = try? JSONDecoder().decode(SyncEnvelope.self, from: json) else { throw SyncError.corrupted }
        self = envelope
    }

    private static func decompress(_ data: Data, limit: Int) -> Data? {
        var output = Data(), offset = data.startIndex
        guard let filter = try? InputFilter(.decompress, using: .lzfse, readingFrom: { count -> Data? in
            let end = min(offset + count, data.endIndex)
            defer { offset = end }
            return offset < end ? data.subdata(in: offset..<end) : nil
        }) else { return nil }
        do {
            while let page = try filter.readData(ofLength: 65_536), !page.isEmpty {
                output.append(page)
                if output.count > limit { return nil }
            }
        } catch { return nil }
        return output
    }
}

// MARK: Results

struct SyncMergeReport: Codable, Equatable, Sendable {
    /// Entries that are new on this device.
    var addedTransactions = 0
    /// Entries edited or removed on this device by the merge.
    var changedTransactions = 0
    var updatedAccounts = 0
    /// Bills added or changed, and bill payments that arrived.
    var mergedBills = 0
    /// IOUs, people and repayments added or changed.
    var mergedIOUs = 0
    /// Paused purchases added, decided or changed.
    var mergedCoolOffs = 0
    /// Savings goals added, changed or removed.
    var mergedGoals = 0
    /// Two copies of one payment that became one.
    var removedDuplicates = 0
    /// This device's ledger was replaced whole, on a first sync or by choice.
    var replacedLedger = false
    var syncedAt: Date

    var changedNothing: Bool {
        addedTransactions + changedTransactions + updatedAccounts + mergedBills + mergedIOUs + mergedCoolOffs + mergedGoals + removedDuplicates == 0 && !replacedLedger
    }
}

/// What to do when two devices hold separate ledgers that were never one, and both have entries.
enum LedgerChoice: String, Codable, Sendable {
    case keepMine, keepTheirs

    var fromTheOtherSide: LedgerChoice { self == .keepMine ? .keepTheirs : .keepMine }
}

enum SyncError: LocalizedError, Equatable {
    case corrupted
    case newerVersion
    /// Says why, in a full sentence.
    case unusable(String)
    /// Both devices have entries in unrelated ledgers. Ask, then merge again with a `LedgerChoice`.
    case separateLedgers
    /// Together, the two devices sold more of a coin than was bought.
    case oversold(coin: String)
    case notSaved
    case noBackup

    var errorDescription: String? {
        switch self {
        case .corrupted: "The data arrived damaged, so nothing was changed. Try again."
        case .newerVersion: "The other device has a newer version of CashSnap. Update this one, then sync again."
        case let .unusable(reason): reason
        case .separateLedgers: "Both devices already have entries that were never synced. Choose which ledger to keep."
        case let .oversold(coin): "Together, both devices sold more \(coin) than you had. Correct one of the sales, then sync again. Nothing was changed."
        case .notSaved: "The sync couldn’t be saved, so nothing was changed. Free up storage if it’s low, then try again."
        case .noBackup: "There is no backup from before a sync yet."
        }
    }
}

// MARK: Devices

/// A device paired with a code. Its secret key is in the Keychain, never here.
struct TrustedPeer: Codable, Identifiable, Hashable, Sendable {
    /// The other device's `DeviceIdentity.id`.
    let id: String
    var name: String
    var pairedAt: Date
    var lastSyncedAt: Date?
}

/// A device in range that also has its sync screen open.
struct NearbyPeer: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var isTrusted: Bool
}

/// Shown on both screens while pairing. The person checks that the codes match.
struct PairingRequest: Identifiable, Hashable, Sendable {
    var id: String { peerID }
    let peerID: String
    let peerName: String
    /// Four digits.
    let code: String
    /// This side confirmed, and is waiting for the other one.
    var isConfirmed = false
}

enum PeerSyncState: Equatable, Sendable {
    /// Not looking.
    case idle
    /// Looking. `nearby` says what was found.
    case searching
    case pairing(PairingRequest)
    case connecting(peerName: String)
    case exchanging(peerName: String)
    case merging(peerName: String)
    /// The ledgers were never one. Waits for `choose(_:)`.
    case choosingLedger(peerName: String)
    case upToDate(SyncMergeReport, peerName: String)
    /// A full sentence that says what to do next.
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .connecting, .exchanging, .merging: true
        default: false
        }
    }
}

/// Who this device is, to its peers.
enum DeviceIdentity {
    private static let key = "syncDeviceID"

    /// Made once and kept.
    static let id: String = {
        if let known = UserDefaults.standard.string(forKey: key) { return known }
        let new = UUID().uuidString
        UserDefaults.standard.set(new, forKey: key)
        return new
    }()

    /// A model name. Never the device's own name, which often holds a person's.
    static let name: String = {
        #if os(macOS)
        // Only portables have a battery.
        let sources = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let list = sources.flatMap { IOPSCopyPowerSourcesList($0)?.takeRetainedValue() as? [CFTypeRef] }
        return list?.isEmpty == false ? "MacBook" : "Mac"
        #else
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return switch model {
        case "iPhone14,5": "iPhone 13"
        case let other where other.hasPrefix("iPad"): "iPad"
        default: "iPhone"
        }
        #endif
    }()
}
