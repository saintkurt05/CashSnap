# Pitaka

A calm iPhone app for your accounts, bills and crypto. *Pitaka* is Filipino for wallet.

Native SwiftUI and SwiftData, iOS 18+. Your data stays on your phone: no sign-up, no bank connection, no analytics. It starts set up for the Philippines, and one file changes that.

- **Overview:** net worth in three buckets, safe to spend, upcoming bills and this month so far.
- **Accounts:** a stack of cards for cash, banks, e-wallets with pockets, and coins.
- **Bills:** subscriptions and essentials with logos, fixed costs per month, and Log now.
- **Activity:** every entry, with search and filters.
- **Quick logging** from the + button, Siri, the Action button or the Lock Screen.
- **Light and dark**, hidden balances, a Face ID lock, and your data out again whenever you want.

| Overview | Accounts | Bills |
| :---: | :---: | :---: |
| <img src="docs/screenshots/overview.png" width="240" alt="Overview with net worth, safe to spend and upcoming bills"> | <img src="docs/screenshots/accounts.png" width="240" alt="Accounts as a stack of cards for cash, Landbank, Maya, GCash and crypto"> | <img src="docs/screenshots/bills.png" width="240" alt="Bills with one due today and fixed costs per month"> |

| Type or say it all at once | Check it, then save | Dark mode |
| :---: | :---: | :---: |
| <img src="docs/screenshots/brain-dump-text.png" width="240" alt="Brain dump with six entries typed as one line"> | <img src="docs/screenshots/brain-dump-review.png" width="240" alt="The same line read as six entries, ready to save"> | <img src="docs/screenshots/overview-dark.png" width="240" alt="Overview in dark mode"> |

*Every amount shown is invented sample data.*

## Set up

You need Xcode 26 or later. There are no packages to install.

1. Clone the repo and open `Pitaka.xcodeproj`.
2. Pick an iPhone simulator and press Run. No keys or settings needed.

To run it on your own iPhone, create `Config/Config.xcconfig` with your details. Git ignores this file.

```
APP_BUNDLE_ID = com.yourname.pitaka
DEVELOPMENT_TEAM = ABCDE12345
```

