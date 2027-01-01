# CashSnap

Calm, native iPhone and Mac tracker for accounts, bills and crypto. SwiftUI, SwiftData, Swift 6, iOS 18+, macOS 15+, one target for both. No third-party packages, no backend, no accounts. The app is called CashSnap everywhere people see it. The Xcode project, module, types, bundle ID, store (`Pitaka.store`), `pitaka-backup` format and sync key labels keep the first name, Pitaka: renaming them breaks builds, saved data or pairings.

## Commands

```bash
# Build
xcodebuild build -project Pitaka.xcodeproj -scheme Pitaka -destination 'generic/platform=iOS Simulator'   # and 'platform=macOS'
# Test (use a simulator from `xcrun simctl list devices available`)
xcodebuild test -project Pitaka.xcodeproj -scheme Pitaka -destination 'platform=iOS Simulator,name=iPhone 17'
# One suite
xcodebuild test -project Pitaka.xcodeproj -scheme Pitaka -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PitakaTests/LedgerTests
```

Launch arguments: `-UseSampleData` (in-memory store, invented activity), `-OfflinePrices` (fixed prices, no network), `-screenshot-demo` (`ScreenshotDemo`: both, with fixed figures and its own settings, for `scripts/capture-screenshots.sh`). Never take a screenshot of a real ledger.
New files under `Pitaka/` join the target automatically. Don't edit `project.pbxproj` for them.
Finish every change with a warning-free build for iOS and macOS, and passing tests.

## Device & OS baseline

- The test device is an iPhone 13 on iOS 27.2.1: no Apple Intelligence, no Action Button, 4 GB RAM, 6.1" notch (390 × 844 pt).
- Every AI-assisted feature must have a first-class deterministic, on-device path that works identically well on iPhone 13. Never call that path a lesser one; "Parsed locally" is all it says.
- The minimum stays iOS 18.0. Guard newer APIs with `#available`, and `FoundationModels` with `#if canImport` too. Use nothing that needs iOS 27.3.

## Where things go

- `Pitaka/Config/AppDefaults.swift`: base currency, accounts, pockets, coins, bills, logos, categories, fees, crypto switch. **Start here for any customization.**
- `Models/` SwiftData models. `Services/` ledger, totals, bill dates, prices, seeds. `Services/Protocols/` price and rate protocols. `Services/Export/` summary and backup. `ViewModels/` `@MainActor` state.
- `Theme/` colors, spacing, appearance. `Components/` shared views. `Intents/` App Intents.
- `Shared/` compiles into both the app and `PitakaControls/`, the extension with the Control Center button and the Home Screen widget. Keep it to what both need. The widget never opens the ledger: `WidgetUpdater` writes one `SafeToSpendGlance` to the App Group after every save, and only `.hidden` while Privacy Mode or the app lock is on.
- `Features/{Overview,Accounts,Bills,Activity,CoolOff,Goals,QuickLog,Settings}/` screens, one folder per feature.
- Key types: `AccountCardDeckView` (card stack), `CardDrag` and `HoldAndDrag` (reordering it), `ActivityView` and `ActivityFilter` (search and filters), `MonthReview` (monthly numbers) and `MonthReviewSheet`, `ReconcileSheet`, `SubscriptionLogoBadge`, `CryptoTickerRow`, `CryptoDetailChartView`.

## Money rules

