import Foundation

// Where a dictation lands, as far as style is concerned. Coding has no entry: it is left as written.
enum StyleContext: String, CaseIterable, Identifiable {
    case messages, email, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .messages: return "Messages"
        case .email: return "Email"
        case .other: return "Other"
        }
    }

    var defaultStyle: WritingStyle { self == .messages ? .casual : .formal }

    init?(_ context: AppContext) {
        switch context.category {
        case .coding: return nil
        case .messaging: self = .messages
        default: self = context.isEmail ? .email : .other
        }
    }
}

// The three ways to write a sentence. Each is a post-pass, not a prompt rule: it holds on the
// rule-based path and costs nothing on the cached prompt prefix.
enum WritingStyle: String, CaseIterable, Identifiable {
    case formal, casual, veryCasual
    var id: String { rawValue }

    // The name is written in its own style.
    var title: String {
        switch self {
        case .formal: return "Formal."
        case .casual: return "Casual"
        case .veryCasual: return "very casual"
        }
    }

    // Capitalised and ended with a period, which every style starts from.
    static let sampleText = "Hey Sam, I can send the draft by Friday."

    // Drawn with the real post-pass so the preview cannot disagree with what lands at the cursor.
    var sample: String { apply(Self.sampleText, vocabulary: []) }

    func apply(_ text: String, vocabulary: [String]) -> String {
        switch self {
        case .formal:
            guard let last = text.last, last.isLetter || last.isNumber, !text.contains("\n") else { return text }
            return text + "."
        case .casual:
            return LLMCleaner.droppingTrailingPeriod(text)
        case .veryCasual:
            return LLMCleaner.droppingTrailingPeriod(
                LLMCleaner.lowercaseSentenceStarts(text, keeping: vocabulary))
        }
    }

    // The old pair of switches, folded into one style. Both off was the default, not a choice, so it
    // carries nothing and each context starts on its own default.
    static func migrated(lowercase: Bool, period: Bool) -> WritingStyle? {
        lowercase ? .veryCasual : (period ? .formal : nil)
    }

    private static func key(_ context: StyleContext) -> String { "style.\(context.rawValue)" }

    static func load(from defaults: UserDefaults) -> [StyleContext: WritingStyle] {
        let legacy = ["lowercaseSentences", "endWithPeriod"]
        let hadLegacy = legacy.contains { defaults.object(forKey: $0) != nil }
        let carried = migrated(lowercase: defaults.bool(forKey: "lowercaseSentences"),
                               period: defaults.bool(forKey: "endWithPeriod"))
        var styles: [StyleContext: WritingStyle] = [:]
        for context in StyleContext.allCases {
            styles[context] = defaults.string(forKey: key(context)).flatMap(WritingStyle.init(rawValue:))
                ?? carried ?? context.defaultStyle
        }
        if hadLegacy {
            if carried != nil { save(styles, to: defaults) }
            legacy.forEach(defaults.removeObject(forKey:))
        }
        return styles
    }

    static func save(_ styles: [StyleContext: WritingStyle], to defaults: UserDefaults) {
        for (context, style) in styles { defaults.set(style.rawValue, forKey: key(context)) }
    }
}
