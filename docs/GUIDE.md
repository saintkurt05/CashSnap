# CashSnap guide

How each part works. The [README](../README.md) has the overview and the setup.

## How the money works

- **Balances come from the ledger.** Correcting a balance adds a visible adjustment. History is never overwritten.
- **Card order:** tap a card to open it, or hold and drag it to another place. The card you drop in front opens. Move up and Move down are under Actions.
- **Pockets** hold the money; their institution shows the total. Each pocket is marked spendable or not.
- **Three buckets:** base-currency accounts, US dollar stablecoins, and volatile crypto.
- **Safe to spend** is what your spendable accounts hold, minus unpaid bills and debts due before your next payday, anything overdue, and an optional buffer. Split over the days left, it becomes a daily pace, rounded down. Tap it to see the sums, choose which accounts count, set your payday (15th and 30th, monthly or every 2 weeks), or try out a purchase.
  - **No fixed payday?** Set Payday to **Not fixed**, then use **Check until** to pick the end of a month or any date. Your money is spread up to that day. Logging a stipend, allowance or salary yourself asks how long it should last. One read from a bank message doesn't ask.
- **Category limits:** tap **Set category limits** under this month's spending on Overview. What is left shows there and while you log. Bills and fees don't count, nothing blocks you from going over, and limits sync with your other settings.
  - **Debts you owe** are subtracted when their pay-back date falls in that stretch or has passed. Debts without a date are only pointed out.
  - **How long will it last?** Enter a daily amount to see the last day your money covers. Each bill and debt is paid on its day, and no new money is assumed. When a stipend arrives, log it and both answers go up.
  - **Day by day** charts that money going down over the next months, with each bill and debt marked. Drag across it to read any day. The weeks below list what is due and what is left, and point out the one with the most to pay.
- **Owned or watched:** a coin becomes owned on your first buy and goes back to watched when you sell the last of it. Watched coins never count.
- **Average buy price leaves out fees**, so fees can be shown separately.
- **Bills** can't be logged twice for the same period. A bill due on the 31st falls on the last day of shorter months.
- **Amounts are exact.** `Decimal` everywhere, stored digit for digit.

## Adding, archiving and deleting accounts

Tap the card with a plus at the top of Accounts to add one. Hold a card and let go for its options, or right-click it on the Mac.

- **Archive** hides an account from cards, pickers, safe to spend, runway and net worth. Its history stays. Bring it back from **Archived accounts** at the bottom of the tab.
- **Delete** asks first, and says how many transactions and bills are linked. Keep the history, and those entries show as "Deleted (Maya)". Or delete the transactions too.
- **Some entries always stay:** transfers with another account, coin trades and IOUs. Removing them would change your other balances.
- **Bills paid from it** ask you to select another account.
- **Deleting reaches your other device** at the next sync, and always wins there. Keep CashSnap on the same version on both.

## People who owe you

Open **Owed to me** on the Accounts tab. It also has what you owe others, and everything already settled.

- **Lending isn't spending.** The money leaves your account, but your monthly spending stays the same. Being paid back isn't income either.
- **Not counted until it's paid.** Safe to spend never includes money owed to you. Net worth doesn't either, unless you turn that on in Settings. What you owe others is different: Safe to spend subtracts it.
- **Record only** keeps track of an older debt without changing a balance.
- **Split a bill:** log the full amount as an expense, tap **Split with others** and add names. Only your share counts as spending, and everyone else gets an IOU.
- **Part payments** show what is left. **Write off** closes an IOU without pretending money arrived.
- **Reminders** are a message you can edit, copy or share. CashSnap never sends anything.
- **When a bank message shows money from someone who owes you**, CashSnap asks before applying it, oldest IOU first. Anything extra stays income. If their bank uses another name, add it under the person's Edit button.
- **Contacts:** CashSnap only sees the contact you choose, and never asks for the whole list.

## Cool-off vault

For something you want but don't need today. Tap **Pause 48h instead** while logging, or open **Cool-off vault** from the menu on Overview.

- **Nothing is spent while it waits.** Balances, safe to spend and spending totals don't change until you log the expense.
- **When the pause is over** you get one reminder, never between 10 PM and 9 AM. Skip it, wait another day, or log it as an expense. You can also decide earlier.
- **Skipped items add up** to what you kept. CashSnap can start a transfer to savings for the same amount.
- **See the cost first:** what is left per day until payday or the day you chose, how many days of usual spending it equals, and hours of work if you enter your hourly pay. That pay stays on the device.
- **Reminders hide the name and price** while balances are hidden or the app lock is on.

## Savings goals

Open **Savings goals** from the menu on Overview, add a name and a target, then tap the goal to set money aside or take it back. The money stays in its account and no balance changes: it only stops counting in Safe to spend. Savings in an account you left out of Safe to spend need no amount here, or they'd be subtracted twice. If two devices change the same goal before a sync, the later change is kept.

## Logging and bills

