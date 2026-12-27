import AppIntents

/// Logs spending from Siri, Shortcuts, the Action button or the Lock Screen, without opening the app.
struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log expense"
    static let description = IntentDescription("Adds an expense to your ledger. Without an account, uses the one you last paid with for that category.")
    static let openAppWhenRun = false
    /// Works while locked: it only adds a row and never reads a balance back.
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Amount", requestValueDialog: "How much did you spend?")
    var amount: IntentCurrencyAmount

    @Parameter(title: "Category", requestValueDialog: "What was it for?")
    var category: ExpenseCategoryEntity

    @Parameter(title: "Account", description: "Leave empty to use the account you last paid with for this category.")
    var account: AccountEntity?

    @Parameter(title: "Note")
    var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) for \(\.$category)") {
            \.$account
            \.$note
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let logger = ExpenseLogger(context: try ExpenseLogger.sharedContext())
        // The system fills in the currency of the phone's region, so a mismatch is usually not something the person chose.
        if let question = logger.currencyQuestion(for: amount.amount, code: amount.currencyCode) {
            try await requestConfirmation(actionName: .log, dialog: "\(question)")
        }
        let answer = try logger.log(amount.amount, categoryID: category.id, accountID: account?.id, note: note)
        return .result(dialog: "\(answer)")
    }
}
