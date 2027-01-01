<div align="center">

# CashSnap

**A calm money and crypto tracker for iPhone and Mac. Yours alone, and free.**

<p>
  <img src="https://img.shields.io/badge/SwiftUI-0A66C2?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI">
  <img src="https://img.shields.io/badge/SwiftData-0A66C2?style=flat-square" alt="SwiftData">
  <img src="https://img.shields.io/badge/iOS%20%26%20macOS-1C1C1E?style=flat-square&logo=apple&logoColor=white" alt="iOS & macOS">
  <img src="https://img.shields.io/badge/100%25%20Free%20Local%20Sync-1B6B3A?style=flat-square" alt="100% Free Local Sync">
  <img src="https://img.shields.io/badge/No%20Cloud%20/%20No%20Subscriptions-1B6B3A?style=flat-square" alt="No Cloud / No Subscriptions">
  <a href="LICENSE"><img src="https://img.shields.io/badge/MIT%20License-6E6E73?style=flat-square" alt="MIT License"></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-overview-dark.png">
  <img src="docs/screenshots/mac-overview-light.png" width="800" alt="CashSnap on a Mac: net worth, safe to spend until payday, survival runway, recent entries and upcoming bills">
</picture>

</div>

CashSnap is a native app that keeps your accounts, bills and coins in one quiet place and answers one question first: what can I safely spend today? There is no sign-up, no bank login and no analytics. It starts set up for the Philippines, and one file changes that.

<table align="center">
  <tr>
    <td align="center" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/iphone-overview-dark.png">
  <img src="docs/screenshots/iphone-overview-light.png" width="240" alt="Overview on iPhone with net worth and 680 pesos a day safe to spend">
</picture>
<br><b>Overview<br>(Safe to spend)</b>
    </td>
    <td align="center" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/iphone-accounts-dark.png">
  <img src="docs/screenshots/iphone-accounts-light.png" width="240" alt="Accounts on iPhone as a stack of cards for cash, Landbank, Maya and GCash">
</picture>
<br><b>Accounts &amp; cards</b>
    </td>
    <td align="center" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/iphone-crypto-dark.png">
  <img src="docs/screenshots/iphone-crypto-light.png" width="240" alt="Bitcoin price chart over one week on iPhone, with quantity and gain">
</picture>
<br><b>Crypto charts</b>
    </td>
    <td align="center" valign="top">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/iphone-sync-dark.png">
  <img src="docs/screenshots/iphone-sync-light.png" width="240" alt="Sync screen on iPhone, up to date with a MacBook Pro">
</picture>
<br><b>Local Wi-Fi sync</b>
    </td>
  </tr>
</table>

<details>
<summary><b>More screens:</b> crypto on the Mac, bills, brain dump</summary>
<br>
<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/mac-crypto-dark.png">
  <img src="docs/screenshots/mac-crypto-light.png" width="800" alt="Accounts on the Mac beside a Bitcoin price chart">
</picture>

<br>

<img src="docs/screenshots/bills.png" width="240" alt="Bills with one due today and fixed costs per month">
<img src="docs/screenshots/brain-dump-text.png" width="240" alt="Several expenses typed in one line">
<img src="docs/screenshots/brain-dump-review.png" width="240" alt="The same line read as six entries, ready to save">

</div>
</details>

Every name and amount in these pictures is invented.

## Free iPhone ↔ MacBook sync. Zero cloud needed.

- **100% free.** A standard free Apple ID (a Personal Team in Xcode) is enough. No $99 a year developer program.
- **No cloud, no server, no subscription.** Your iPhone and Mac talk directly over your own Wi-Fi, through Apple's MultipeerConnectivity. The connection is encrypted with a key only the two devices hold, and a 4-digit code confirms them the first time.
- **Offline first.** Each device has the whole ledger and works without the other.
- **Nothing gets lost or doubled.** Amounts travel digit for digit as `Decimal` text. Balances are worked out from the merged entries, so they can't be added twice. Deletions are remembered on both sides, a SHA-256 checksum is checked before anything changes, and a local backup is made first.

After pairing, it is one tap: **⇧⌘S** on the Mac, or Sync in Settings on the iPhone. [SYNC_SETUP.md](SYNC_SETUP.md) covers pairing, the first sync and troubleshooting.

> [!NOTE]
> With a free Apple ID, Apple ends the iPhone app's signing after 7 days. To renew it, plug in the iPhone and run `scripts/reinstall-iphone.sh`: it backs up your data, installs over the old app and checks that nothing was lost. Don't delete the app first; that deletes its data. The Mac app has no such limit.

## What it does

**Four tabs, and that's all.** Overview, Accounts, Bills, Activity. No streaks, badges, mascots or tips.

