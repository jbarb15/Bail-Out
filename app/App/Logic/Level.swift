import Foundation

/// How much thought goes into each step. More thought costs more and takes longer.
enum Level: String, CaseIterable {
    case fast, smart, smartest

    var model: String {
        switch self {
        case .fast: return "claude-haiku-5-5"
        case .smart: return "claude-sonnet-5-6"
        case .smartest: return "claude-opus-5-6"
        }
    }
    var name: String {
        switch self {
        case .fast: return "Cheapest"
        case .smart: return "Smart"
        case .smartest: return "Smartest"
        }
    }
    static func effort(_ model: String) -> String { model == Level.fast.model ? "low" : "medium" }
    /// A short, plain request that only needs to be found on the screen.
    static func light(_ words: String) -> Bool {
        let all = Words.pieces(words)
        return all.count <= 8 && heavy.isDisjoint(with: all)
    }
    private static let heavy: Set<String> = ["why", "how", "what", "what's", "which", "who", "when", "where", "explain", "write", "draft", "essay", "plan", "compare", "best", "better", "good", "help", "fix", "solve", "answer",
                                             "summarize", "summary", "figure", "make", "create", "find", "tell", "think", "check", "correct", "rewrite", "improve", "translate", "calculate", "ready", "finish", "need", "idea", "ideas", "should", "same", "similar"]
    /// Another model answers when this one won't. There is none behind Haiku.
    static func backed(_ model: String) -> Bool { model != Level.fast.model }
}
