# Pitaka

Calm, native iOS tracker for accounts, bills and crypto. SwiftUI, SwiftData, Swift 6, iOS 18+. No third-party packages, no backend, no accounts.

## Commands

```bash
# Build
xcodebuild build -project Pitaka.xcodeproj -scheme Pitaka -destination 'generic/platform=iOS Simulator'
# Test (use a simulator from `xcrun simctl list devices available`)
xcodebuild test -project Pitaka.xcodeproj -scheme Pitaka -destination 'platform=iOS Simulator,name=iPhone 17'
# One suite
xcodebuild test -project Pitaka.xcodeproj -scheme Pitaka -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:PitakaTests/LedgerTests
```

Launch arguments: `-UseSampleData` (in-memory store, invented activity), `-OfflinePrices` (fixed prices, no network).
New files under `Pitaka/` join the target automatically. Don't edit `project.pbxproj` for them.
Finish every change with a warning-free build and passing tests.

## Where things go

- `Pitaka/Config/AppDefaults.swift`: base currency, accounts, pockets, coins, bills, logos, categories, fees, crypto switch. **Start here for any customization.**
- `Models/` SwiftData models. `Services/` ledger, totals, bill dates, prices, seeds. `Services/Protocols/` price and rate protocols. `Services/Export/` summary and backup. `ViewModels/` `@MainActor` state.
- `Theme/` colors, spacing, appearance. `Components/` shared views. `Intents/` App Intents.
- `Features/{Overview,Accounts,Bills,Activity,QuickLog,Settings}/` screens, one folder per feature.
- Key types: `AccountCardDeckView` (card stack), `ActivityView` and `ActivityFilter` (search and filters), `MonthReview` (monthly numbers) and `MonthReviewSheet`, `ReconcileSheet`, `SubscriptionLogoBadge`.

## Money rules

- `Decimal` only, for every amount, quantity, fee and rate. Never `Double` or `Float`, not even briefly. Build from strings or integers: `Decimal(string: "0.1")`, not `Decimal(0.1)`.
- SwiftData rounds `Decimal` to about 15 digits. Store text (`amountRaw`) behind a computed `Decimal` using `DecimalStorage`, as existing models do.
- Balances are derived from transactions. Never store or overwrite one. Corrections are `adjustment` rows from `LedgerService.reconcile`.
- Only `LedgerService` creates, edits or deletes transactions, from the UI and from App Intents alike.
- An account with pockets is a container. Post to its pockets, never to it.
- Coins with `isWatchlistOnly` count as zero in every total.
- Wrap every balance and coin quantity on screen in `.privacyMasked()`. Put amounts in `ValueRow` or `AdaptiveRow` so hidden bars line up.
- Totals live in value types: `NetWorth`, `SafeToSpend`, `BillTotals`, `LedgerTotals`, `MonthSummary`, `MonthReview`. Screens display them and never add money up themselves.
- Show numbers through `Format`. Don't write currency symbols in code; the base currency comes from `AppDefaults`.
- A converted figure needs its rate and age visible. Label sample prices as samples. Never show a made-up number when a rate is missing.

## Design rules

- Four tabs at most: Overview, Accounts, Bills, Activity. Each screen does one job.
- Never add streaks, quests, badges, mascots, tips of the day, in-app AI chat or multi-chart dashboards.
- Prefer native: `List`, `Form`, sheets, SF Symbols, system materials and fonts. No custom navigation.
- Use `AppTheme` colors and `Space` spacing. Text is `ink` or `muted`, filled buttons `action`, meaning `gain`, `loss`, `caution`. No raw colors or padding numbers in screens. `ThemeTests` enforces contrast.
- Put `.themedScreen()` on every List, Form or ScrollView, `.themedRows()` on the `Group` inside a List or Form, and `.themedCard()` on free-standing cards.
- `AppAppearance` holds System, Light or Dark. The root applies it to the whole app; screens never set a color scheme, except in previews.
- Money uses `.monospacedDigit()`. Color never carries meaning alone; pair it with a sign, arrow or word.
- Keep it small: no new dependency, setting, screen or abstraction unless the request needs it. Extend an existing type before adding one, and delete what a change makes unused.
- Every screen handles empty, loading, error and offline. Errors say what to do next.
- Touch targets are at least 44 pt. Check light, dark and the largest accessibility text size.
- Copy is short, plain, sentence case.

## App lock

`AppLock` holds the state and `LockCover` draws it in its own window, because sheets sit above any SwiftUI overlay. Turning it on or off needs a successful check. Test changes in `AppLockTests`.

## Bills and logging

