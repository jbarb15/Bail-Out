import Foundation

func spot(_ text: String, _ x: Double, _ y: Double, _ width: Double = 0.1) -> Spot { Spot(text: text, x: x, y: y, width: width, height: 0.02) }

/// Things on the screen, found by the words on them.
func testFinder() async {
    func at(_ words: String, _ lines: [Spot]) -> [String] { Finder.match(words, lines).map { String(format: "%@ %.2f %.2f", $0.text, $0.x + $0.width / 2, $0.y + $0.height / 2) } }
    let page = [spot("Wi-Fi", 0.1, 0.1), spot("Bluetooth", 0.1, 0.2), spot("Notifications", 0.1, 0.3), spot("Send Later", 0.6, 0.1), spot("SEND", 0.8, 0.1)]
    same(at("wi-fi", page), ["Wi-Fi 0.15 0.11"])
    // The whole name comes before a longer one that has it in it.
    same(at("Send", page), ["SEND 0.85 0.11"])
    // A part of a line: aimed at that part.
    same(at("later", page), ["Send Later 0.68 0.11"])
    // The camera reads a letter wrong.
    same(at("Notifcations", page), ["Notifications 0.15 0.31"])
    same(at("Wi-Fy", page).count, 0)
    same(at("Settings", page), [])
    same(at("+", page), [])
    // Two of the same are two. The same one read twice is one.
    same(at("Edit", [spot("Edit", 0.1, 0.1), spot("Edit", 0.1, 0.5)]).count, 2)
    same(at("Edit", [spot("Edit", 0.1, 0.1), spot("Edit", 0.101, 0.101)]).count, 1)
    // Under a heading: the nearest one, also with a number in front or over several lines.
    let quiz = [spot("Question 1", 0.1, 0.05), spot("1. What is a cell made of when it", 0.1, 0.1, 0.5), spot("is still young?", 0.1, 0.13), spot("Water", 0.1, 0.2), spot("4. Which one floats?", 0.1, 0.4), spot("Water", 0.1, 0.5), spot("Water", 0.5, 0.5)]
    func under(_ words: String, _ near: String) -> [Double] { Finder.heading(near, quiz).map { Finder.match(words, under: $0, quiz).map(\.y) } ?? [] }
    same(under("Water", "What is a cell made of when it is still young?"), [0.2])
    same(under("Water", "1. What is a cell made of when it is still young?"), [0.2])
    same(under("Water", "Which one floats?"), [0.5, 0.5])
    same(under("Water", "Something else entirely"), [])
    // An answer too long for one line.
    same(at("It is made of many small things that live", [spot("It is made of many", 0.1, 0.1), spot("small things that live", 0.1, 0.13)]).count, 1)
    // A word in running text isn't a button.
    same(at("page", [spot("You can find this on the next page of the book", 0.1, 0.1, 0.8)]), [])
}

