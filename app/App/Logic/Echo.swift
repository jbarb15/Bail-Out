import Foundation

/// Tells the owner's words from Bail-Out's own voice, which the microphone
/// hears too. The iPad takes most of it out of the sound, but not always all.
enum Echo {
    /// Nobody says one of these to a line that doesn't have it, except the owner.
    private static let cues: Set<String> = ["stop", "wait", "no", "hey", "actually"]

    /// The places of the words that aren't in the line.
    private static func foreign(_ heard: [String], _ line: String) -> [Int] {
        let own = Words.pieces(line)
        func like(_ word: String) -> Bool {
            // The speech engine often gets the end of a word wrong: "note" for "notes", "stop" for "stopped".
            own.contains { $0 == word || min($0.count, word.count) >= 3 && ($0.hasPrefix(word) || word.hasPrefix($0) || $0.hasSuffix(word)) }
        }
        return heard.indices.filter { !like(heard[$0]) }
    }
    /// Where the owner's words begin, if the owner is talking over the line.
    static func cutsIn(_ heard: String, over line: String) -> Int? {
        let all = Words.pieces(heard), new = foreign(all, line)
        if let cue = new.first(where: { cues.contains(all[$0]) && $0 >= all.count - 4 }) { return new.count < 3 ? cue : new.first }
        return new.count >= 3 ? new.first : nil
    }
    /// Nothing but Bail-Out's own voice.
    static func only(_ heard: String, of line: String) -> Bool { foreign(Words.pieces(heard), line).isEmpty }

    /// The text without its first words.
    static func skip(_ count: Int, _ text: String) -> String {
        var rest = Substring(text)
        for piece in Words.pieces(text).prefix(count) {
            guard let end = rest.range(of: piece, options: .caseInsensitive)?.upperBound else { break }
            rest = rest[end...]
        }
        return String(rest.drop { !$0.isLetter && !$0.isNumber })
    }
}
