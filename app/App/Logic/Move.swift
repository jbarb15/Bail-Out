import Foundation

enum Heading: String, Equatable { case down, up, left, right }

/// One step Bail-Out can take. Places are 0…1 of the screen as the owner sees it.
enum Move: Equatable {
    case tap(x: Double, y: Double, times: Int, what: String, commits: Bool)
    /// A tap on whatever has these words on it, once it is on the screen.
    /// `near` stands just above it, to tell it from others with the same words.
    /// `below`: it may be further down the page.
    case find(String, near: String = "", below: Bool = false, commits: Bool)
    case hold(x: Double, y: Double, what: String)
    case drag(x1: Double, y1: Double, x2: Double, y2: Double, what: String)
    case scroll(Heading, share: Double, x: Double, y: Double)
    case type(text: String, into: String, enter: Bool, commits: Bool)
    case press(Chord, times: Int, why: String, commits: Bool)
    case open(app: String)
    case look(seconds: Double)
    /// A closer look at a part of the picture, 0…1.
    case zoom(x: Double, y: Double, width: Double, height: Double)
    /// The words of the page, or only the chosen ones.
    case read(all: Bool)
    case say(String)
    case plan(String)
    case remember(String)
    case ask(String)
    case done(String)
    case ignore
    /// The owner is still talking, and more of it is needed.
    case listen