**Net worth in three buckets**
- Pesos you can use, US dollar stablecoins, and volatile crypto, never blurred together.
- One tap leaves stablecoins or crypto out of the total.
- Privacy Mode hides every amount. Lock the app with Face ID or Touch ID.

**Answers before you decide**
- **Safe to spend:** a daily pace after bills, debts and a buffer, until payday (*kinsenas*, monthly, every 2 weeks) or any date you pick. It also tells you how long your money will last, and shows it going down day by day with each bill and debt marked.
- **Stretch a stipend:** with no fixed payday, logging a stipend asks how long the money should last, and shows what each choice leaves per day.
- **Category limits:** set the most you want to spend on food or fun in a month, and see what is left while you log.
- **Bill and debt reminders:** 3 days before and on the day, with no amounts on the Lock Screen.
- **Survival runway:** how many months your money lasts at your usual spending. It is on the Mac overview.
- **People who owe me (*pautang*):** split a bill or lend money without it counting as spending.
- **48-hour cool-off vault:** pause a purchase, sleep on it, then buy or skip.
- **Savings goals:** set money aside for a laptop or a trip. It stays in your account and stops counting as safe to spend.

**Charts in the style of Apple Stocks**
- A 7-day line for every coin, and a badge you tap to switch between percent, price change, value and gain.
- Drag one finger to read a price, or two to compare dates. 1 day to 1 year.

**Fast to log, with no bank connection**
- **Brain dump:** type `300 grab, 200 lunch gcash, 60 snack` and check the list. It works offline.
- **Receipts:** paste a screenshot or pick a photo on iPhone, or drag and drop on the Mac. Read on the device, then discarded.
- **Automatic logging:** Apple Shortcuts hands Maya texts and Landbank emails to CashSnap, with Undo.
- Also from Siri, Control Center, the Lock Screen and Back Tap.
- A Home Screen widget shows what is safe to spend each day, and stays hidden when your balances are. The medium size has a button that opens quick log.

The [guide](docs/GUIDE.md) explains how each part works, including privacy, prices, backups and export.

## Quick start

You need a Mac with Xcode 26 or later and a free Apple ID. There are no packages to install.

1. Clone it, and copy the example settings. Git ignores your copy.

   ```bash
   git clone https://github.com/saintkurt05/CashSnap.git
   ```
   ```bash
   cd CashSnap && cp Config/Secrets.xcconfig.example Config/Secrets.xcconfig
   ```

2. In `Config/Secrets.xcconfig`, set `APP_BUNDLE_ID` to an ID nobody else has. The CoinGecko key is optional.
3. Open `Pitaka.xcodeproj` (the project keeps its first name). Add your Apple ID in Xcode under Settings > Apple Accounts, then choose your **Personal Team** under Signing & Capabilities.
4. Run it on your iPhone, then on **My Mac**.
5. With both on the same Wi-Fi, open Sync on each, check that the 4-digit codes match, and confirm.

Only looking? Skip steps 2 to 5 and run it on a simulator or your Mac. To see it with invented data, tick `-screenshot-demo` under Product > Scheme > Edit Scheme > Run > Arguments. It never opens a real ledger. `scripts/capture-screenshots.sh` retakes the pictures above.

## Bring your own Claude

Live somewhere else, or use other banks? Open the folder in [Claude Code](https://claude.com/claude-code). It reads [`CLAUDE.md`](CLAUDE.md), which holds the rules that keep the money math and your data safe. Then paste one of these:

**Your country and currency**
```text
Following CLAUDE.md, change the base currency from PHP to EUR, set my payday to monthly on the 25th, and adjust the transfer fees to match.
```

**Your banks**
```text
Following CLAUDE.md, replace Maya, GCash and Landbank with my banks: [names]. Mark which ones I spend from, pick card colors that pass the contrast tests, and point the starter bills at them.
```

**Your bank's messages**
```text
Following CLAUDE.md, add automatic logging for my bank's alerts. Here is an example with the numbers changed: "[message]". Add tests that use invented data only.
```

By hand, start with [`AppDefaults.swift`](Pitaka/Config/AppDefaults.swift). It loads only into an empty ledger, so change it before you log real data. The starter bill prices are examples.

## License

Code is under the [MIT License](LICENSE).

The logos in `Assets.xcassets/Logos` (Landbank, Maya, GCash, MariBank, GoTyme, Claude, YouTube, Spotify and iCloud) are trademarks of their owners. They are not covered by the MIT License, and this project isn't affiliated with or endorsed by those companies. To leave them out, delete that folder, the `logo:` values and the `billLogos` lines in `AppDefaults.swift`. The app then shows initials and system icons.
