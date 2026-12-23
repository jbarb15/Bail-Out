import Foundation

/// What Bail-Out checks itself, whatever Claude says. Claude can add a
/// question but never remove one.
enum Rules {
    enum Verdict: Equatable { case go, confirm(String), refuse(String) }

    /// The question before a step that can't be taken back.
    static func question(_ move: Move, _ what: String) -> String {
        // Without a word that means yes, in case the microphone hears it.
        if case .tap = move { return "Should I tap “\(what)” now?" }
        return "Should I \(what) now?"
    }

    private static let risky: Set<String> = ["send", "submit", "delete", "erase", "trash", "buy", "purchase", "pay", "checkout", "subscribe", "unsubscribe",
                                             "post", "publish", "discard", "uninstall", "donate", "transfer", "resubmit", "unsubmit", "remove"]
    private static let phrases = ["turn in", "hand in", "place order", "order now", "check out", "sign up", "empty bin", "clear all", "clear history", "reset all", "log out", "sign out", "leave class", "finish attempt", "finish quiz"]
    private static let harmless: Set<String> = ["cancel", "don't", "undo", "keep", "close", "back", "not"]
    /// What backspace deletes for good when it is chosen in a list.
    private static let things: Set<String> = ["email", "emails", "mail", "message", "messages", "conversation", "file", "files", "folder", "document", "photo", "photos", "event", "notebook", "section", "item", "items"]
    private static let letters = ["message", "chat", "reply", "comment", "imessage", "dm", "post", "tweet"]

    static func judge(_ move: Move) -> Verdict {
        switch move {
        case .tap(_, _, _, let what, let commits), .press(_, _, let what, let commits):
            if case .press(let chord, _, _, _) = move {
                if chord.key == "enter", !chord.mods.isDisjoint(with: ["cmd", "ctrl"]) { return .confirm(what.isEmpty ? "send this" : what) }
                if chord.key == "backspace", chord.mods.contains("cmd") { return .confirm(what.isEmpty ? "delete this" : what) }
                // Text that is taken back by backspace can be typed again.
                if chord.key == "backspace", chord.mods.isEmpty {
                    let thing = !things.isDisjoint(with: Words.pieces(what)) && risky(what)
                    return commits || thing ? .confirm(what) : .go
                }
            }
            return commits || risky(what) ? .confirm(what) : .go
        case .find(let words, _, _, let commits): return judge(.tap(x: 0, y: 0, times: 1, what: words, commits: commits))
        case .type(let text, let into, let enter, let commits):
            let field = Words.pieces(into)
            if !Set(field).isDisjoint(with: ["password", "passcode", "passwort", "pin", "passphrase", "otp"]) || Words.plain(into).contains("security code") { return .refuse("password") }
            let named = Words.plain(into)
            if ["card number", "credit card", "debit card", "cvv", "cvc", "expiry", "expiration date", "routing number", "account number", "iban", "social security"].contains(where: named.contains) || looksLikeCard(text) { return .refuse("payment") }
            let talk = letters.contains(where: field.contains)
            if commits || talk && (enter || text.contains("\n")) { return .confirm("send “\(text.prefix(60).split(separator: "\n").first ?? "")”") }
            return .go
        case .drag(_, _, _, _, let what), .hold(_, _, let what):
            return risky(what) ? .confirm(what) : .go
        case .remember(let fact):
            let long = fact.range(of: #"(\d[ -]?){13,}"#, options: .regularExpression) != nil
            return long || !Set(Words.pieces(fact)).isDisjoint(with: ["password", "passwords", "passcode", "pin", "cvv", "cvc", "code", "ssn", "login", "iban"]) ? .refuse("password") : .go
        default: return .go
        }
    }

    /// Said outright by the owner in this very request, such as “send it” or
    /// “submit this”. Asking again would only repeat them. Money and accounts
    /// are always asked about.
    static func ordered(_ what: String, in words: String) -> Bool {
        let all = Words.pieces(words), said = Set(all), name = Words.pieces(what)
        guard said.isDisjoint(with: ["don't", "not", "never", "no", "before", "until", "without", "unless", "draft", "later", "wait", "if", "but", "stop", "nothing", "should"]) else { return false }
        guard Set(name).isDisjoint(with: ["buy", "purchase", "pay", "checkout", "subscribe", "unsubscribe", "donate", "transfer", "order", "sign", "log", "erase", "empty", "uninstall", "leave", "history", "reset", "all"]) else { return false }
        let groups: [Set<String>] = [["send"], ["submit", "resubmit"], ["post", "publish"], ["delete", "trash", "remove", "discard"]]
        let line = " " + all.joined(separator: " ") + " ", label = " " + name.prefix(5).joined(separator: " ") + " "
        // Handing something in has several names.
        let handing = ["submit", "turn in", "turn it in", "turn this in", "hand in", "hand it in", "hand this in"]
        if [" submit ", " turn in ", " hand in "].contains(where: label.contains) { return handing.contains { line.contains(" \($0) ") } }
        // “Text mom” is an order. “Open my email” isn't.
        let verb = all.first { !["please", "can", "could", "would", "you", "hey", "just", "okay", "ok", "now", "go", "bail", "out"].contains($0) } ?? ""
        if name.prefix(4).contains("send"), ["text", "message", "email", "reply"].contains(verb) { return true }
        return groups.contains { !$0.isDisjoint(with: name.prefix(4)) && !$0.isDisjoint(with: said) }
    }

    /// Judged by the name of a button. In a long label, such as a headline,
    /// only the beginning counts.
    static func risky(_ what: String) -> Bool {
        let all = Words.pieces(what).filter { $0 != "the" }
        if let first = all.first, harmless.contains(first), all.count <= 2 || all.count == 3 && all.last == "button" { return false }
        let line = " " + all.prefix(5).joined(separator: " ") + " "
        return all.prefix(all.count <= 4 ? 4 : 2).contains(where: risky.contains) || phrases.contains { line.contains(" " + $0 + " ") }
    }
    /// 13 to 19 digits that pass the check every card number passes.
    static func looksLikeCard(_ text: String) -> Bool {
        let bare = text.filter { $0 != " " && $0 != "-" }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (13...19).contains(bare.count), bare.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        var sum = 0
        for (i, c) in bare.reversed().enumerated() {
            var n = c.wholeNumberValue ?? 0
            if i % 2 == 1 { n *= 2; if n > 9 { n -= 9 } }
            sum += n
        }
        return sum % 10 == 0
    }
}
