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
    private static let vague: Set<String> = ["it", "this", "that", "there", "here", "one", "and", "then", "first", "second", "third", "last", "top", "bottom", "left", "right", "link", "picture", "image", "icon", "box", "field", "twice", "again", "outside", "anywhere"]
    private static func press(_ keys: String, _ why: String) -> Move { .press(Chord(keys)!, times: 1, why: why, commits: false) }
    /// Words that show there is more to the request than a name.
    private static let more: Set<String> = ["and", "then", "in", "on", "to", "my", "a", "an", "with", "from", "for", "about", "it", "this", "that", "new", "up", "of", "at"]

    /// The steps of the whole request, or nil when Claude has to think about it.
    static func steps(_ words: String) -> [Move]? {
        if let move = move(words) { return [move] }
        let line = trimmed(words)
        for (start, app) in [("google ", "safari")] + ["safari", "chrome", "google chrome"].flatMap({ app in
            ["open", "go to", "switch to"].flatMap { verb in ["search for", "search", "look up", "google"].map { ("\(verb) \(app) and \($0) ", app) } }
        }) where line.hasPrefix(start) { return search(String(line.dropFirst(start.count)), app) }
        for (end, app) in [(" on safari", "safari"), (" in safari", "safari"), (" on chrome", "chrome"), (" in chrome", "chrome"), (" on google", "safari"), (" on the web", "safari"), (" on the internet", "safari")] where line.hasSuffix(end) {
            for verb in ["search for ", "look up ", "search "] where line.hasPrefix(verb) && line.count > verb.count + end.count {
                return search(String(line.dropFirst(verb.count).dropLast(end.count)), app)
            }
        }
        return nil
    }
    private static func search(_ words: String, _ app: String) -> [Move]? {
        // More than one thing to do, or something only the screen explains.
        let all = words.split(separator: " ").map(String.init)
        guard !all.isEmpty, !Cutter.unfinished(words), Set(all).isDisjoint(with: ["and", "then", "this", "that", "it", "these", "those", "them", "my", "chrome"]) else { return nil }
        return [.open(app: app), press("cmd+t", "new tab"), .type(text: words, into: "address bar", enter: true, commits: false)]
    }
    /// The last thing once more.
    static func again(_ words: String) -> Bool {
        ["again", "more", "do it again", "do that again", "once more", "one more time", "one more", "a little more", "a bit more", "keep going", "further", "even more", "and again"].contains(trimmed(words))
    }

    static func move(_ words: String) -> Move? {
        let line = trimmed(words)
        switch line {
        case "go home", "home screen", "go to the home screen", "go to home screen", "show the home screen": return press("home", "home screen")
        case "scroll down", "scroll", "scroll down more", "keep scrolling": return .scroll(.down, share: 0.4, x: 0.5, y: 0.5)
        case "scroll up", "scroll up more": return .scroll(.up, share: 0.4, x: 0.5, y: 0.5)
        case "scroll down a little", "scroll down a bit", "scroll down a little bit": return .scroll(.down, share: 0.2, x: 0.5, y: 0.5)
        case "scroll up a little", "scroll up a bit", "scroll up a little bit": return .scroll(.up, share: 0.2, x: 0.5, y: 0.5)
        case "page down", "scroll down a page": return .scroll(.down, share: 0.65, x: 0.5, y: 0.5)
        case "page up", "scroll up a page": return .scroll(.up, share: 0.65, x: 0.5, y: 0.5)
        case "undo", "undo that", "undo it": return press("cmd+z", "undo")
        case "redo", "redo that", "redo it": return press("cmd+shift+z", "redo")
        case "new tab", "open a new tab", "open new tab": return press("cmd+t", "new tab")
        case "close tab", "close the tab", "close this tab": return press("cmd+w", "close tab")
        case "reopen tab", "reopen the tab", "reopen the last tab", "reopen that tab": return press("cmd+shift+t", "reopen tab")
        case "next tab", "go to the next tab": return press("ctrl+tab", "next tab")
        case "previous tab", "last tab", "go to the previous tab": return press("ctrl+shift+tab", "previous tab")
        case "reload", "refresh", "reload the page", "refresh the page", "reload this page", "refresh this page": return press("cmd+r", "reload")
        case "zoom in": return press("cmd+=", "zoom in")
        case "zoom out": return press("cmd+-", "zoom out")
        case "select all", "select everything": return press("cmd+a", "select all")
        case "copy", "copy that", "copy this", "copy it": return press("cmd+c", "copy")
        case "paste", "paste it", "paste that", "paste it here", "paste here": return press("cmd+v", "paste")
        case "make it bold", "make that bold", "make this bold": return press("cmd+b", "bold")
        case "make it italic", "make that italic", "make this italic": return press("cmd+i", "italic")
        case "underline it", "underline that", "underline this": return press("cmd+u", "underline")
        case "scroll to the top", "go to the top", "back to the top", "scroll all the way up": return press("cmd+up", "top")
        case "scroll to the bottom", "go to the bottom", "go to the end", "scroll all the way down": return press("cmd+down", "bottom")
        default: break
        }
        for verb in ["tap on ", "tap ", "click on ", "click ", "press on ", "hit "] where line.hasPrefix(verb) {
            var name = line.dropFirst(verb.count)
            if name.hasPrefix("the ") { name = name.dropFirst(4) }
            if name.hasSuffix(" button") { name = name.dropLast(7) }
            let all = name.split(separator: " ").map(String.init)
            // “The blue one” or “the first link” takes eyes.
            guard (1...4).contains(all.count), Set(all).isDisjoint(with: vague), Rules.judge(.find(String(name), commits: false)) == .go else { return nil }
            return .find(String(name), commits: false)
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