@MainActor func testAhead() async throws {
    func tap(_ what: String, commits: Bool = false, x: Double = 0.5) -> Move { .tap(x: x, y: 0.5, times: 1, what: what, commits: commits) }
    func type(_ s: String, enter: Bool = false) -> Move { .type(text: s, into: "page", enter: enter, commits: false) }
    struct Set { let runner: Runner, body: FakeBody, speaker: FakeSpeaker, script: Script }
    func set(_ lines: [Script.Line]) -> Set {
        let script = Script(lines), body = FakeBody(), speaker = FakeSpeaker()
        let runner = Runner(model: Level.fast.model, brain: { script.make() }, body: body, speaker: speaker, purse: Purse(limit: 5, spent: 0, day: "d"), own: 99, today: { "d" })
        runner.patience = 0.4
        return Set(runner: runner, body: body, speaker: speaker, script: script)
    }
    func idle(_ s: Set, line: Int = #line) async {
        for _ in 0..<800 { if s.runner.state == .idle { return }; try? await Task.sleep(for: .milliseconds(5)) }
        expect(false, "never idle", line: line)
    }
    func names(_ s: Set) -> [String] { s.body.acts.map(\.told) }

    // Several pages in one answer: each button is found by its words when it is there.
    var s = set([.steps([.open(app: "Settings"), .find("Wi-Fi", commits: false), .find("Home", commits: false), type("x")]), .steps([.done("")])])
    s.body.texts = [[], [spot("Wi-Fi", 0.1, 0.1)], [spot("Home", 0.3, 0.3)]]
    s.runner.heard("connect to the wifi at home for me")
    await idle(s)
    same(names(s), ["opened Settings", "tapped Wi-Fi", "tapped Home", "typed “x” into page"])
    same(s.script.news.count, 2)
    if case .tap(let x, let y, _, _, _)? = s.body.acts.dropFirst().first { expect(abs(x - 0.15) < 0.001 && abs(y - 0.11) < 0.001) } else { expect(false) }
    // Also after scrolling, which moves everything else.
    s = set([.steps([.scroll(.down, share: 0.5, x: 0.5, y: 0.5), .find("Home", commits: false)]), .steps([.done("")])])
    s.body.texts = [[spot("Home", 0.3, 0.3)]]
    s.runner.heard("connect to the wifi at home for me")
    await idle(s)
    same(names(s), ["scrolled down", "tapped Home"])
    // The same words under each question: the one under the right heading, and further down if it isn't there yet.
    s = set([.steps([.find("True", near: "2. Cells divide", commits: false), .find("False", near: "Plants eat meat", below: true, commits: false)]), .steps([.done("")])])
    let first = [spot("1. Water is wet", 0.1, 0.1, 0.3), spot("True", 0.1, 0.15), spot("False", 0.1, 0.2), spot("2. Cells divide", 0.1, 0.3, 0.3), spot("True", 0.1, 0.35), spot("False", 0.1, 0.4)]
    s.body.texts = [first, first, first, [spot("2. Cells divide", 0.1, 0.1, 0.3), spot("False", 0.1, 0.2), spot("3. Plants eat meat", 0.1, 0.5, 0.3), spot("True", 0.1, 0.55), spot("False", 0.1, 0.6)]]
    s.runner.heard("answer these for me")
    await idle(s)
    same(names(s), ["tapped True", "scrolled down", "tapped False"])
    let ys = s.body.acts.compactMap { m -> Double? in if case .tap(_, let y, _, _, _) = m { return (y * 100).rounded() / 100 }; return nil }
    same(ys, [0.36, 0.61])
    // At the end of the page it stops looking.
    s = set([.steps([.find("False", near: "Nowhere at all", below: true, commits: false)]), .steps([.done("")])])
    s.body.texts = [first]
    s.runner.heard("answer these for me")
    await idle(s)
    same(names(s), ["scrolled down"])
    // Never there: the rest isn't done, and Claude looks.
    s = set([.steps([.find("Nowhere", commits: false), type("x")]), .steps([.done("")])])
    s.runner.heard("tap that thing over there quickly")
    await idle(s)
    same(names(s), [])
    same(s.script.news.last?.results.map(\.failed), [true, true])
    expect(s.body.reads > 2)
    // Twice there: Claude has to choose.
    s = set([.steps([.find("Edit", commits: false)]), .steps([.done("")])])
    s.body.texts = [[spot("Edit", 0.1, 0.1), spot("Edit", 0.1, 0.5)]]
    s.runner.heard("change that thing over there quickly")
    await idle(s)
    same(names(s), [])
    expect(s.script.news.last?.results.first?.text.contains("2") == true)
    // What it really says on the button is what counts.
    s = set([.steps([.find("message", commits: false)]), .steps([.done("")])])
    s.body.texts = [[spot("Send message", 0.1, 0.1)]]
    s.runner.heard("finish that thing over there quickly")
    for _ in 0..<400 { if case .asking = s.runner.state { break }; try? await Task.sleep(for: .milliseconds(5)) }
    s.runner.heard("no")
    await idle(s)
    same(names(s), [])
    // After that, places from the old picture are no good.
    s = set([.steps([.find("Wi-Fi", commits: false), tap("old")]), .steps([.done("")])])
    s.body.texts = [[spot("Wi-Fi", 0.1, 0.1)]]
    s.body.grays = [200, 90]
    s.runner.fresh = 0
    s.runner.glance = 60
    s.runner.heard("connect to the wifi at home for me")
    await idle(s)
    same(names(s), ["tapped Wi-Fi"])

    // A long text is typed while it is still being written, and is one step for Claude.
    s = set([.steps([tap("page")]), .parts([(type("One.\n"), true), (type("Two.\n"), true), (type("Three."), false)]), .steps([.done("")])])
    s.runner.heard("write something longer about all of this")
    await idle(s)
    same(s.body.acts.dropFirst().map { if case .type(let t, _, _, _) = $0 { return t }; return "?" }, ["One.\n", "Two.\n", "Three."])
    same(s.script.news.last?.results.map(\.text), ["Done."])
    s.script.lines = [.steps([.done("")])]
    s.runner.stale = 0
    s.runner.heard("and what did you just write there")
    await idle(s)
    expect(s.script.news.last?.opening?.contains("typed “One.\nTwo.\nThree.” into page") == true, s.script.news.last?.opening ?? "")
    // Cut short in the middle: Claude learns how far it got.
    s = set([.parts([(type("One.\n"), true), (type("Two.\n"), true), (type("Three."), false)]), .steps([.done("")])])
    s.body.onAct = { [runner = s.runner] _ in if s.body.acts.count == 1 { runner.heard("no wait make it shorter than that") } }
    s.runner.heard("write something longer about all of this")
    await idle(s)
    same(s.body.acts.count, 1)
    let cut = s.script.news.last?.results
    expect(cut?.count == 1 && cut?[0].failed == true && cut?[0].text.contains("One.") == true, "\(String(describing: cut))")
    // A long answer is spoken while it is still being written.
    s = set([.parts([(.done("First this."), true), (.done("Then that."), false)])])
    s.runner.heard("tell me something about all of this")
    try await Task.sleep(for: .milliseconds(25))
    await idle(s)
    same(s.speaker.said, ["First this.", "Then that."])
    s.script.lines = [.steps([.done("")])]
    s.runner.stale = 0
    s.runner.heard("and what did you just say there")
    await idle(s)
    expect(s.script.news.last?.opening?.contains("You said: First this. Then that.") == true)

    // Cut short in the middle of it.
    s = set([.steps([type("a")]), .parts([(.done("First this."), true), (.done("Then that."), false)]), .steps([.done("")])])
    s.runner.heard("tell me something about all of this")
    for _ in 0..<400 where s.speaker.said.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
    s.runner.heard("no the other one I meant")
    await idle(s)
    same(s.speaker.said, ["First this."])
    expect(s.script.news.last?.results.first?.text.contains("heard this much: “First this.") == true)

    // Little thought where little is needed.
    s = set([.steps([.open(app: "Notes")]), .steps([.read(all: true)]), .steps([type("a")]), .refused, .steps([type("b")]), .steps([.done("")])])
    s.runner.heard("show me the second note")
    await idle(s)
    same(s.script.news.map(\.hard), [false, false, true, false, true, false])
    s = set([.steps([.plan("Goal: x\nSteps: y"), type("a")]), .steps([type("b")]), .steps([.done("")])])
    s.runner.heard("why don't you write me a page about plants")
    await idle(s)
    same(s.script.news.map(\.hard), [true, false, false])

    // The screen that comes in by itself: Claude is asked when it has come to rest, and not later.
    s = set([.steps([.open(app: "Notes")]), .steps([.done("")])])
    s.body.live = true
    s.body.glimpses = [200, 200, 200, 120, 60, 40, 40, 40, 90]
    s.body.grays = [200]
    s.runner.fresh = 0
    s.runner.glance = 60
    s.body.onAct = { [body = s.body] _ in body.grays = [40] }
    s.runner.heard("show me the second note")
    await idle(s)
    same(s.body.glimpses.count, 1)
    same(s.script.news.last?.picture.thumb.cells.first, 40)
    // Something that never holds still isn't waited for.
    s = set([.steps([.open(app: "Notes")]), .steps([.done("")])])
    s.body.live = true
    s.body.glimpses = (0..<400).map { $0 % 2 == 0 ? 10 : 200 }
    s.runner.fresh = 0
    s.runner.glance = 60
    s.runner.heard("show me the second note")
    await idle(s)
    expect(s.body.glimpses.count > 340)

    // However long they talk, only so many questions to Claude come out of it.
    s = set((0..<30).map { _ in .steps([.open(app: "Notes")]) })
    s.runner.fresh = 0
    s.runner.speaking("show me the second note in my garden folder")
    // Long enough for one more, also on a slow Mac.
    for _ in 0..<300 where s.script.news.count <= Runner.drafts { try await Task.sleep(for: .milliseconds(10)) }
    same(s.script.news.count, Runner.drafts)
    s.runner.stop()

    // Whole requests without Claude.
    s = set([])
    s.runner.heard("open Safari and search for red pandas")
    await idle(s)
    same(names(s), ["opened safari", "pressed cmd+t", "typed “red pandas” into address bar and pressed Return"])
    s.runner.heard("new tab")
    await idle(s)
    s.runner.heard("scroll down")
    await idle(s)
    s.runner.heard("more")
    await idle(s)
    s.runner.heard("again")
    await idle(s)
    same(names(s).suffix(4), ["pressed cmd+t", "scrolled down", "scrolled down", "scrolled down"])
    // A button by its name.
    s.body.texts = [[spot("Bluetooth", 0.1, 0.1), spot("Delete page", 0.5, 0.5)]]
    s.runner.heard("tap on Bluetooth")
    await idle(s)
    same(names(s).last, "tapped Bluetooth")
    same(s.script.news.count, 0)
    // Not there, or not harmless: that is for Claude.
    for hard in ["tap delete", "tap page", "tap the blue one"] {
        s.script.lines = [.steps([.done("")])]
        let before = s.script.news.count, acts = s.body.acts.count
        s.runner.heard(hard)
        await idle(s)
        same(s.script.news.count, before + 1)
        same(s.body.acts.count, acts)
    }
    // Never on Bail-Out's own screen.
    s.body.texts = [[spot("Bluetooth", 0.1, 0.1)]]
    s.body.app = 99
    s.script.lines = [.steps([.done("")])]
    let own = s.body.acts.count
    s.runner.heard("tap on Bluetooth")
    await idle(s)
    same(s.body.acts.count, own)
    s.body.app = 7
    // A search isn't begun before the sentence is over.
    let quiet = s.body.acts.count
    s.runner.guess("google red pandas")
    try await Task.sleep(for: .milliseconds(100))
    same(s.body.acts.count, quiet)
    // After a request to Claude, “more” is about that.
    s.script.lines = [.steps([.done("")])]
    let asked = s.script.news.count
    s.runner.heard("more")
    await idle(s)
    same(s.script.news.count, asked + 1)
}
