import Foundation

struct Usage: Equatable {
    var input = 0, cacheWrite = 0, cacheRead = 0, output = 0
    /// Looking something up on the web costs a cent each time.
    var searches = 0
    var prompt: Int { input + cacheWrite + cacheRead }
    static func + (a: Usage, b: Usage) -> Usage {
        Usage(input: a.input + b.input, cacheWrite: a.cacheWrite + b.cacheWrite, cacheRead: a.cacheRead + b.cacheRead, output: a.output + b.output, searches: a.searches + b.searches)
    }
}

/// What Claude has cost today, by Anthropic's prices of December 2026. An
/// estimate: the Console has the real bill.
struct Purse: Equatable {
    var limit: Double
    private(set) var spent: Double
    private(set) var day: String

    init(limit: Double, spent: Double, day: String) { self.limit = limit; self.spent = spent; self.day = day }

    /// Dollars for a million tokens.
    private struct Rate { let input, write, read, output: Double }
    private static func rate(_ model: String, prompt: Int) -> Rate {
        if model.hasPrefix("claude-haiku-5-5") {
            return prompt > 100_000 ? Rate(input: 0.5, write: 0.625, read: 0.05, output: 2.5) : Rate(input: 0.1, write: 0.125, read: 0.01, output: 0.5)
        }
        if model.hasPrefix("claude-sonnet-5") { return Rate(input: 2, write: 2.5, read: 0.1, output: 10) }
        if model.hasPrefix("claude-opus-5-6") { return Rate(input: 4, write: 5, read: 0.2, output: 20) }
        // Dearer than any model this app asks for, so a surprise is never undercounted.
        return Rate(input: 5, write: 6.25, read: 0.5, output: 25)
    }
    static func cost(_ u: Usage, model: String) -> Double {
        let r = rate(model, prompt: u.prompt)
        return (Double(u.input) * r.input + Double(u.cacheWrite) * r.write + Double(u.cacheRead) * r.read + Double(u.output) * r.output) / 1_000_000 + Double(u.searches) * 0.01
    }
    mutating func turn(to today: String) { if today != day { day = today; spent = 0 } }
    mutating func charge(_ u: Usage, model: String, day today: String) {
        turn(to: today)
        spent += Self.cost(u, model: model)
    }
    /// Whether a long answer still fits under the limit.
    /// `kept` is the part Anthropic still has ready from a moment ago.
    func allows(inputTokens: Int, kept: Int = 0, model: String, day today: String) -> Bool {
        let used = today == day ? spent : 0
        return used + Self.cost(Usage(cacheWrite: max(inputTokens - kept, 0), cacheRead: kept, output: Claude.lengthy), model: model) <= limit
    }
    static func today(_ date: Date = Date(), zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
}