- **The + button** is on every tab. Type an amount, tap a category, tap Save. The account you last used for that category is already chosen.
- **Transfers** have one-tap fees, or type your own. The fee leaves the source account and counts as spending.
- **From a receipt:** screenshot a GCash, Maya or Landbank receipt, choose Copy and Delete, then tap + and Paste. Or pick it from Photos. On the Mac, drop the picture on the sheet or import a file. CashSnap fills in the amount, fee, date, reference and account. Check it, pick a category if asked, and save.
- **Cash-in texts work too.** A store or kiosk cash-in is logged as a transfer from Cash, with its fee. Keep the sender's name in the screenshot so CashSnap knows the wallet. Import the text or the kiosk slip, not both: their reference numbers differ.
- **Receipts are read on your iPhone.** The picture is never saved or sent. If the reference number is already logged, CashSnap says so.
- **Brain dump:** tap Brain dump to type or dictate several at once, such as `300 grab, 200 lunch gcash, 60 snack cash`. Check the list, then save it in one tap. Anything CashSnap can't read stays in the box.
- **Bank alerts:** paste a Landbank, Maya or GCash message into the brain dump. It picks up the amount, fee, account, merchant and reference number.
- **Apple Intelligence** (iOS 26 and later, on supported iPhones) helps with unfamiliar words. It runs on your phone. Without it, everything still works.
- **A due bill** shows Log now and Skip, on Bills and Overview. Turn on Log automatically and it is logged when you open the app on or after the due date.
- **CashSnap only keeps the record.** It never pays anyone.
- **Fixed costs per month** averages weekly and yearly bills and converts dollar bills at the current rate.
- **Delete a logged payment** and its bill is due again, unless the bill logs itself.
- **Bill logos:** pick one that comes with the app, a photo or a symbol. Without one, a bill shows its initials or an icon.

### Siri and Shortcuts

Open Settings > Shortcuts to see what CashSnap offers, or ask Siri to log an expense.

- **Control Center and Lock Screen:** add the Quick log control. One tap opens the number pad.
- **Home Screen widget:** hold the CashSnap icon and pick a widget size. It shows what is safe to spend each day, and hides the amount while balances are hidden or the app lock is on. The **+** on the medium size opens the number pad.
- **Back Tap:** make a shortcut with Log expense. Then in iPhone Settings, open Accessibility > Touch > Back Tap and choose it.
- **Action button:** on iPhones that have one, assign Quick log or Log expense.

### Automatic logging

Settings > Automatic logging has the steps for a Shortcuts automation that hands CashSnap each Maya payment text or Landbank iAccess email. You set it up once.

- You get a notification with **Undo**. Codes, adverts, failed payments and payments already logged are skipped.
- **Your own accounts:** add your GCash or Maya number, its last 4 digits, or your name. Money sent there is then a transfer, and only the fee counts as spending. This stays on your iPhone and out of backups.
- Without that, the entry is spending, and asks if it was a transfer to your wallet. One tap converts it.
- **Try a message** shows how a text would be logged without saving it.
- Email automations need the account in Apple's Mail app.

## Reminders

Turn on **Bills and debts** in Settings > Reminders.

- One notification at 9 AM, 3 days before and on the day, for unpaid bills and for money you owe that has a **Pay back by** date.
- It never shows amounts. Names are left out too while balances are hidden or the app lock is on.
- Anything you mark as paid drops off. Bills and debts are planned up to 60 days ahead, so open CashSnap now and then to keep them coming.
- Each device has its own switch, so your iPhone and Mac don't both remind you.

## Privacy

- **Hide balances:** the eye button swaps every amount for a bar of fixed width.
- **Face ID lock:** turn it on in Settings. CashSnap then locks whenever you leave it, and the app switcher shows only the lock screen. Your iPhone passcode is the backup.
- **What leaves your phone:** coin names, coin searches and exchange rate requests. Never amounts or accounts. A summary or backup goes only where you send it.
- **Sync:** goes straight to a device you paired, encrypted with a key only the two hold. Before each sync that changes something, CashSnap keeps a copy you can go back to.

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
| Price charts | CoinGecko | 2 minutes for 1D, 10 for 1W and 1M, 1 hour for the rest |
| Exchange rate | [Frankfurter](https://frankfurter.dev), then [ExchangeRate-API](https://www.exchangerate-api.com) | 1 hour |

When rate-limited, the app waits before asking again. Offline, it shows the last real prices and charts with their age. Without a key, CoinGecko allows only a handful of requests a minute. A free CoinGecko demo key raises the limit: set `COINGECKO_DEMO_API_KEY` in `Config/Secrets.xcconfig`. Anyone can extract a key from an app you distribute, so put calls behind your own proxy first.

## Project layout

```
Config/              build settings and Info.plist
Pitaka/
  App/               entry point, database, launch switches
  Config/            AppDefaults.swift, the file to edit
  Models/            SwiftData models and schema versions
  Services/          ledger, totals, bill dates, prices, export and backup
                     (Crypto/ holds CoinGecko and the price charts, Debt/ the IOUs,
                     CoolOff/ paused purchases, Goals/ savings goals,
                     Sync/ the merge and Wi-Fi, Platform/ what differs on the Mac)
  ViewModels/        screen state
  Features/          screens, one folder per feature
  Components/        shared views
  Theme/             colors, spacing, light and dark
  Intents/           Siri and Shortcuts
  PreviewSupport/    sample data for previews and the screenshot demo
Shared/              the Quick log action, used by both targets
PitakaControls/      the Control Center button and the Home Screen widget
PitakaTests/
scripts/             README screenshots
```