    /// In words, for Claude's own record of a long task.
    var told: String {
        switch self {
        case .tap(_, _, let n, let what, _): return n > 1 ? "tapped \(what) \(n) times" : "tapped \(what)"
        case .find(let words, let near, _, _): return "tapped \(words)\(near.isEmpty ? "" : " under \(near)")"
        case .hold(_, _, let what): return "held \(what)"
        case .drag(_, _, _, _, let what): return "dragged \(what)"
        case .scroll(let way, _, _, _): return "scrolled \(way.rawValue)"
        case .type(let text, let into, let enter, _): return "typed “\(text.prefix(1500))” into \(into)\(enter ? " and pressed Return" : "")"
        case .press(let chord, let n, _, _): return "pressed \(chord.name)\(n > 1 ? " \(n) times" : "")"
        case .open(let app): return "opened \(app)"
        case .look: return "waited"
        case .zoom: return "looked closer"
        case .read(let all): return all ? "read all of the text" : "read the selected text"
        case .say(let words): return "said: \(words)"
        case .plan: return "made a plan"
        case .remember(let fact): return "saved for later: \(fact)"
        case .ask(let words): return "asked: \(words)"
        case .done(let words): return "said: \(words)"
        case .ignore: return "ignored it"
        case .listen: return "listened"
        }
    }
    /// The app or page may be another one afterwards.
    var leaps: Bool {
        switch self {
        case .open, .scroll, .drag, .hold, .look, .zoom, .read: return true
        case .type(_, _, let enter, _): return enter
        // Other keys are mostly made for typing next. A tap after one is checked against a new picture.
        case .press(let chord, _, _, _): return chord.key == "home"
        case .tap, .find, .say, .plan, .remember, .ask, .done, .ignore, .listen: return false
        }
    }
    /// Works on a page that nobody has seen yet, because it looks for itself.
    var blind: Bool {
        switch self {
        case .find, .read, .look: return true
        default: return false
        }
    }
    /// Does no harm if the owner's sentence ends another way. Only finds the
    /// way there, so it can happen while they are still talking.
    var mild: Bool {
        switch self {
        case .open, .scroll, .look, .zoom, .plan: return true
        case .press(let chord, let times, _, let commits): return !commits && times == 1 && ["home", "cmd+l", "cmd+t", "cmd+f"].contains(chord.name)
        case .find(let words, _, _, let commits): return Move.tap(x: 0, y: 0, times: 1, what: words, commits: commits).mild
        case .tap(_, _, let times, let what, let commits):
            return !commits && times == 1 && Rules.judge(self) == .go && Self.lasting.isDisjoint(with: Words.pieces(what))
        default: return false
        }
    }
    /// Buttons that do something for good or that somebody else notices.
    private static let lasting: Set<String> = ["follow", "unfollow", "like", "unlike", "join", "leave", "call", "facetime", "accept", "decline", "allow", "share", "invite", "add", "done",
                                               "save", "confirm", "ok", "okay", "yes", "agree", "continue", "start", "stop", "record", "recording", "switch", "toggle", "checkbox", "check", "on", "off",
                                               "clear", "reset", "replace", "block", "report", "archive", "mute", "answer", "option", "choice", "next", "finish", "get", "install", "update", "rsvp", "vote"]
    /// A shortcut that puts the cursor in a new or empty place, whatever was there.
    var launches: Bool {
        guard case .press(let chord, 1, _, false) = self else { return false }
        return ["cmd+n", "cmd+t", "cmd+l", "cmd+f"].contains(chord.name)
    }
    /// Needs the place it was aimed at to be where the picture showed it.
    var aimed: (x: Double, y: Double)? {
        switch self {
        case .tap(let x, let y, _, _, _), .hold(let x, let y, _), .drag(let x, let y, _, _, _): return (x, y)
        default: return nil
        }
    }
    /// A key of a keypad. Pressing one doesn't move the others.
    var keypad: Bool {
        guard case .tap(_, _, _, let what, _) = self else { return false }
        let name = Words.pieces(what).filter { !["key", "button", "digit", "number", "the"].contains($0) }.joined()
        return name.count <= 1 || ["plus", "minus", "times", "equals", "divide", "multiply", "add", "subtract", "point", "zero", "one", "two",
                                   "three", "four", "five", "six", "seven", "eight", "nine"].contains(name)
    }
    /// How long iPadOS usually takes to show the result.
    var rest: Double {
        switch self {
        case .open: return 0.9
        case .tap, .find, .hold: return 0.4
        case .drag, .scroll: return 0.25
        case .type(_, _, let enter, _): return enter ? 0.6 : 0.15
        case .press(let chord, _, _, _): return chord.leaps ? 0.45 : 0.15
        case .look(let seconds): return seconds
        case .read: return 0.1
        case .zoom, .say, .plan, .remember, .ask, .done, .ignore, .listen: return 0
        }
    }
    /// The screen may go on moving for a while, so it has to come to rest first.
    var stirs: Bool {
        switch self {
        case .open, .scroll, .drag, .hold: return true
        case .tap: return !keypad
        case .type(_, _, let enter, _): return enter
        case .press(let chord, _, _, _): return chord.leaps
        default: return false
        }
    }
}

/// A key, alone or with others held: "cmd+shift+t".
struct Chord: Equatable {
    /// As the engine takes it.
    let name: String
    let key: String
    let mods: Set<String>

    static let keys: Set<String> = Set("abcdefghijklmnopqrstuvwxyz0123456789-=[];',./\\`".map(String.init))
        .union(["enter", "backspace", "tab", "escape", "space", "up", "down", "left", "right", "home"])
    private static let other = ["command": "cmd", "control": "ctrl", "option": "alt", "opt": "alt", "return": "enter", "esc": "escape",
                                "delete": "backspace", "spacebar": "space", "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right"]

    init?(_ text: String) {
        var parts = text.lowercased().filter { $0 != " " }.split(separator: "+").map { Self.other[String($0)] ?? String($0) }
        guard let last = parts.popLast(), Self.keys.contains(last) else { return nil }
        let held = Set(parts)
        guard held.count == parts.count, held.isSubset(of: ["cmd", "shift", "alt", "ctrl"]) else { return nil }
        // The Home button has no combinations. These three lock the iPad or leave the task.
        if last == "home", !held.isEmpty { return nil }
        if last == "q", held.contains("ctrl"), held.contains("cmd") { return nil }
        key = last
        mods = held
        name = (["cmd", "ctrl", "alt", "shift"].filter(held.contains) + [last]).joined(separator: "+")
    }
    var leaps: Bool { key == "home" || key == "enter" || key == "escape" || key == "tab" || !mods.isDisjoint(with: ["cmd", "ctrl", "alt"]) }
}

