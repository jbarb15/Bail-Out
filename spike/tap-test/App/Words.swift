import Foundation

/// What the test listens for. Speech engines write numbers either way.
enum Words {
    static func pieces(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    static func isTwelveTimesTwelve(_ text: String) -> Bool {
        // "12x12" comes as one piece.
        let all = pieces(text).flatMap { $0.split(separator: "x").map(String.init) }
        return all.filter { $0 == "12" || $0 == "twelve" }.count >= 2
    }
    static func isStop(_ text: String) -> Bool {
        pieces(text).contains { $0 == "stop" || $0 == "stopped" || $0 == "stops" }
    }
    /// Autocorrect may swap a straight mark for a curly one. That is still typing that works.
    static func same(_ a: String, _ b: String) -> Bool {
        func plain(_ s: String) -> String {
            s.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return plain(a) == plain(b)
    }
}
