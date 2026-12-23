import Foundation

/// Whole sentences that mean exactly one step. They need no Claude, cost
/// nothing and happen at once.
enum Instant {
    private static func trimmed(_ words: String) -> String {
        var line = " " + Words.plain(words) + " "
        var before = ""
        while before != line {
            before = line
            for extra in ["please", "okay", "ok", "hey", "can you", "could you", "bail out", "bailout", "now", "just"] where line.hasPrefix(" \(extra) ") { line.removeFirst(extra.count + 1) }
            for extra in ["please", "now", "for me", "thanks", "app"] where line.hasSuffix(" \(extra) ") { line.removeLast(extra.count + 1) }
        }
        return line.trimmingCharacters(in: .whitespaces)
    }
    private static func press(_ keys: String, _ why: String) -> Move { .press(Chord(keys)!, times: 1, why: why, commits: false) }
    /// Words that show there is more to the request than a name.
    private static let more: Set<String> = ["and", "then", "in", "on", "to", "my", "a", "an", "with", "from", "for", "about", "it", "this", "that", "new", "up", "of", "at"]

    static func move(_ words: String) -> Move? {
        let line = trimmed(words)
        switch line {
        case "go home", "home screen", "go to the home screen", "go to home screen", "show the home screen": return press("home", "home screen")
        case "scroll down", "scroll", "scroll down more", "keep scrolling": return .scroll(.down, share: 0.4, x: 0.5, y: 0.5)
        case "scroll up", "scroll up more": return .scroll(.up, share: 0.4, x: 0.5, y: 0.5)
        case "scroll down a little", "scroll down a bit", "scroll down a little bit": return .scroll(.down, share: 0.2, x: 0.5, y: 0.5)
        case "scroll up a little", "scroll up a bit", "scroll up a little bit": return .scroll(.up, share: 0.2, x: 0.5, y: 0.5)
        case "page down", "next page", "scroll down a page": return .scroll(.down, share: 0.65, x: 0.5, y: 0.5)
        case "page up", "previous page", "scroll up a page": return .scroll(.up, share: 0.65, x: 0.5, y: 0.5)
        case "undo", "undo that", "undo it": return press("cmd+z", "undo")
        case "redo", "redo that": return press("cmd+shift+z", "redo")
        default: break
        }
        for verb in ["open up the ", "open up ", "open the ", "open ", "launch ", "switch to ", "go to the ", "go to "] where line.hasPrefix(verb) {
            let name = String(line.dropFirst(verb.count))
            return named(name) ? .open(app: name) : nil
        }
        return nil
    }
    /// "Open Notes and write…" or "In Safari, look up…": the app can open while
    /// the owner is still talking. Only once the word after the name is there.
    static func ahead(_ words: String) -> String? {
        let line = trimmed(words) + " "
        for verb in ["open up ", "open the ", "open ", "launch ", "switch to ", "go to "] where line.hasPrefix(verb) {
            let rest = line.dropFirst(verb.count)
            guard let end = rest.range(of: " and ") ?? rest.range(of: " then ") else { return nil }
            let name = String(rest[..<end.lowerBound])
            return named(name) ? name : nil
        }
        return nil
    }
    private static func named(_ name: String) -> Bool {
        let all = name.split(separator: " ").map(String.init)
        return (1...3).contains(all.count) && !all.contains(where: more.contains)
    }
}
