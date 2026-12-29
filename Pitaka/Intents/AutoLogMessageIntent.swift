import AppIntents

/// Run by a Shortcuts automation when a bank text or email arrives. Never opens the app or asks a question.
struct AutoLogMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "Auto-Log Bank Message"
    static let description = IntentDescription("Reads a payment text or email on this iPhone and adds it to your ledger. Codes, adverts and payments already logged are skipped.")
    static let openAppWhenRun = false
    /// Works while locked: it only adds a row and never reads a balance back.
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Message Text", inputConnectionBehavior: .connectToPreviousIntentResult)
    var message: String

    @Parameter(title: "From", description: "Used only when the message doesn’t name its bank or wallet.")
    var bank: BankChoice?

    static var parameterSummary: some ParameterSummary {
        Summary("Auto-log \(\.$message)") { \.$bank }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let outcome = try MessageIngestionProcessor(context: ExpenseLogger.sharedContext()).ingest(message, bank: bank?.provider)
        await AutoLogNotificationManager.shared.post(outcome)
        return .result()
    }
}

enum BankChoice: String, AppEnum {
    case maya, gcash, landbank

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bank or wallet"
    static let caseDisplayRepresentations: [BankChoice: DisplayRepresentation] = [.maya: "Maya", .gcash: "GCash", .landbank: "Landbank"]
    var provider: ParsedReceipt.Provider {
        switch self {
        case .maya: .maya
        case .gcash: .gcash
        case .landbank: .landbank
        }
    }
}