- `Decimal` only, for every amount, quantity, fee and rate. Never `Double` or `Float`, not even briefly. Only `Decimal.plotted` may convert, for a chart coordinate. Build from strings or integers: `Decimal(string: "0.1")`, not `Decimal(0.1)`.
- SwiftData rounds `Decimal` to about 15 digits. Store text (`amountRaw`) behind a computed `Decimal` using `DecimalStorage`, as existing models do.
- Balances are derived from transactions. Never store or overwrite one. Corrections are `adjustment` rows from `LedgerService.reconcile`.
- Only `LedgerService` creates, edits or deletes transactions, from the UI and from App Intents alike.
- Every listed entry opens `EntryEditorSheet` with `.tapToEdit`. An edit must keep what the form doesn’t show, such as tags, bill period and market rate; `EntryEditorTests` checks it.
- `LedgerService.setCardOrder` saves the card order in `Account.sortOrder`. Pickers follow it too. An account with pockets is a container. Post to its pockets, never to it. Offer `accounts.postable` in pickers and totals: it leaves out archived accounts.
- Archive and delete only through `AccountLifecycleService`. A deleted account leaves its name on its entries (`accountNameSnapshot`); show `accountLabel`, not `account?.name`. In sync, deleting an account always wins. A ledger may have no accounts.
- Coins with `isWatchlistOnly` count as zero in every total.
- Wrap every balance and coin quantity on screen in `.privacyMasked()`. Put amounts in `ValueRow` or `AdaptiveRow` so hidden bars line up.
- Totals live in value types: `NetWorth`, `SafeToSpendSnapshot`, `BillTotals`, `LedgerTotals`, `MonthSummary`, `MonthReview`. Screens display them and never add money up themselves.
- IOUs: only `DebtLedgerService` changes `DebtPerson`, `DebtEntry` and `DebtPayment`, in one save with their row. `LedgerService` calls it so edits and deletes in Activity stay in step.
- Spending and income totals use `Transaction.ownAmount`, which leaves out `debtPortion`: what others owe of a split bill, or what repaid you. Balances use `amount`.
- Money owed to you never counts in Safe to spend, and in net worth only if Settings says so. What you owe is subtracted from Safe to spend when due in its stretch or overdue; without a date it is only pointed out. A bank message only asks (`DebtMatcher`); it never applies itself.
- A paused purchase (`CoolOffItem`) counts nowhere until bought. `CoolOffVaultService` parks, skips and extends it; `LedgerService` marks it bought in one save with its expense, and undecided again if that is deleted. The vault service touches a transaction only to set or clear `coolOffItemID`. Reminders go through `AutoLogNotificationManager`, the one notification delegate. `DueReminder` plans the ones for bills and debts, and `DueReminderScheduler` keeps them in step. Never put an amount in one.
- `SavingsGoal` money is an earmark: only `SavingsGoalService` changes it, and it writes no row and changes no balance. Pass `goals.setAsideTotal` to every `SafeToSpendCalculator`, or screens disagree. `SafeToSpendCalculator` subtracts it, the buffer, bills and debts due before the next payday, or through the chosen day when payday is `.flexible`, plus overdue ones. Its `forecast` gives a `MoneyForecast`: the last day the money covers at a daily amount, assuming no new money. Its `timeline` gives what is left each day; the two must agree on the first short day. Payday (`PaydaySchedule`), the buffer and the daily amount live in `@AppStorage` as text, never in a model. So do `CategoryLimits`: one monthly limit per expense category, over `ownAmount`, without bills or fees. All of them except the daily amount sync through `SyncPreferencesDTO`. Saving a category in `AppDefaults.stretchedIncome` without a payday opens `StretchIncomeSheet`.
- Show numbers through `Format`. Don't write currency symbols in code; the base currency comes from `AppDefaults`.
- A converted figure needs its rate and age visible. Label sample prices as samples. Never show a made-up number when a rate is missing.

## Design rules

- Exactly four tabs: Overview, Accounts, Bills, Activity. Each screen does one job. Never add streaks, quests, badges, mascots, tips of the day, in-app AI chat or multi-chart dashboards.
- Hold UI work to the UI UX Pro Max and Impeccable skills where installed: accessibility and touch first, then calm, precise craft. Look at the result on screen.
- Prefer native: `List`, `Form`, sheets, SF Symbols, system materials and fonts. No custom navigation.
- Use `AppTheme` colors and `Space` spacing. Text is `ink` or `muted`, filled buttons `action`, meaning `gain`, `loss`, `caution`. No raw colors or padding numbers in screens. `ThemeTests` enforces contrast.
- Put `.themedScreen()` on every List, Form or ScrollView, `.themedRows()` on the `Group` inside a List or Form, and `.themedCard()` on free-standing cards.
- `AppAppearance` holds System, Light or Dark. The root applies it; screens never set a color scheme, except in previews. Money uses `.monospacedDigit()`. Color never carries meaning alone; pair it with a sign, arrow or word. Copy is short, plain, sentence case.
- Keep it small: no new dependency, setting, screen or abstraction unless the request needs it. Extend an existing type before adding one, and delete what a change makes unused.
- Every screen handles empty, loading, error and offline. Errors say what to do next.
- Touch targets are at least 44 pt. Check light, dark and the largest accessibility text size.

