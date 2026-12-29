# Sync between iPhone and Mac

CashSnap syncs an iPhone and a Mac directly over local Wi-Fi. No server, no iCloud, no paid developer account: a free Apple ID (a Personal Team in Xcode) is enough.

## Build it

There is one app target for both. The scheme is **Pitaka**, the project’s first name; pick your iPhone or **My Mac** as the destination.

1. In Xcode, open Settings > Apple Accounts and add your Apple ID.
2. Copy `Config/Secrets.xcconfig.example` to `Config/Secrets.xcconfig` and set your own values. Git ignores the copy. You can also choose the team in Xcode under Signing & Capabilities.

   ```
   APP_BUNDLE_ID = com.yourname.pitaka
   DEVELOPMENT_TEAM = ABCDE12345
   ```

   Pick a bundle ID nobody else uses, then keep it. A different one installs as a separate, empty app.
3. Signing is automatic. Run once on the iPhone and once on My Mac.
4. On the iPhone, turn on Developer Mode in Settings > Privacy & Security if asked, and trust your certificate in Settings > General > VPN & Device Management.

**Free signing ends after 7 days on iPhone.** CashSnap then stops opening. Connect the iPhone and run it from Xcode again with the same bundle ID; your entries and pairings stay. Don't delete the app: that deletes the ledger. The Mac build carries no provisioning profile, so this limit doesn't apply to it.

## Already set up

Nothing to add. If something was changed, compare with this:

| What | Where |
| --- | --- |
| `NSLocalNetworkUsageDescription` | `Config/Info.plist` |
| `NSBonjourServices` with `_cashsnap-sync._tcp` and `_cashsnap-sync._udp` | `Config/Info.plist` |
| App Sandbox | `Config/Mac.entitlements`, or Signing & Capabilities for macOS |
| Incoming Connections (Server) and Outgoing Connections (Client) | same |
| User Selected File, read and write | same |

iPhone needs no entitlement for this.

## Pair the first time

1. Put both devices on the same Wi-Fi and open CashSnap on both.
2. Open Sync on both: in Settings on iPhone, or with Shift-Command-S on the Mac. Allow local network access when asked.
3. Tap the other device on either one.
4. Both show a 4-digit code. If the codes match, confirm **on both**. If they don't, reject.

The first sync follows at once. Later, one tap on Sync is enough, with CashSnap open on both.

### What happens to each ledger

- **One of them has no entries yet:** it takes over the other one's ledger.
- **Both have entries:** the device you started from asks which ledger to keep. The other ledger is replaced on its device, not mixed in, because adding two separate ledgers together would double balances.
- **After that, they are one ledger.** Changes from both sides are merged, and the newest edit of an entry wins.

Each device makes a backup right before a sync changes it. Restore pre-sync backup on the sync screen brings it back, and the next sync then asks which ledger to keep. A ledger you replaced by keeping the other device’s stays there too, under Restore the ledger you replaced, until you replace another one.

## If it doesn't work

- **Nothing appears:** open the sync screen on both devices and keep it open. A new device is only answered while that screen is open.
- **Permission:** iOS doesn't tell an app that local network access was denied. Check Settings > Privacy & Security > Local Network on the iPhone, and the same place in System Settings on the Mac. Turn CashSnap on.
- **Wi-Fi:** both devices must be on the same network. Guest, hotel, school and office networks often keep devices apart ("client isolation" or "AP isolation"). Use your home network.
- **VPN:** turn it off on both devices, or allow local network access in its settings.
- **Mac firewall:** in System Settings > Network > Firewall > Options, turn off "Block all incoming connections" and allow CashSnap.
- **"No longer recognize each other":** one device forgot the other, or was reset. Open Sync on both, tap the device and compare codes again.
- **"Too many tries to pair":** wait five minutes. This keeps anyone from guessing codes.

## What isn't synced

- Appearance, Privacy Mode and the app lock.
- Prices and exchange rates, which each device fetches itself. A rate saved with an entry does sync.
- Links to Contacts, your own account numbers and names used to read bank messages, and pre-sync backups.
- Which devices are paired.

## How it is protected

The connection is encrypted by MultipeerConnectivity, and CashSnap encrypts the ledger again with a key that only the two paired devices have. The key is made while pairing and kept in the Keychain on each device. A build signed by a free team can't use the Mac's data protection keychain, so there it is in your login keychain. What anyone nearby can see while CashSnap is looking: a random ID, a version number and a model name such as "MacBook".

Apple deprecated MultipeerConnectivity in the OS 27 SDKs in favor of the Network framework; it still works there, and builds without warnings because CashSnap's minimum is iOS 18 and macOS 15.