Your team ID is in your [Apple Developer account](https://developer.apple.com/account) under Membership. You can also choose the team in Xcode under Signing & Capabilities, but that changes a file Git tracks.

To try the app with invented activity, turn on `-UseSampleData` under Product > Scheme > Edit Scheme > Arguments. It never opens your real ledger. `-OfflinePrices` uses fixed prices without the network.

## Make it yours

Everything local is in [`AppDefaults.swift`](Pitaka/Config/AppDefaults.swift): base currency, banks and pockets, coins, starter bills, logos, categories, transfer fees, and a switch that turns crypto off. Accounts, coins and bills load only into an empty ledger, so set them before you log real data.

The starter bill prices are examples to edit.

### Customize with your own Claude

Open the folder in [Claude Code](https://claude.com/claude-code). It reads [`CLAUDE.md`](CLAUDE.md), which holds this project's rules. Then paste one of these:

- *Replace Maya, GCash and Landbank with my banks: [names]. Change the base currency to USD and adjust the transfer fees to match.*
- *Add a credit card account type. Its balance is what I owe, it lowers my net worth, and it never counts as spendable.*
- *Turn off the crypto section completely, and make sure no empty space or setting is left behind.*
- *Replace the starter bills with mine: rent 12,000 on the 1st from Landbank, internet 1,699 on the 15th from GCash Wallet.*
- *Add the logo in ~/Desktop/netflix.png to the bill editor, and check that it reads well in light and dark.*
- *Change the accent and card colors to match my bank, keeping every contrast test passing.*
- *Add a "Pets" expense category and an "Insurance" bill category without breaking my existing data.*

Put personal preferences for Claude in `CLAUDE.local.md`. Git ignores it.

## How the money works

- **Balances come from the ledger.** Correcting a balance adds a visible adjustment. History is never overwritten.
- **Pockets** hold the money; their institution shows the total. Each pocket is marked spendable or not.
- **Three buckets:** base-currency accounts, US dollar stablecoins, and volatile crypto.
- **Safe to spend** is what your spendable accounts hold, minus every unpaid bill due by the end of this month and anything overdue. Tap it to see the sums.
- **Owned or watched:** a coin becomes owned on your first buy and goes back to watched when you sell the last of it. Watched coins never count.
- **Average buy price leaves out fees**, so fees can be shown separately.
- **Bills** can't be logged twice for the same period. A bill due on the 31st falls on the last day of shorter months.
- **Amounts are exact.** `Decimal` everywhere, stored digit for digit.

## Logging and bills

- **The + button** is on every tab. Type an amount, tap a category, tap Save. The account you last used for that category is already chosen.
- **Transfers** have one-tap fees, or type your own. The fee leaves the source account and counts as spending.
- **From a receipt:** screenshot a GCash, Maya or Landbank receipt, choose Copy and Delete, then tap + and Paste. Or pick it from Photos. Pitaka fills in the amount, fee, date, reference and account. Check it, pick a category if asked, and save.
- **Cash-in texts work too.** A store or kiosk cash-in is logged as a transfer from Cash, with its fee. Keep the sender's name in the screenshot so Pitaka knows the wallet. Import the text or the kiosk slip, not both: their reference numbers differ.
- **Receipts are read on your iPhone.** The picture is never saved or sent. If the reference number is already logged, Pitaka says so.
- **Brain dump:** tap Brain dump to type or dictate several at once, such as `300 grab, 200 lunch gcash, 60 snack cash`. Check the list, then save it in one tap. Anything Pitaka can't read stays in the box.
- **Bank alerts:** paste a Landbank, Maya or GCash message into the brain dump. It picks up the amount, fee, account, merchant and reference number.
- **Apple Intelligence** (iOS 26 and later, on supported iPhones) helps with unfamiliar words. It runs on your phone. Without it, everything still works.
- **A due bill** shows Log now and Skip, on Bills and Overview. Turn on Log automatically and it is logged when you open the app on or after the due date.
- **Pitaka only keeps the record.** It never pays anyone.
- **Fixed costs per month** averages weekly and yearly bills and converts dollar bills at the current rate.
- **Delete a logged payment** and its bill is due again, unless the bill logs itself.
- **Bill logos:** pick one that comes with the app, a photo or a symbol. Without one, a bill shows its initials or an icon.

### Siri and Shortcuts

Open Settings > Shortcuts to see what Pitaka offers. You can ask Siri to log an expense, assign it to the Action button, or add it to the Lock Screen.

## Privacy

- **Hide balances:** the eye button swaps every amount for a bar of fixed width.
- **Face ID lock:** turn it on in Settings. Pitaka then locks whenever you leave it, and the app switcher shows only the lock screen. Your iPhone passcode is the backup.
- **What leaves your phone:** coin names, coin searches and exchange rate requests. Never amounts or accounts. A summary or backup goes only where you send it.

## Appearance

Settings > Appearance follows your iPhone, or stays light or dark.

## Export or back up

Both are in Settings under Your data. They do different jobs.

| | Export summary | Back up |
|---|---|---|
| For | Asking Claude about your spending, or a spreadsheet | Moving to a new phone, or undoing a mistake |
| Holds | Monthly income, spending by category, fees, bills by type, fixed costs | Everything |
| Names, balances, notes, dates | Never. Only the month | All of them, unencrypted |
| Format | JSON or CSV | JSON |
| Can be restored | No | Yes |

You see the exact text of a summary before you share it. Category names come from `AppDefaults.swift`, so keep private details out of them.

Restoring checks the whole file, shows what it holds, and asks before it replaces your current data. If anything fails, your data stays as it was. Settings such as appearance aren't part of a backup, and a backup only opens in an app with the same base currency.

## Prices

| Data | Source | Kept for |
|---|---|---|
| Coins | [CoinGecko](https://www.coingecko.com) | 60 seconds |
| Exchange rate | [Frankfurter](https://frankfurter.dev), then [ExchangeRate-API](https://www.exchangerate-api.com) | 1 hour |

When rate-limited, the app waits before asking again. Offline, it shows the last real prices with their age. A free CoinGecko demo key raises the limit: set `COINGECKO_DEMO_API_KEY` in `Config/Config.xcconfig`. Anyone can extract a key from an app you distribute, so put calls behind your own proxy first.

## Project layout

```
Config/              build settings and Info.plist
Pitaka/
  App/               entry point, database, launch switches
  Config/            AppDefaults.swift, the file to edit
  Models/            SwiftData models and schema versions
  Services/          ledger, totals, bill dates, prices, export and backup
  ViewModels/        screen state
  Features/          screens, one folder per feature
  Components/        shared views
  Theme/             colors, spacing, light and dark
  Intents/           Siri and Shortcuts
  PreviewSupport/    sample data for previews
PitakaTests/
```

## License

Code is under the [MIT License](LICENSE).

The logos in `Assets.xcassets/Logos` (Landbank, Maya, GCash, Claude, YouTube, Spotify and iCloud) are trademarks of their owners. They are not covered by the MIT License, and this project isn't affiliated with or endorsed by those companies. To leave them out, delete that folder, the `logo:` values and the `billLogos` lines in `AppDefaults.swift`. The app then shows initials and system icons.