## App lock

`AppLock` holds the state and `LockCover` draws it in its own window, because sheets sit above any SwiftUI overlay. Turning it on or off needs a successful check. Test changes in `AppLockTests`. On the Mac, showing hidden balances needs one too: go through `PrivacyMode.set`.

## Bills and logging

- A bill payment is a `Transaction` of type `.recurringBill` with `bill` and `billPeriodKey` set. There is no separate log table.
- `RecurringBillProcessor` logs due bills that have Log automatically on. The Log now button uses `LedgerService.log`. Both check the logged rows as well as `lastLoggedPeriodKey`, so repeating a call is safe.
- `LogExpenseIntent` and `PitakaShortcuts` in `Intents/` serve Siri, Shortcuts and Back Tap. They use the same container as the app, `AppStore.shared`.
- Write a rate to the ledger only if it was published: use `MarketStore.liveRate` or `FXQuote.publishedRate`, never `usdRate`.
- Receipts: `ReceiptOCRService` (Vision, rows) → `ReceiptParser` (text to `ParsedReceipt`) → `QuickLogModel.apply`. The first two know nothing about SwiftUI or SwiftData, so an extension can reuse them.
- A receipt only fills in the sheet; the person saves it. Leave a field nil rather than guess. Never store, log or send the image or its text. Money sent to someone else is an expense, not a transfer. A cash-in is a transfer, never income.
- Brain dump: `RuleExpenseParser` answers at once, with `AlertReader` handling bank messages through the receipt rules. `BrainDumpRouter` asks the language model only when the rules left something unclear. The model may change words, never amounts; `ModelExpenseParser.merge` enforces it. Unread text is always shown and kept.
- `QuickLogModel` works out the last-used account from the ledger. Don't store it anywhere else.

## Automatic logging

- Path: `AutoLogMessageIntent` → `MessageIngestionProcessor` → `BankMessageParser` → `QuickLogModel` → `LedgerService`. A message and a screenshot share one reader and one model, so they always agree.
- Nobody checks these entries first. No amount, no reference, sums that disagree or an unknown account all mean "not logged".
- One payment is one reference: compare through `PaymentReference.canonical`.
- `OwnAccounts` (your own numbers and names) stays in `UserDefaults`. Never put it in a model, backup, export or log.

## Changing stored data

Safe without a migration, checked by upgrading a store in place:
- Adding an enum case, an optional property, or a property with a default value.
- Editing `AppDefaults`. Seeds only apply to an empty ledger.

Needs a migration (steps are in `Models/PitakaSchema.swift`): renaming, removing or retyping a stored property.

**A new stored property also belongs in `LedgerBackup`**, or restoring loses it. Add it to the record as an optional, to `init(of:)` and to `replaceEverything`, raise `currentVersion`, and fill it in `ExportTests`.

Never rename or reuse enum raw values, or category `id`s. They are in people's databases and backups.

Keep a `ModelContainer` alive as long as its context, in tests too: a context without one crashes. Accounts and coins refuse deletion while entries point to them, so unlink first. Check `modelContext != nil` before reading a model a sync may have deleted.

## Sync and Mac

