import Foundation

/// The one file to edit when you fork this app for your own country, banks and routine.
///
/// Accounts, coins and bills below are only read when the ledger is empty (first launch or
/// after erasing). Changing them never alters data you already have. Everything else, such as
/// the base currency and categories, applies on the next launch.
enum AppDefaults {

    // MARK: Money

    /// ISO code every account is kept in. Pick it before you log real data: changing it later
    /// relabels existing amounts, it doesn't convert them.
    static let baseCurrencyCode = "PHP"

    /// Set to false to remove crypto and stablecoins, including coin price requests.
    /// The exchange rate is still fetched, because dollar bills need it.
    static let cryptoEnabled = true

    /// One-tap fees on the Transfer sheet, in the base currency.
    static let transferFeePresets: [Decimal] = [0, 15, 25]

    /// When you get paid, until you choose something else under Safe to spend.
    /// Also `.monthly(day: 31)` for the last day, `.biweekly(anchor:)` with the date of any payday,
    /// or `.flexible(through:)` with the day the money must last to, when no payday is fixed.
    static let payday = PaydaySchedule.kinsenas

    /// Below this much a day, in the base currency, Safe to spend says money is tight.
    static let tightDailyPace: Decimal = 200

    /// How far ahead Overview lists upcoming bills.
    static let upcomingBillDays = 7

    // MARK: Accounts

    /// An institution with pockets is a container: its balance is the sum of its pockets.
    /// `logo` is an image in Assets.xcassets/Logos; leave it out to use a system icon.
    /// `card` picks the card surface: paper, obsidian, ocean, forest, violet or slate.
    /// `isSpendable` decides whether money counts toward Safe-to-Spend.
    static let institutions: [InstitutionSeed] = [
        InstitutionSeed("Cash", kind: .cash, card: .paper),
        InstitutionSeed("Landbank", kind: .bank, logo: "logo-landbank", card: .forest),
        InstitutionSeed("Maya", kind: .eWallet, logo: "logo-maya", card: .obsidian, pockets: [
            PocketSeed("Maya Wallet"),
            PocketSeed("Maya Savings", isSpendable: false),
        ]),
        InstitutionSeed("GCash", kind: .eWallet, logo: "logo-gcash", card: .ocean, pockets: [
            PocketSeed("GCash Wallet"),
            PocketSeed("GSave", isSpendable: false),
        ]),
    ]

    /// Offered when adding or editing an account. Add an image set to Assets.xcassets/Logos, then a line here.
    static let accountLogos: [AccountLogo] = [
        AccountLogo("logo-landbank", name: "Landbank", kind: .bank, card: .forest),
        AccountLogo("logo-maya", name: "Maya", kind: .eWallet, card: .obsidian),
        AccountLogo("logo-gcash", name: "GCash", kind: .eWallet, card: .ocean),
        AccountLogo("logo-maribank", name: "MariBank", kind: .bank, card: .slate),
        AccountLogo("logo-gotyme", name: "GoTyme", kind: .bank, card: .ocean),
    ]

    /// Other names the brain dump accepts for an account with this name. Lowercase.
    static let accountNicknames: [String: [String]] = ["Landbank": ["lbp"], "Maya": ["paymaya"], "MariBank": ["seabank"], "GoTyme": ["go tyme"]]

    // MARK: Coins

    /// Added to the watchlist. `coinID` is the "API ID" on the coin's CoinGecko page.
    static let coins: [CoinSeed] = [
        CoinSeed("tether", symbol: "USDT", name: "Tether", assetClass: .stablecoin),
        CoinSeed("usd-coin", symbol: "USDC", name: "USDC", assetClass: .stablecoin),
        CoinSeed("bitcoin", symbol: "BTC", name: "Bitcoin", assetClass: .crypto),
        CoinSeed("ethereum", symbol: "ETH", name: "Ethereum", assetClass: .crypto),
        CoinSeed("solana", symbol: "SOL", name: "Solana", assetClass: .crypto),
    ]

    // MARK: Bills

