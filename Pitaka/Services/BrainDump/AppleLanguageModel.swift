#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// Apple's on-device model. Works offline; don't swap in the cloud one from the same framework.
@available(iOS 26, macOS 26, *)
actor AppleLanguageModel: EntrySuggesting {
    @Generable
    struct Answer {
        @Guide(description: "Every entry, in the order written", .maximumCount(30))
        var entries: [Item]
    }

    @Generable
    struct Item {
        @Guide(description: "The amount copied exactly as written, such as 300 or 1.5k")
        var amount: String
        @Guide(description: "A fee that belongs to this entry, copied exactly, or an empty string")
        var fee: String
        @Guide(description: "What it was for, in the note's own words, without the amount or account")
        var title: String
        @Guide(description: "One category id from the list")
        var category: String
        @Guide(description: "expense, income or transfer", .anyOf(["expense", "income", "transfer"]))
        var type: String
    }

    private static let prefix = "Note: "
    /// Warmed up and not yet used.
    private var ready: (instructions: String, session: LanguageModelSession)?

    nonisolated var isAvailable: Bool {
        let model = SystemLanguageModel.default
        return model.availability == .available && model.supportsLocale(Locale.current)
    }

    func prepare(instructions: String) {
        guard isAvailable, ready?.instructions != instructions else { return }
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        session.prewarm(promptPrefix: Prompt(Self.prefix))
        ready = (instructions, session)
    }

    func entries(for note: String, instructions: String) async throws -> [SuggestedEntry] {
        // A session is used once, so earlier notes never fill its limited memory.
        let session = ready?.instructions == instructions ? ready?.session : nil
        ready = nil
        let answer = try await (session ?? LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions))
            .respond(to: Self.prefix + note, generating: Answer.self, options: GenerationOptions(temperature: 0)).content
        return answer.entries.map { SuggestedEntry(amount: $0.amount, fee: $0.fee, title: $0.title, category: $0.category, type: $0.type) }
    }
}
#endif