- `SyncMergeEngine` merges, `LocalPeerSyncService` pairs and sends, `DeviceSyncView` shows it. They meet only in `SyncProtocols` and `SyncModels`.
- Save anything a person changed with `context.commit()`: it stamps the change and remembers deletions (`DeletedRecord`). Use `save()` only for prices, seeds and restores. Never name a model property `isDeleted`; SwiftData owns that name.
- Merged ledgers are written through the main context, in one save, after a backup. A background save leaves balances on screen wrong.
- Everything must run on a free Apple ID (Personal Team): no CloudKit, no iCloud or push entitlement, no paid capability, no server. Sync stays on local Wi-Fi.
- Platform differences go in `Services/Platform/`, not in screens. Sheets need `.sheetSize()` for the Mac.

## Export and backup

- `SnapshotExport` is the anonymized monthly summary. Never add account, pocket or bill names, balances, notes, tags, references, ids, exact dates or coins. `ExportTests` plants markers in every text field and fails if one appears.
- `LedgerBackup` is the complete, unencrypted copy. `read` checks the whole file first. `restore` replaces everything in one save, so a failure leaves the ledger as it was. Keep it to one save.

## Recipes

**Change banks or currency:** edit `institutions` and `baseCurrencyCode` in `AppDefaults.swift`. Point each bill's `fundingAccount` at a name that still exists. Name a logo in `logo:`. Pick a card surface with `card:`. Run `SeedTests`, then erase or reinstall the app to load the new seeds.

**Add a logo:** add a trimmed, transparent image set to `Assets.xcassets/Logos`. For an account or starter bill, name it in `logo:`. To offer it in an editor, add a line to `accountLogos` or `billLogos`. Tests fail if the image is missing.

**Add a card surface:** add a case to `CardStyle` and its colors to `AccountCardTheme`. `CardTests` enforces 4.5:1 contrast. **Add a bill category:** add a case to `BillCategory` in `Models/Enums.swift`, then fill in the switches the compiler flags.

**Add an account type:** add a case to `AccountKind`, then fill in `title` and `symbolName`. A credit card holds a negative balance: seed it with `isSpendable: false`, and check that totals read correctly.

**Add a transaction type:** add a case to `TransactionType`, then decide its effect in `Transaction.sourceAccountDelta`, whether it is `isSpending`, and how `LedgerService` validates it. Add a `LedgerTests` case.

**Support another receipt:** add its lines to `ReceiptTests` with invented names and numbers, then adjust `ReceiptParser`. For a new bank, add a `Provider` case and its spellings.

**Read another bank's alerts:** give it a parser like `LandbankMessageParser`, call it first in `ReceiptParser.parse`, and add tests with invented data.

**Small switches in `AppDefaults`:** `categoryKeywords` teaches the brain dump words. `cryptoEnabled = false` turns crypto off; check it before showing any crypto UI.

**Use another language model:** conform a type to `EntrySuggesting` and return it from `AppConfiguration.makeLanguageModel()`, or return nil for rules only. A model that isn't on the device breaks the privacy promise below: ask the person first and update the README.

**Crypto charts:** `CryptoChartService` fetches, thins to 160 points and caches; `MarketStore.series` serves screens. All CoinGecko calls go through `CoinGeckoClient`, which holds the one cooldown. `PriceDisplay` turns US dollars into the currency on screen. Fingers change `CryptoChartModel.selection`, never the chart itself, so dragging stays smooth.

**Change a price source:** write a type conforming to `CryptoPriceService` and return it from `AppConfiguration.makePriceService()`.

## Concurrency and services

- Swift 6 mode with complete checking. Services are `actor`s; view models are `@MainActor @Observable`. Don't silence errors with `@unchecked Sendable` or `nonisolated(unsafe)`.
- Models never cross actors. Pass values or a `PersistentIdentifier`.
- Previews and tests use `MockCryptoPriceService` or an injected transport. They must never touch the network.

## Privacy

- No analytics, no keys in the repo, no network calls except prices, exchange rates and sync with a paired device nearby. Data leaves only then, or when the person shares a file.
- Personal settings and keys go in `Config/Secrets.xcconfig` (copy the `.example`) and `CLAUDE.local.md`. Both are gitignored. No real names, numbers or balances in code, tests or pictures.