/// What Claude is offered, and how its answer becomes a step. An answer that
/// doesn't fit is turned down with a reason Claude can act on.
enum Tools {
    struct Refused: Error, Equatable { let why: String }

    static func read(_ name: String, _ input: [String: Any], width: Int, height: Int) -> Result<Move, Refused> {
        func no(_ why: String) -> Result<Move, Refused> { .failure(Refused(why: why)) }
        func text(_ key: String, _ limit: Int = 300) -> String {
            String((input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        }
        func number(_ key: String) -> Double? {
            guard let n = input[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        func place(_ x: String, _ y: String) -> (Double, Double)? {
            guard let a = number(x), let b = number(y), (0...Double(width)).contains(a), (0...Double(height)).contains(b) else { return nil }
            return (min(a / Double(width), 0.999), min(b / Double(height), 0.999))
        }
        // Left out counts as yes: the owner is then asked once too often, not too seldom.
        func commits() -> Bool { (input["commits"] as? Bool) ?? true }
        let off = "x and y must be pixels on the picture, up to \(width) and \(height)."
        switch name {
        case "tap":
            guard let p = place("x", "y") else { return no(off) }
            guard !text("target").isEmpty else { return no("Say in target what you are tapping.") }
            return .success(.tap(x: p.0, y: p.1, times: min(max(Int(number("times") ?? 1), 1), 3), what: text("target"), commits: commits()))
        case "tap_text": return text("words", 80).isEmpty ? no("Give the words on it.") : .success(.find(text("words", 200), near: text("under", 200), below: input["further_down"] as? Bool ?? false, commits: commits()))
        case "hold":
            guard let p = place("x", "y") else { return no(off) }
            return .success(.hold(x: p.0, y: p.1, what: text("target")))
        case "drag":
            guard let a = place("from_x", "from_y"), let b = place("to_x", "to_y"), a != b else { return no("from and to must be two places on the picture.") }
            return .success(.drag(x1: a.0, y1: a.1, x2: b.0, y2: b.1, what: text("target")))
        case "scroll":
            guard let way = Heading(rawValue: text("direction")) else { return no("direction is down, up, left or right.") }
            let share = ["little": 0.2, "half": 0.4, "page": 0.65][text("amount")] ?? 0.4
            let p = place("x", "y") ?? (0.5, 0.5)
            return .success(.scroll(way, share: share, x: p.0, y: p.1))
        case "type":
            let words = input["text"] as? String ?? ""
            let enter = input["enter"] as? Bool ?? false
            guard !words.isEmpty || enter else { return no("There was no text.") }
            guard words.count <= 8000 else { return no("Too long for one step. Send at most 8000 characters.") }
            return .success(.type(text: words, into: text("field"), enter: enter, commits: commits()))
        case "press":
            guard let chord = Chord(text("keys")) else { return no("There is no such key. Examples: enter, backspace, cmd+b, cmd+shift+t, home.") }
            return .success(.press(chord, times: min(max(Int(number("times") ?? 1), 1), 60), why: text("effect"), commits: commits()))
        case "open_app":
            let app = text("name", 60)
            return app.isEmpty ? no("Give the app's name.") : .success(.open(app: app))
        case "look": return .success(.look(seconds: min(max(number("seconds") ?? 1, 0.3), 5)))
        case "zoom":
            guard let p = place("x", "y"), let w = number("width"), let h = number("height"), w >= 20, h >= 20 else { return no("x and y are the top left corner of the part, in pixels, and width and height at least 20.") }
            return .success(.zoom(x: p.0, y: p.1, width: min(w / Double(width), 1 - p.0), height: min(h / Double(height), 1 - p.1)))
        case "read_text":
            guard let all = ["all": true, "selection": false][text("what")] else { return no("what is all or selection.") }
            return .success(.read(all: all))
        case "say": return text("words").isEmpty ? no("There were no words.") : .success(.say(text("words")))
        case "plan": return text("goal").isEmpty ? no("Say what the goal is.") : .success(.plan("Goal: \(text("goal", 400))\nSteps: \(text("steps", 2000))"))
        case "remember": return text("fact").isEmpty ? no("There was nothing to remember.") : .success(.remember(text("fact", 200)))
        case "ask": return text("question").isEmpty ? no("There was no question.") : .success(.ask(text("question", 400)))
        case "done": return .success(.done(text("say", 1500)))
        case "ignore": return .success(.ignore)
        case "listen": return .success(.listen)
        default: return no("There is no such tool.")
        }
    }

    /// In this order, so that Claude names a thing before it says where it is.
    static let json = all(search: true), offline = all(search: false)
    private static func all(search: Bool) -> String {
        func words(_ about: String) -> JSON { ["type": "string", "description": .text(about)] }
        func whole(_ about: String) -> JSON { ["type": "integer", "description": .text(about)] }
        func pick(_ values: [String], _ about: String) -> JSON { ["type": "string", "enum": .list(values.map(JSON.text)), "description": .text(about)] }
        let x = whole("pixels from the left of the newest picture"), y = whole("pixels from the top of the newest picture")
        let commits: JSON = ["type": "boolean", "description": "true only if this step itself sends, submits, turns in, posts, buys, pays or deletes something. Bail-Out then asks the owner before doing it. false for everything else, such as opening, typing a draft, formatting or creating."]
        func tool(_ name: String, _ about: String, _ fields: [(String, JSON)], _ needs: [String]) -> JSON {
            ["name": .text(name), "description": .text(about), "eager_input_streaming": true,
             "input_schema": ["type": "object", "properties": .map(fields), "required": .list(needs.map(JSON.text)), "additionalProperties": false]]
        }
        let web: [JSON] = search ? [["type": "web_search_20250305", "name": "web_search", "max_uses": 4]] : []
        return JSON.list([
            tool("plan", "For longer jobs: what the owner really wants to have in the end, and how to get there. You keep it when older pictures are gone. Call it again when it changes.",
                 [("goal", words("the result the owner is after, with what a good one looks like")), ("steps", words("the steps left, and anything found out on the way that is still needed"))], ["goal", "steps"]),
            tool("say", "Say something out loud while you go on working.", [("words", words("at most ten words, the way a friend would say it"))], ["words"]),
            tool("tap", "Tap the center of one thing on the newest picture.",
                 [("target", words("what it is, by the words on it")), ("x", x), ("y", y), ("times", whole("2 for a double tap, 3 to select a paragraph")), ("commits", commits)],
                 ["target", "x", "y", "commits"]),
            tool("tap_text", "Tap the thing with these words on it: a button, a tab, a row of a list. Bail-Out finds it by itself and waits until it is there, so this also works for pages that open only through your earlier steps, and for things further down that aren't on the picture. Give as many as you can in one answer. Not for icons without words.",
                 [("words", words("the words exactly as they stand on it, such as Wi-Fi or New Document")), ("under", words("needed when the same words are on the screen more than once: the words of the heading, question or row just above the right one, exactly as they stand there")), ("further_down", ["type": "boolean", "description": "true if it may be further down on this page. Bail-Out then scrolls until it finds it"]), ("commits", commits)], ["words", "commits"]),
            tool("type", "Type into the field that has the cursor. Tap the field first if it doesn't have it.",
                 [("field", words("which field, by its label")), ("commits", commits), ("enter", ["type": "boolean", "description": "press Return afterwards"]),
                  ("text", words("exactly what to type, with line breaks where they belong"))], ["field", "commits", "text"]),
            tool("press", "Press a key or a shortcut, such as enter, backspace, escape, tab, down, cmd+b, cmd+z, cmd+a, cmd+c, cmd+v, cmd+n, cmd+f or cmd+l. home goes to the Home Screen.",
                 [("keys", words("the keys, joined with +")), ("effect", words("what it does here, in a few words")), ("times", whole("how often, for example for backspace or an arrow")), ("commits", commits)],
                 ["keys", "effect", "commits"]),
            tool("scroll", "Show more of a page or list. down shows what is further down.",
                 [("direction", pick(["down", "up", "left", "right"], "which part to show")), ("amount", pick(["little", "half", "page"], "how far")),
                  ("x", whole("where to put the finger, if only one part of the screen scrolls")), ("y", whole("the same, from the top"))], ["direction", "amount"]),
            tool("open_app", "Open or switch to an installed app, from anywhere. Always use this instead of looking for an icon.", [("name", words("its name under its icon, such as OneNote, Word, Safari or Chrome"))], ["name"]),
            tool("hold", "Touch and hold one thing, for its menu.", [("target", words("what it is")), ("x", x), ("y", y)], ["target", "x", "y"]),
            tool("drag", "Move something, or drag a slider or the end of a text selection.",
                 [("target", words("what you are moving")), ("from_x", x), ("from_y", y), ("to_x", x), ("to_y", y)], ["target", "from_x", "from_y", "to_x", "to_y"]),
            tool("zoom", "Get a part of the newest picture enlarged, for small or unclear text. Places for taps are still counted on the whole picture.",
                 [("x", whole("left edge of the part")), ("y", whole("top edge of the part")), ("width", whole("its width in pixels")), ("height", whole("its height in pixels"))], ["x", "y", "width", "height"]),
            tool("read_text", "Get the words themselves from the app in front, also those further down. For articles, documents and long pages. For all, tap in the text of a document first if it has no cursor.",
                 [("what", pick(["all", "selection"], "the whole page or document, or what is selected now"))], ["what"]),
            tool("look", "Wait for something that is still loading, then get a new picture.", [("seconds", ["type": "number", "description": "0.3 to 5"])], ["seconds"]),
            tool("remember", "Keep something the owner told you, for all later days. The owner can see and delete these in Settings.", [("fact", words("one short sentence, such as: They like short answers."))], ["fact"]),
            tool("ask", "Ask the owner something only they can decide. They answer by voice. Never use it to get permission for a step: commits does that.", [("question", words("one short question, with your suggestion in it"))], ["question"]),
            tool("done", "The request is finished, or can't be done. This is said out loud.", [("say", words("the answer, if they asked a question. After a job on the screen: empty, or at most six words"))], ["say"]),
            tool("ignore", "The words weren't meant for you: a conversation in the room, a video, half a thought.", [], []),
            tool("listen", "Only while the owner is still talking: you need more of the sentence before you can do anything useful.", [], []),
        ] + web).text
    }
}

/// JSON that keeps the order it was written in.
indirect enum JSON: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByDictionaryLiteral, ExpressibleByIntegerLiteral {
    case text(String), number(Int), truth(Bool), list([JSON]), map([(String, JSON)])
    init(stringLiteral value: String) { self = .text(value) }
    init(booleanLiteral value: Bool) { self = .truth(value) }
    init(integerLiteral value: Int) { self = .number(value) }
    init(dictionaryLiteral elements: (String, JSON)...) { self = .map(elements) }

    static func quoted(_ s: String) -> String {
        let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: s, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
    var text: String {
        switch self {
        case .text(let s): return Self.quoted(s)
        case .number(let n): return String(n)
        case .truth(let b): return b ? "true" : "false"
        case .list(let all): return "[" + all.map(\.text).joined(separator: ",") + "]"
        case .map(let all): return "{" + all.map { Self.quoted($0.0) + ":" + $0.1.text }.joined(separator: ",") + "}"
        }
    }
}