    /// Starting points to edit, not live prices. `fundingAccount` names an account or pocket above.
    /// `logo` is an image in Assets.xcassets/Logos; leave it out for initials or an icon.
    static let bills: [BillSeed] = [
        BillSeed("Claude Pro", category: .subscription, amount: 20, currencyCode: "USD", dueDay: 5, fundingAccount: "Maya Wallet", logo: "logo-claude"),
        BillSeed("YouTube Premium", category: .subscription, amount: 189, dueDay: 12, fundingAccount: "GCash Wallet", logo: "logo-youtube"),
        BillSeed("Spotify Premium", category: .subscription, amount: 169, dueDay: 18, fundingAccount: "GCash Wallet", logo: "logo-spotify"),
    ]

    /// Offered in the bill editor's logo strip. Add an image set to Assets.xcassets/Logos, then a line here.
    static let billLogos: [BillLogo] = [
        BillLogo("logo-claude", name: "Claude"),
        BillLogo("logo-youtube", name: "YouTube"),
        BillLogo("logo-spotify", name: "Spotify"),
        BillLogo("logo-icloud", name: "iCloud"),
    ]

    // MARK: Categories

    /// Transactions store the `id`, so rename `name` freely but never change or reuse an `id`.
    /// Symbols are SF Symbols names.
    static let categories: [Category] = [
        Category("food", "Food", symbol: "fork.knife", kind: .expense),
        Category("groceries", "Groceries", symbol: "cart", kind: .expense),
        Category("transport", "Transport", symbol: "bus", kind: .expense),
        Category("shopping", "Shopping", symbol: "bag", kind: .expense),
        Category("health", "Health", symbol: "cross.case", kind: .expense),
        Category("fun", "Fun", symbol: "ticket", kind: .expense),
        Category("other", "Other", symbol: "ellipsis.circle", kind: .expense),
        Category("salary", "Salary", symbol: "briefcase", kind: .income),
        Category("stipend", "Stipend", symbol: "graduationcap", kind: .income),
        Category("allowance", "Allowance", symbol: "banknote", kind: .income),
        Category("freelance", "Freelance", symbol: "laptopcomputer", kind: .income),
        Category("other-income", "Other income", symbol: "plus.circle", kind: .income),
    ]

    /// Logging one of these asks how long it should last, when no payday is fixed.
    static let stretchedIncome: Set<String> = ["stipend", "allowance", "salary"]

    /// Words the brain dump recognizes, by category id. Lowercase, singular. Longer phrases win, so
    /// "grab food" is food and "grab" is transport. Categories also answer to their own name.
    static let categoryKeywords: [String: [String]] = [
        "food": ["lunch", "breakfast", "dinner", "brunch", "snack", "merienda", "coffee", "kape", "milk tea", "restaurant", "jollibee", "mcdo", "mcdonald's",
                 "starbucks", "grab food", "grabfood", "foodpanda", "almusal", "tanghalian", "hapunan", "ulam", "kain", "kumain", "kfc", "chowking", "mang inasal", "samgyup", "pizza", "burger", "cake", "beer"],
        "groceries": ["grocery", "supermarket", "palengke", "market", "bigas", "rice", "sm supermarket", "puregold", "robinsons", "alfamart", "sari sari", "tubig", "eggs"],
        "transport": ["grab", "angkas", "joyride", "move it", "jeep", "jeepney", "tricycle", "trike", "bus", "taxi", "mrt", "lrt", "beep", "beeptm", "pamasahe", "fare",
                      "gas", "gasoline", "diesel", "shell", "petron", "caltex", "parking", "toll", "easytrip", "autosweep", "commute"],
        "shopping": ["shopee", "lazada", "clothes", "damit", "shoes", "sapatos", "uniqlo", "gift", "regalo", "tiktok shop"],
        "health": ["medicine", "gamot", "vitamin", "doctor", "dentist", "checkup", "mercury drug", "watsons", "hospital", "gym"],
        "fun": ["movie", "sine", "cinema", "game", "concert", "karaoke", "netflix", "spotify", "steam", "inuman"],
        "salary": ["sweldo", "sahod", "payroll"],
        "other": ["rent", "upa", "load", "nagload", "padala", "meralco", "maynilad", "manila water", "electric bill", "kuryente", "internet", "wifi", "pldt", "globe", "converge", "smart"],
        "freelance": ["client", "commission", "raket", "sideline"],
    ]
}