- A bill payment is a `Transaction` of type `.recurringBill` with `bill` and `billPeriodKey` set. There is no separate log table.
- `RecurringBillProcessor` logs due bills that have Log automatically on. The Log now button uses `LedgerService.log`. Both check the logged rows as well as `lastLoggedPeriodKey`, so repeating a call is safe.
- `LogExpenseIntent` and `PitakaShortcuts` in `Intents/` serve Siri, the Action button and the Lock Screen. They use the same container as the app, `AppStore.shared`.
- Write a rate to the ledger only if it was published: use `MarketStore.liveRate` or `FXQuote.publishedRate`, never `usdRate`.
- Receipts: `ReceiptOCRService` (Vision, rows) → `ReceiptParser` (text to `ParsedReceipt`) → `QuickLogModel.apply`. The first two know nothing about SwiftUI or SwiftData, so an extension can reuse them.
- A receipt only fills in the sheet; the person saves it. Leave a field nil rather than guess. Never store, log or send the image or its text. Money sent to someone else is an expense, not a transfer. A cash-in is a transfer, never income.
- Brain dump: `RuleExpenseParser` answers at once, with `AlertReader` handling bank messages through the receipt rules. `BrainDumpRouter` asks the language model only when the rules left something unclear. The model may change words, never amounts; `ModelExpenseParser.merge` enforces it. Unread text is always shown and kept.
- `QuickLogModel` works out the last-used account from the ledger. Don't store it anywhere else.

## Changing stored data

Safe without a migration, checked by upgrading a store in place:
- Adding an enum case, an optional property, or a property with a default value.
- Editing `AppDefaults`. Seeds only apply to an empty ledger.

Needs a migration (steps are in `Models/PitakaSchema.swift`): renaming, removing or retyping a stored property.

**A new stored property also belongs in `LedgerBackup`**, or restoring loses it. Add it to the record as an optional, to `init(of:)` and to `replaceEverything`, raise `currentVersion`, and fill it in `ExportTests`.

Never rename or reuse enum raw values, or category `id`s. They are in people's databases and backups.

Keep a `ModelContainer` alive as long as its context, in tests too: a context without one crashes. Accounts and coins refuse deletion while entries point to them.

## Export and backup

- `SnapshotExport` is the anonymized monthly summary. Never add account, pocket or bill names, balances, notes, tags, references, ids, exact dates or coins. `ExportTests` plants markers in every text field and fails if one appears.
- `LedgerBackup` is the complete, unencrypted copy. `read` checks the whole file first. `restore` replaces everything in one save, so a failure leaves the ledger as it was. Keep it to one save.

## Recipes

**Change banks or currency:** edit `institutions` and `baseCurrencyCode` in `AppDefaults.swift`. Point each bill's `fundingAccount` at a name that still exists. Name a logo in `logo:`. Pick a card surface with `card:`. Run `SeedTests`, then erase or reinstall the app to load the new seeds.

**Add a logo:** add a trimmed, transparent image set to `Assets.xcassets/Logos`. For an account or starter bill, name it in `logo:`. To offer it in the bill editor, add a `BillLogo` line to `billLogos`. Tests fail if the image is missing.

**Add a card surface:** add a case to `CardStyle` and its colors to `AccountCardTheme`. `CardTests` enforces 4.5:1 contrast.

**Add a bill category:** add a case to `BillCategory` in `Models/Enums.swift`, then fill in the switches the compiler flags.

**Add an account type:** add a case to `AccountKind`, then fill in `title` and `symbolName`. A credit card holds a negative balance: seed it with `isSpendable: false`, and check that totals read correctly.

**Add a transaction type:** add a case to `TransactionType`, then decide its effect in `Transaction.sourceAccountDelta`, whether it is `isSpending`, and how `LedgerService` validates it. Add a `LedgerTests` case.

**Support another receipt:** add its lines to `ReceiptTests` with invented names and numbers, then adjust `ReceiptParser`. For a new bank, add a `Provider` case and its spellings.

**Teach the brain dump a word:** add it to `categoryKeywords` in `AppDefaults`.

**Use another language model:** conform a type to `EntrySuggesting` and return it from `AppConfiguration.makeLanguageModel()`, or return nil for rules only. A model that isn't on the device breaks the privacy promise below: ask the person first and update the README.

**Turn off crypto:** set `cryptoEnabled = false`. Check that flag before showing any crypto UI.

**Change a price source:** write a type conforming to `CryptoPriceService` and return it from `AppConfiguration.makePriceService()`.

## Concurrency and services

- Swift 6 mode with complete checking. Services are `actor`s; view models are `@MainActor @Observable`. Don't silence errors with `@unchecked Sendable` or `nonisolated(unsafe)`.
- Models never cross actors. Pass values or a `PersistentIdentifier`.
- Previews and tests use `MockCryptoPriceService` or an injected transport. They must never touch the network.

## Privacy

- No analytics, no keys in the repo, no network calls except prices and exchange rates. Data leaves only when the person shares a file.
- Personal settings go in `Config/Config.xcconfig` and `CLAUDE.local.md`. Both are gitignored.
