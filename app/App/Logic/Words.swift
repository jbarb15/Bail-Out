import Foundation

/// Plain comparisons of what was heard.
enum Words {
    static func pieces(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
    }
    static func plain(_ text: String) -> String { pieces(text).joined(separator: " ") }

    /// The app's own name, however the speech engine writes it, and what followed.
    static func called(_ text: String) -> String? {
        var all = pieces(text)
        while let first = all.first, ["hey", "ok", "okay", "hi"].contains(first) { all.removeFirst() }
        for name in [["bail", "out"], ["bailout"], ["bale", "out"], ["bell", "out"], ["bailed", "out"]] where Array(all.prefix(name.count)) == name {
            let last = name.last!
            // From the original, so that capitals and marks stay.
            guard let end = text.range(of: last, options: .caseInsensitive)?.upperBound else { return "" }
            return String(text[end...].drop { !$0.isLetter && !$0.isNumber })
        }
        return nil
    }

    private static let filler: Set<String> = ["please", "now", "okay", "ok", "hey", "wait", "no", "just", "bail", "out", "bailout", "right", "there", "it", "that", "all", "everything", "oh"]
    /// Only a stop and nothing else. "Stop the timer" is a request.
    static func isStop(_ text: String) -> Bool {
        let all = pieces(text)
        if all.isEmpty || all.count > 6 { return false }
        let joined = all.joined(separator: " ")
        if ["never mind", "nevermind", "cancel that", "cancel", "abort", "forget it", "hold on", "bail out", "bailout"].contains(joined) { return true }
        return all.contains("stop") && all.allSatisfy { $0 == "stop" || filler.contains($0) }
    }
    /// For while something is under way. Stopping once too often does no harm.
    static func endsInStop(_ text: String) -> Bool { pieces(text).last == "stop" }
    /// `about` is what the question was about, because people repeat it: “yes, tap Submit”.
    static func isYes(_ text: String, about: String = "") -> Bool {
        let all = pieces(text)
        let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "okay", "ok", "absolutely", "definitely", "correct"]
        let more: Set<String> = ["please", "go", "ahead", "do", "it", "that", "that's", "fine", "right", "of", "course", "thanks", "thank", "you", "bail", "out", "i", "am", "send", "submit",
                                 "tap", "press", "click", "hit", "post", "turn", "in", "hand", "finish", "the", "button", "can", "could", "may", "to", "just", "already", "said", "told", "again",
                                 "want", "sounds", "good", "great", "perfect", "oh", "um", "uh", "well", "and", "keep", "going", "continue", "for", "me", "all", "is", "it's", "this", "so"]
        let named = Set(pieces(about)).subtracting(["no", "not", "don't", "cancel", "stop"])
        guard !all.isEmpty, all.count <= 12 else { return false }
        let joined = all.joined(separator: " ")
        if ["go ahead", "do it", "go for it", "send it", "submit it", "confirm", "please do", "of course", "just do it", "click it", "tap it", "press it", "hit it", "sounds good", "that's right", "keep going", "why not"].contains(joined) { return true }
        return all.contains(where: yes.contains) && all.allSatisfy { yes.contains($0) || more.contains($0) || named.contains($0) }
    }
    static func isNo(_ text: String) -> Bool {
        let all = pieces(text)
        guard let first = all.first else { return false }
        return ["no", "nope", "nah", "don't", "stop", "cancel", "never"].contains(first) || isStop(text)
    }
    static func isGoodbye(_ text: String) -> Bool {
        ["stop listening", "goodbye", "goodbye bail out", "go to sleep", "end session", "turn yourself off", "bail out stop listening", "goodbye bailout"].contains(plain(text))
    }
}
