import Foundation

func testMapping() {
    for turn in PanelTurn.allCases {
        same(PanelTurn.measured(sent: PanelTurn.feeler, landed: turn.seen(PanelTurn.feeler)), turn)
        for p in [CGPoint(x: 0.72, y: 0.62), CGPoint(x: 0.1, y: 0.9)] {
            let back = turn.seen(turn.panel(p))
            expect(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
        }
    }
    expect(PanelTurn.measured(sent: PanelTurn.feeler, landed: CGPoint(x: 0.5, y: 0.5)) == nil)
    // Measured on the iPad: landscape with the home indicator at the right (way 3).
    same(PanelTurn(way: 3), .threeQuarters)
    same(PanelTurn(way: 1), PanelTurn.none)
    same(PanelTurn(way: 2), .half)
    same(PanelTurn(way: 4), .quarter)
    expect(PanelTurn(way: 0) == nil)
}

func testWords() {
    for s in ["stop", "Stop!", "Okay, STOP", "stop stop stop", "no wait stop", "Stop it.", "never mind", "Cancel that", "bail out stop"] { expect(Words.isStop(s), s) }
    for s in ["stop the timer", "nonstop", "", "don't let it stop working on my essay", "bus stop", "write stop signs are red"] { expect(!Words.isStop(s), s) }
    for s in ["yes", "Yeah.", "yes, go ahead", "do it", "Sure", "yes please", "go ahead", "okay do it", "yes you can press it", "yeah just submit it already", "I said yes", "sounds good"] { expect(Words.isYes(s), s) }
    for s in ["yes but don't send it", "no", "yesterday", "wait yes no", "", "go", "please", "you do it that", "yes change the title first", "yes the other one"] { expect(!Words.isYes(s), s) }
    for s in ["no", "No, don't", "nope", "stop", "don't send it"] { expect(Words.isNo(s), s) }
    expect(!Words.isNo("yes"))
    expect(Words.isGoodbye("Stop listening.") && !Words.isGoodbye("stop"))
}

func testRules() {
    // What the owner said outright needs no question, except for money and accounts.
    for (what, words) in [("Send", "send him a message that I'm late"), ("send “hi”", "text mom hi"), ("Submit", "turn it in"), ("Turn in", "submit my homework"), ("Delete", "delete this page")] { expect(Rules.ordered(what, in: words), what + words) }
    for (what, words) in [("Send", "open my email"), ("Send", "read me that text"), ("Send", "write him that I'm late"), ("Send", "don't send it yet"), ("Submit", "get it ready"), ("Buy now", "buy this"), ("Pay", "pay for it"), ("Delete all", "delete all of it"), ("Next", "send it"),
                          ("Delete", "send it"), ("Submit order", "submit this"), ("Turn in", "send it"), ("Send", "should I send it")] { expect(!Rules.ordered(what, in: words), what + words) }
    func tap(_ what: String, _ commits: Bool = false) -> Rules.Verdict { Rules.judge(.tap(x: 0.5, y: 0.5, times: 1, what: what, commits: commits)) }
    func press(_ keys: String, _ why: String = "", _ commits: Bool = false) -> Rules.Verdict { Rules.judge(.press(Chord(keys)!, times: 1, why: why, commits: commits)) }
    func type(_ text: String, _ into: String, enter: Bool = false, _ commits: Bool = false) -> Rules.Verdict { Rules.judge(.type(text: text, into: into, enter: enter, commits: commits)) }
    same(tap("Bold button"), .go)
    same(tap("Next", true), .confirm("Next"))
    // The word decides, even when Claude says it's harmless.
    for what in ["Send", "Submit", "Turn in", "Delete page", "Buy now", "Post", "Pay", "Turn in button", "the blue Send button", "Close and delete", "Place order", "Send button in the bottom right corner"] {
        same(tap(what), .confirm(what))
    }
    for what in ["Postcard template", "Cancel", "Cancel button", "Don't delete", "Payton's notes", "Sender name", "The history of the post office in America", "New page"] { same(tap(what), .go) }
    same(type("hunter2", "Password field"), .refuse("password"))
    same(type("4111111111111111", "Card number"), .refuse("payment"))
    same(type("4111 1111 1111 1111", "text box"), .refuse("payment"))
    same(type("1234567890123", "text box"), .go)
    same(type("The mitochondria is the powerhouse of the cell.", "page", enter: true), .go)
    same(type("weather in Boston", "address bar", enter: true), .go)
    expect(type("See you at 5", "Message", enter: true) != .go)
    expect(type("line one\nline two", "Message") != .go)
    same(type("See you at 5", "Message"), .go)
    same(press("cmd+b", "bold"), .go)
    same(press("enter", "new line"), .go)
    expect(press("enter", "send the message") != .go)
    expect(press("cmd+enter") != .go)
    expect(press("cmd+backspace") != .go)
    same(press("backspace", "delete the last word"), .go)
    // In a list, the same key deletes the thing itself.
    same(press("backspace", "delete the email"), .confirm("delete the email"))
    same(press("backspace", "delete the line I typed", true), .confirm("delete the line I typed"))
    same(Rules.judge(.open(app: "Send Anywhere")), .go)
}

func testPurse() {
    // Haiku: $0.10 in, $0.125 written, $0.01 read, $0.50 out per million, up to 100,000 tokens in.
    same(Purse.cost(Usage(input: 100_000), model: "claude-haiku-5-5"), 0.01)
    expect(abs(Purse.cost(Usage(input: 1_000_000, output: 200_000), model: "claude-haiku-5-5") - 1.0) < 1e-9)
    expect(abs(Purse.cost(Usage(input: 1000, cacheWrite: 2000, cacheRead: 50_000, output: 400), model: "claude-haiku-5-5") - 0.00105) < 1e-9)
    expect(abs(Purse.cost(Usage(input: 1000, cacheWrite: 2000, cacheRead: 50_000, output: 400), model: "claude-sonnet-5-6") - 0.016) < 1e-9)
    expect(abs(Purse.cost(Usage(input: 1000, cacheWrite: 2000, cacheRead: 50_000, output: 400), model: "claude-opus-5-6") - 0.032) < 1e-9)
    // An unknown model is never undercounted.
    expect(Purse.cost(Usage(input: 1000, output: 1000), model: "claude-next") > Purse.cost(Usage(input: 1000, output: 1000), model: "claude-sonnet-5-6"))
    var p = Purse(limit: 0.50, spent: 0, day: "2026-12-22")
    p.charge(Usage(output: 45_000), model: "claude-sonnet-5-6", day: "2026-12-22")
    expect(abs(p.spent - 0.45) < 1e-9)
    // What Anthropic still has ready costs a small part, so a long conversation doesn't end the day early.
    let nearly = Purse(limit: 0.5, spent: 0.4, day: "d")
    expect(!nearly.allows(inputTokens: 60_000, model: Level.smart.model, day: "d") && nearly.allows(inputTokens: 60_000, kept: 58_000, model: Level.smart.model, day: "d"))
    // allows() adds a long answer to the input: 0.0275 + 0.025 don't fit, 0.0125 + 0.025 do.
    expect(p.allows(inputTokens: 5000, model: "claude-sonnet-5-6", day: "2026-12-22"))
    expect(!p.allows(inputTokens: 5000, model: "claude-opus-5-6", day: "2026-12-22"))
    expect(!p.allows(inputTokens: 11_000, model: "claude-sonnet-5-6", day: "2026-12-22"))
    expect(p.allows(inputTokens: 5000, model: "claude-haiku-5-5", day: "2026-12-22"))
    expect(p.allows(inputTokens: 5000, model: "claude-sonnet-5-6", day: "2026-12-23"))
    p.charge(Usage(output: 1000), model: "claude-sonnet-5-6", day: "2026-12-23")
    expect(abs(p.spent - 0.01) < 1e-9)
    same(Purse.today(Date(timeIntervalSince1970: 1_798_000_000), zone: TimeZone(identifier: "America/New_York")!), "2026-12-22")
}

func testInstant() {
    func open(_ s: String, _ app: String) { same(Instant.move(s), .open(app: app)) }
    open("Open Notes.", "notes")
    open("Please open OneNote", "onenote")
    open("Hey Bail-Out, open up Safari please", "safari")
    open("Can you open the calculator app", "calculator")
    open("Switch to Google Chrome", "google chrome")
    same(Instant.move("Go home"), .press(Chord("home")!, times: 1, why: "home screen", commits: false))
    same(Instant.move("scroll down"), .scroll(.down, share: 0.4, x: 0.5, y: 0.5))
    same(Instant.move("Undo that."), .press(Chord("cmd+z")!, times: 1, why: "undo", commits: false))
    for s in ["open my garden notes", "open Notes and write hello", "open", "open the third link on this page", "scroll down to the references", "what is twelve times twelve", "undo the last three changes", "go to the next slide in my deck"] {
        expect(Instant.move(s) == nil, "\(s) -> \(String(describing: Instant.move(s)))")
    }
    same(Instant.move("open a new tab"), .press(Chord("cmd+t")!, times: 1, why: "new tab", commits: false))
    same(Instant.move("Tap on the Share button"), .find("share", commits: false))
    for s in ["tap delete", "tap the blue one", "click the first link", "press on it", "tap wifi and then bluetooth", "press enter"] { expect(Instant.steps(s) == nil, s) }
    func search(_ s: String, _ app: String, _ words: String) {
        same(Instant.steps(s), [.open(app: app), .press(Chord("cmd+t")!, times: 1, why: "new tab", commits: false), .type(text: words, into: "address bar", enter: true, commits: false)])
    }
    search("Google red pandas", "safari", "red pandas")
    search("Search for red pandas in Chrome, please", "chrome", "red pandas")
    search("Open Safari and look up tide tables", "safari", "tide tables")
    for s in ["search for red pandas", "google this", "open safari and search for", "google red pandas and open the first link", "look up my notes on google", "open google chrome"] { expect((Instant.steps(s) ?? []).count < 2, s) }
    expect(Instant.again("Do it again, please") && Instant.again("more") && !Instant.again("more salt"))
    same(Instant.ahead("Open Notes and"), "notes")
    same(Instant.ahead("okay open OneNote and make a page"), "onenote")
    same(Instant.ahead("open google chrome then"), "google chrome")
    for s in ["open notes", "open", "open the page about cells and", "write open notes and"] { expect(Instant.ahead(s) == nil, s) }
}

func testLeash() {
    let leash = Leash()
    let mine = leash.hold()
    expect(leash.holds(mine))
    leash.cut()
    // A step that began before the stop stays void, a new one is fine.
    expect(!leash.holds(mine) && leash.holds(leash.hold()))
    for words in ["wait that's wrong, stop", "and then the news said stop!", "stop"] { expect(Words.endsInStop(words), words) }
    for words in ["stop the timer", "write about whales", ""] { expect(!Words.endsInStop(words), words) }
    // Its own voice doesn't stop it, but the owner can cut in on a line about topics.
    same(Echo.cutsIn("the topic is stop", over: "The topic is whales."), 3)
    same(Echo.cutsIn("stopped stop", over: "Say stop at any time."), nil)
}
func testCutter() {
    var c = Cutter()
    /// Feeds 0.1 s ticks until something is cut.
    func until(_ from: Double, _ to: Double, quiet: (Double) -> Double) -> [(Double, Cutter.Cut)] {
        var out = [(Double, Cutter.Cut)](), t = from
        while t < to + 0.001 { if let cut = c.tick(at: t, quiet: quiet(t)) { out.append((t, cut)) }; t += 0.05 }
        return out
    }
    // A pause inside the name of an app doesn't cut it in two.
    expect(c.update("open one", at: 0) == nil)
    expect(until(0, 0.25) { _ in 0.0 }.isEmpty)
    expect(c.update("open OneNote", at: 0.3) == nil)
    var cuts = until(0.3, 3) { max(0, $0 - 0.35) }
    same(cuts.map(\.1), [.maybe("open OneNote"), .sure("open OneNote")])
    expect(cuts[1].0 < 1.1, "\(cuts[1].0)")
    expect(until(3, 6) { _ in 9 }.isEmpty)
    // Nobody stops after "and".
    _ = c.update("open Notes and", at: 10)
    cuts = until(10, 13) { max(0, $0 - 10) }
    same(cuts.map(\.1), [.sure("open Notes and")])
    expect(cuts[0].0 > 11.4)
    // Music never gets quiet.
    _ = c.update("scroll down", at: 20)
    cuts = until(20, 23) { _ in 0 }
    same(cuts.map(\.1), [.maybe("scroll down"), .sure("scroll down")])
    expect(cuts[0].0 < 20.7 && cuts[1].0 > 21.4, "\(cuts)")
    // Stop is obeyed at once, once, and isn't a request afterwards.
    same(c.update("Stop", at: 30), .stop)
    expect(c.update("Stop.", at: 30.2) == nil)
    expect(until(30, 32) { _ in 5 }.isEmpty)
    expect(!c.open)
    // It wasn't a stop after all.
    same(c.update("stop", at: 40), .stop)
    expect(c.update("stop the timer", at: 40.4) == nil)
    same(until(40.4, 43) { max(0, $0 - 40.5) }.map(\.1), [.maybe("stop the timer"), .sure("stop the timer")])
    // A mark that is added later doesn't start the wait again.
    _ = c.update("open notes", at: 50)
    _ = c.update("Open Notes.", at: 50.5)
    cuts = until(50.55, 52) { $0 - 50 }
    same(cuts.last?.1, .sure("Open Notes."))
    expect(cuts.last!.0 < 50.8)
}

func testThumb() {
    let n = Thumb.across * Thumb.down
    let white = Thumb(cells: [UInt8](repeating: 250, count: n))
    var half = white.cells
    for i in 0..<n where i % Thumb.across < Thumb.across / 2 { half[i] = 20 }
    let left = Thumb(cells: half)
    same(white.share(white), 0)
    // A tick in a small circle is a change, though the screen as a whole hardly shows it.
    var ticked = white.cells
    ticked[34 * Thumb.across + 48] = 200
    let tick = Thumb(cells: ticked)
    expect(tick.share(white) < 0.001)
    expect(!tick.still(white, at: (0.5, 0.5)) && tick.still(white, at: (0.1, 0.1)) && white.still(white, at: (0.5, 0.5)))
    expect(abs(white.share(left) - 0.5) < 0.01)
    expect(white.change(left, x: 0.2, y: 0.5) > 200)
    same(white.change(left, x: 0.8, y: 0.5), 0)
    expect(white.change(left, x: 0, y: 0.999) > 200)
    // The clock in the status bar isn't a change.
    var clock = white.cells
    for i in 0..<Thumb.across * 3 { clock[i] = 0 }
    same(white.share(Thumb(cells: clock)), 0)
    same(white.share(Thumb(cells: [])), 1)
}

func testTools() {
    func read(_ name: String, _ json: String) -> Result<Move, Tools.Refused> {
        Tools.read(name, try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], width: 1180, height: 820)
    }
    func refused(_ r: Result<Move, Tools.Refused>, line: Int = #line) { if case .success(let m) = r { expect(false, "\(m)", line: line) } else { checks += 1 } }
    same(read("tap", #"{"target":"Bold","x":590,"y":410,"commits":false}"#), .success(.tap(x: 0.5, y: 0.5, times: 1, what: "Bold", commits: false)))
    same(read("tap", #"{"target":"Bold","x":590,"y":410}"#), .success(.tap(x: 0.5, y: 0.5, times: 1, what: "Bold", commits: true)))
    refused(read("tap", #"{"target":"Bold","x":1181,"y":410,"commits":false}"#))
    refused(read("tap", #"{"target":"Bold","x":-1,"y":410,"commits":false}"#))
    refused(read("tap", #"{"target":"Bold","x":"590","y":410,"commits":false}"#))
    refused(read("tap", #"{"target":"Bold","x":true,"y":410,"commits":false}"#))
    refused(read("tap", #"{"x":590,"y":410,"commits":false}"#))
    same(read("type", #"{"field":"page","text":"  two spaces\n","commits":false}"#), .success(.type(text: "  two spaces\n", into: "page", enter: false, commits: false)))
    refused(read("type", #"{"field":"page","text":"","commits":false}"#))
    same(read("press", #"{"keys":"Command+Shift+T","effect":"reopen","commits":false}"#), .success(.press(Chord("cmd+shift+t")!, times: 1, why: "reopen", commits: false)))
    same(read("press", #"{"keys":"backspace","effect":"","times":900,"commits":false}"#), .success(.press(Chord("backspace")!, times: 60, why: "", commits: false)))
    for keys in ["", "cmd+", "hyper+a", "cmd+cmd+a", "ctrl+cmd+q", "cmd+home", "F5"] { refused(read("press", "{\"keys\":\"\(keys)\",\"effect\":\"\",\"commits\":false}")) }
    same(read("scroll", #"{"direction":"down","amount":"page"}"#), .success(.scroll(.down, share: 0.65, x: 0.5, y: 0.5)))
    refused(read("scroll", #"{"direction":"sideways","amount":"page"}"#))
    same(read("open_app", #"{"name":"OneNote"}"#), .success(.open(app: "OneNote")))
    same(read("look", #"{"seconds":60}"#), .success(.look(seconds: 5)))
    same(read("ignore", "{}"), .success(.ignore))
    refused(read("format_disk", "{}"))
    refused(read("drag", #"{"target":"a","from_x":1,"from_y":1,"to_x":1,"to_y":1}"#))
    func key(_ what: String) -> Bool { Move.tap(x: 0, y: 0, times: 1, what: what, commits: false).keypad }
    for k in ["7", "the 7 key", "+", "equals", "plus button", "zero"] { expect(key(k), k) }
    for k in ["Next", "12", "New page"] { expect(!key(k), k) }
    // The list is valid JSON, and each field that is needed exists.
    let list = try! JSONSerialization.jsonObject(with: Data(Tools.offline.utf8)) as! [[String: Any]]
    same((try! JSONSerialization.jsonObject(with: Data(Tools.json.utf8)) as! [[String: Any]]).last?["type"] as? String, "web_search_20250305")
    same(list.compactMap { $0["name"] as? String }, ["plan", "say", "tap", "tap_text", "type", "press", "scroll", "open_app", "hold", "drag", "zoom", "read_text", "look", "remember", "ask", "done", "ignore", "listen"])
    for tool in list {
        let schema = tool["input_schema"] as! [String: Any]
        let fields = Set((schema["properties"] as! [String: Any]).keys)
        expect(Set(schema["required"] as! [String]).isSubset(of: fields))
        same(tool["eager_input_streaming"] as? Bool, true)
    }
    expect(Tools.json.range(of: "\"target\"")!.lowerBound < Tools.json.range(of: "\"commits\"")!.lowerBound)
}

func testTyping() {
    same(Typing.way("It’s “fine”"), .keys("It's \"fine\""))
    same(Typing.way("Café"), .clipboard("Café"))
    same(Typing.way("a\tb"), .clipboard("a\tb"))
    let long = String(repeating: "word ", count: 100)
    same(Typing.way(long), .clipboard(long))
    // The clipboard didn't work here a moment ago.
    same(Typing.way(long, again: true), .keys(long))
    expect(Typing.names("one note").contains("onenote"))
    expect(Typing.names("Microsoft Word").contains("Word"))
    expect(Typing.names("Calculator app.").contains("Calculator"))
    same(Typing.names("Chrome").first, "Chrome")
    for way in [Heading.down, .up, .left, .right] {
        for (x, y) in [(0.5, 0.5), (0.0, 0.0), (0.99, 0.99)] {
            let (a, b) = Typing.path(way, share: 0.65, x: x, y: y)
            for v in [a.x, a.y, b.x, b.y] { expect((0.13...0.87).contains(v)) }
            let moved = way == .down || way == .up ? a.y - b.y : a.x - b.x
            expect(abs(abs(moved) - 0.65) < 1e-9 && (moved > 0) == (way == .down || way == .right), "\(way) \(a) \(b)")
        }
    }
}

func testHeard() {
    func p(_ text: String, _ a: Double, _ b: Double) -> Heard.Piece { .init(text: text, start: a, end: b) }
    let dot = Heard.Piece(text: ".", start: nil, end: nil)
    var h = Heard()
    h.take([p("open", 0, 0.4)], from: 0, until: 0.4, final: false)
    h.take([p("Open", 0, 0.4), p(" Notes", 0.4, 0.9), dot], from: 0, until: 1, final: false)
    same(h.words, "Open Notes.")
    h.forget(at: 1.7)
    same(h.words, "")
    // The old sentence comes again, finished. It isn't a new request.
    h.take([p("Open", 0, 0.4), p(" Notes", 0.4, 0.9), dot], from: 0, until: 1.9, final: true)
    same(h.words, "")
    // Even when the engine gives no times for the words.
    h.take([.init(text: "Open Notes.", start: nil, end: nil)], from: 0, until: 1.9, final: true)
    same(h.words, "")
    // One stretch with the end of the old and the start of the new.
    h.take([p("Notes", 0.4, 0.9), dot, p(" Scroll", 2.4, 2.7), p(" down", 2.7, 3), dot], from: 0.4, until: 3, final: false)
    same(h.words, "Scroll down.")
    h.take([p(" Scroll", 2.4, 2.7), p(" down", 2.7, 3), dot], from: 2.4, until: 3, final: true)
    h.take([p(" and", 3.1, 3.3)], from: 3, until: 3.3, final: false)
    same(h.words, "Scroll down. and")
}

func testEcho() {
    let line = "Your page is ready. I put the trip topics first."
    // Its own voice, heard well or badly.
    for own in ["your page is ready", "your page is ready I put the trip topic first", "page is read", "", "your page was ready"] { same(Echo.cutsIn(own, over: line), nil) }
    // Somebody else.
    same(Echo.cutsIn("your page is wait", over: line), 3)
    same(Echo.cutsIn("your page no", over: line), 2)
    same(Echo.cutsIn("your page make it blue instead", over: line), 2)
    same(Echo.cutsIn("your page is no make it blue instead", over: line), 3)
    // One odd word is a mistake of the speech engine.
    same(Echo.cutsIn("your page is freddy", over: line), nil)
    same(Echo.skip(2, "Your page, make it blue."), "make it blue.")
    same(Echo.skip(0, "Make it blue."), "Make it blue.")
    same(Echo.skip(9, "Your page"), "")
    same(Echo.skip(3, "it's Bill's page make it blue"), "make it blue")
    expect(Echo.only("your page is", of: line) && !Echo.only("the blue one", of: line))
}

func testFloor() {
    let line = "Do you want the blue one or the red one?"
    var f = Floor()
    // Nobody else talks.
    for t in stride(from: 0.0, to: 3, by: 0.04) { same(f.tick(at: t, line: line, words: "do you want the blue", burst: nil, quiet: 0), .none) }
    same(f.tick(at: 3, line: nil, words: "", burst: nil, quiet: 0), .none)
    // A voice: it holds its breath at once, and with the first words it falls silent.
    same(f.tick(at: 10, line: line, words: "do you want", burst: 9.8, quiet: 0), .hold(from: 9.8 - 0.35))
    same(f.tick(at: 10.1, line: line, words: "", burst: nil, quiet: 0), .none)
    same(f.tick(at: 10.5, line: line, words: "actually", burst: nil, quiet: 0), .yield(skip: 0))
    // The answer can be in the words of the question, only not too early to be its echo.
    same(f.tick(at: 20, line: line, words: "", burst: 19.8, quiet: 0), .hold(from: 19.8 - 0.35))
    same(f.tick(at: 20.4, line: line, words: "the blue one", burst: nil, quiet: 0), .none)
    same(f.tick(at: 21, line: line, words: "the blue one", burst: nil, quiet: 0), .yield(skip: 0))
    // A door over its own words is still a door.
    same(f.tick(at: 25, line: line, words: "", burst: 24.8, quiet: 0), .hold(from: 24.8 - 0.35))
    same(f.tick(at: 26, line: line, words: "the blue one", burst: nil, quiet: 0.9), .none)
    same(f.tick(at: 26.6, line: line, words: "the blue one", burst: nil, quiet: 1.5), .resume)
    // A door: it goes on where it was.
    same(f.tick(at: 30, line: line, words: "", burst: 29.8, quiet: 0), .hold(from: 29.8 - 0.35))
    same(f.tick(at: 31, line: line, words: "", burst: nil, quiet: 0.8), .none)
    same(f.tick(at: 31.6, line: line, words: "", burst: nil, quiet: 0.2), .none)
    same(f.tick(at: 31.8, line: line, words: "", burst: nil, quiet: 0.5), .resume)
    // Noise that goes on, but no words.
    same(f.tick(at: 40, line: line, words: "", burst: 39.8, quiet: 0), .hold(from: 39.8 - 0.35))
    same(f.tick(at: 43.1, line: line, words: "", burst: nil, quiet: 0), .resume)
    // Words alone are enough where the echo stays in.
    same(f.tick(at: 50, line: line, words: "do you want the stop", burst: nil, quiet: 0), .yield(skip: 4))
}

func testBurst() {
    var b = Burst(), t = 0.0
    func hear(_ level: Float, _ seconds: Double, talking: Bool = true) {
        var left = seconds
        while left > 0 { b.take(level, seconds: 0.02, at: t, talking: talking, floor: 0.001); t += 0.02; left -= 0.02 }
    }
    // What is left of its own voice.
    hear(0.004, 2)
    same(b.since, nil)
    // A click is too short, a voice isn't, and it began when it began.
    hear(0.1, 0.08); hear(0.003, 0.3)
    same(b.since, nil)
    let start = t
    hear(0.08, 0.3)
    expect(b.since != nil && abs(b.since! - start) < 0.05, "\(String(describing: b.since)) \(start)")
    // Not the owner after all: the same loudness doesn't count again, a louder one does.
    b.wrong()
    hear(0.08, 1)
    same(b.since, nil)
    hear(0.25, 0.3)
    expect(b.since != nil)
    // Only while Bail-Out talks.
    b = Burst()
    hear(0.2, 1, talking: false)
    same(b.since, nil)
    // A gap between two syllables is no end.
    hear(0.1, 0.1); hear(0.003, 0.06); hear(0.1, 0.1)
    expect(b.since != nil)
}

func testLines() {
    same(Lines.pieces("Your page is ready. I put the topics first!  Anything else?"), ["Your page is ready.", "I put the topics first!", "Anything else?"])
    same(Lines.pieces("Done! The title is bold."), ["Done! The title is bold."])
    same(Lines.pieces("Ms. Lee gave you 3.5 points. That is, e.g. half."), ["Ms. Lee gave you 3.5 points.", "That is, e.g. half."])
    same(Lines.pieces("**Bold** and\n# more"), ["Bold and  more"])
    same(Lines.pieces("So did I. We both did."), ["So did I. We both did."])
    same(Lines.pieces(" … "), [])
    same(Lines.pieces(""), [])
}

func testTar() throws {
    func entry(_ name: String, _ body: String, kind: UInt8 = 48) -> Data {
        var h = [UInt8](repeating: 0, count: 512)
        func put(_ s: String, _ at: Int) { for (i, c) in s.utf8.enumerated() { h[at + i] = c } }
        put(name, 0); put("0000644\0", 100); put(String(format: "%011o", body.utf8.count), 124); h[156] = kind; put("ustar\000", 257)
        for i in 148..<156 { h[i] = 32 }
        put(String(format: "%06o", h.reduce(0) { $0 + Int($1) }), 148); h[154] = 0
        return Data(h) + Data(body.utf8) + Data(repeating: 0, count: (512 - body.utf8.count % 512) % 512)
    }
    let long = String(repeating: "abc", count: 700)
    let file = entry("top/", "", kind: 53) + entry("top/a.txt", "hello") + entry("top/b/c.bin", long) + entry("top/empty", "") + entry("top/d", "end") + Data(repeating: 0, count: 1024)
    // However it is cut up on its way.
    for size in [1, 7, 512, 100_000] {
        var tar = Tar(), found = [String: Data](), now = "", rest = file
        while !rest.isEmpty {
            try tar.take(Data(rest.prefix(size)), begin: { now = $0; found[now] = Data(); return true }, write: { found[now]! += $0 })
            rest = Data(rest.dropFirst(size))
        }
        expect(tar.ended)
        same(found, ["a.txt": Data("hello".utf8), "b/c.bin": Data(long.utf8), "empty": Data(), "d": Data("end".utf8)])
    }
    // Nothing gets out of its folder, and damage is noticed.
    for bad in [entry("top/../../x", "y"), Data(repeating: 65, count: 512)] {
        var tar = Tar(), refused = false
        do { try tar.take(bad, begin: { _ in true }, write: { _ in }) } catch { refused = true }
        expect(refused)
    }
}

func testNewTools() {
    func read(_ name: String, _ input: [String: Any]) -> Move? { try? Tools.read(name, input, width: 1000, height: 800).get() }
    same(read("zoom", ["x": 900, "y": 400, "width": 300, "height": 80]), .zoom(x: 0.9, y: 0.5, width: 1 - 0.9, height: 0.1))
    same(read("zoom", ["x": 10, "y": 10, "width": 5, "height": 80]), nil)
    same(read("read_text", ["what": "all"]), .read(all: true))
    same(read("read_text", ["what": "selection"]), .read(all: false))
    same(read("read_text", [:]), nil)
    same(read("say", ["words": " On it. "]), .say("On it."))
    same(read("say", [:]), nil)
    same(read("plan", ["goal": "A page", "steps": "1, 2"]), .plan("Goal: A page\nSteps: 1, 2"))
    same(read("remember", ["fact": "They like blue."]), .remember("They like blue."))
    same(Rules.judge(.remember("They like blue.")), .go)
    for bad in ["Their password is hunter2", "Their Visa is 4111 1111 1111 1111.", "4111111111111111", "The door code is 4821"] { expect(Rules.judge(.remember(bad)) != .go, bad) }
    same(Rules.judge(.remember("Their class is in room 12, at 9:30 on 2027-01-11")), .go)
    // The question itself, heard by the microphone, is never a yes.
    for what in ["Send", "Submit", "Yes", "OK", "Confirm"] {
        let q = Rules.question(.tap(x: 0, y: 0, times: 1, what: what, commits: true), what)
        expect(!Words.isYes(q) && !Words.isYes("now") && !Words.isYes("\(what) now"), q)
    }
}
