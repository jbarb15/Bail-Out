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
        case .fast: return "Fast"
        case .smart: return "Smart"
        case .smartest: return "Smartest"
        }
    }
    static func effort(_ model: String) -> String { model == Level.fast.model ? "low" : "medium" }
    /// Another model answers when this one won't. There is none behind Haiku.
    static func backed(_ model: String) -> Bool { model != Level.fast.model }
}
