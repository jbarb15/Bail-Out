import Foundation

/// Working while the owner is still talking, and the shortcuts that save a wait.
@MainActor func testDraft() async throws {
    func tap(_ what: String, commits: Bool = false) -> Move { .tap(x: 0.5, y: 0.5, times: 1, what: what, commits: commits) }
    func type(_ s: String) -> Move { .type(text: s, into: "page", enter: false, commits: false) }
    func key(_ s: String) -> Move { .press(Chord(s)!, times: 1, why: "x", commits: false) }
    struct Set { let runner: Runner, body: FakeBody, speaker: FakeSpeaker, script: Script }
    func set(_ lines: [Script.Line], limit: Double = 5) -> Set {
        let script = Script(lines), body = FakeBody(), speaker = FakeSpeaker()
        let runner = Runner(model: Level.fast.model, brain: { script.make() }, body: body, speaker: speaker, purse: Purse(limit: limit, spent: 0, day: "d"), own: 99, today: { "d" })
        runner.patience = 0.4
        return Set(runner: runner, body: body, speaker: speaker, script: script)
    }
    func until(_ what: String, line: Int = #line, _ ok: () -> Bool) async {
        for _ in 0..<600 { if ok() { return }; try? await Task.sleep(for: .milliseconds(5)) }
        expect(false, "never: \(what)", line: line)
    }
    func idle(_ s: Set, line: Int = #line) async { await until("idle", line: line) { s.runner.state == .idle } }
    func wait(_ t: Double = 0.08) async { try? await Task.sleep(for: .seconds(t)) }

    // Enough was said to begin: harmless steps happen at once, the rest waits.
    var s = set([.steps([tap("Garden"), type("a")]), .steps([type("cells")]), .steps([.done("ok")])])
    for w in ["go", "go to", "go to my", "go to my garden"] { s.runner.speaking(w) }
    await wait(0.03)
    same(s.script.news.count, 0)
    s.runner.speaking("go to my garden page")
    await until("began") { s.body.acts.count == 1 }
    same(s.body.acts, [tap("Garden")])
    expect(s.runner.early)
    expect(s.script.news[0].opening?.contains("still talking") == true, s.script.news[0].opening ?? "")
    s.runner.speaking("go to my garden page write")
    await wait()
    same(s.body.acts, [tap("Garden")])
    s.runner.heard("go to my garden page and write about cells")
    await idle(s)
    // What was meant for half a sentence is never typed.
    same(s.body.acts, [tap("Garden"), type("cells")])
    expect(s.script.news[1].phrase?.contains("go to my garden page and write about cells") == true && s.script.news[1].phrase?.contains("finished") == true, "\(s.script.news[1].phrase ?? "")")
    same(s.speaker.said, ["ok"])

    // They stop just there: the answer is good, and nothing is asked twice.
    s = set([.steps([tap("Garden"), type("a")]), .steps([.done("ok")])])
    s.runner.speaking("go to my garden page")
    await until("began") { s.body.acts.count == 1 }
    s.runner.guess("go to my garden page")
    await wait(0.03)
    same(s.body.acts.count, 1)
    s.runner.heard("Go to my garden page.")
    await idle(s)
    same(s.body.acts, [tap("Garden"), type("a")])
    same(s.script.news.count, 2)

    // Nothing with consequences before the end: no talking, no asking, no sending, no remembering.
    for held in [Move.say("Hi"), .ask("Which?"), .done("Done."), tap("Send"), tap("Follow"), tap("Join now"), tap("x", commits: true), .remember("They like tea."), .read(all: true), key("cmd+v"), key("cmd+n"),
                 .drag(x1: 0, y1: 0, x2: 1, y2: 1, what: "x"), .hold(x: 0.5, y: 0.5, what: "x")] {
        s = set([.steps([held]), .steps([.done("")])])
        var facts = 0
        s.runner.onFact = { _ in facts += 1 }
        s.runner.speaking("this is about something in there")
        await until("asked") { s.script.news.count == 1 }
        await wait(0.04)
        expect(s.body.acts.isEmpty && s.speaker.said.isEmpty && facts == 0, "\(held)")
        s.runner.stop()
    }
    for free in [Move.open(app: "Word"), .scroll(.down, share: 0.4, x: 0.5, y: 0.5), key("home"), key("cmd+l"), key("cmd+t"), key("cmd+f"), tap("Garden")] { expect(free.mild, "\(free)") }

    // While they go on, a held step makes room for a better question, but not at every word.
    s = set([.steps([type("a")]), .steps([type("b")]), .steps([type("c")]), .steps([.done("ok")])])
    s.runner.speaking("write a text about plants")
    await wait()
    s.runner.speaking("write a text about plants for")
    s.runner.speaking("write a text about plants for my")
    await wait()
    same(s.script.news.count, 1)
    s.runner.speaking("write a text about plants for my school project in garden")
    await until("asked again") { s.script.news.count == 2 }
    expect(s.script.news[1].phrase?.contains("still talking") == true)
    same(s.body.acts, [])
    s.runner.heard("write a text about plants for my school project in garden class")
    await idle(s)
    same(s.body.acts, [type("c")])

    // After a breath it is taken as the whole request, so nothing has to be asked twice.
    s = set([.steps([type("a")]), .steps([.done("ok")])])
    s.runner.guess("write a text about plants")
    await until("asked") { s.script.news.count == 1 }
    expect(s.script.news[0].opening?.contains("still talking") == false)
    s.runner.heard("Write a text about plants.")
    await idle(s)
    same(s.body.acts, [type("a")])
    same(s.script.news.map { $0.phrase == nil }, [true, true])

    // Listening is a step too: Claude waits for more words.
    s = set([.steps([.listen]), .steps([type("b")]), .steps([.done("ok")])])
    s.runner.speaking("so there is this thing where")
    await wait()
    same(s.script.news.count, 1)
    s.runner.heard("so there is this thing where I need a b")
    await idle(s)
    same(s.body.acts, [type("b")])
    s = set([.steps([.listen]), .steps([.done("ok")])])
    s.runner.speaking("so there is this thing now")
    await wait()
    s.runner.heard("so there is this thing now")
    await idle(s)
    same(s.script.news.count, 2)

    // Better words while Claude still thinks replace the question.
    s = set([.after(3, [type("a")]), .steps([type("b")]), .steps([.done("ok")])])
    s.runner.speaking("write a text about plants")
    await until("asked") { s.script.news.count == 1 }
    s.runner.heard("write a text about plants, no, about stars")
    await idle(s)
    same(s.body.acts, [type("b")])
    expect(s.script.news[1].opening?.contains("about stars") == true && s.script.news[1].opening?.contains("still talking") == false)
    // The next request knows the whole sentence.
    s.runner.stale = 0
    s.script.lines = [.steps([.done("ok")])]
    s.runner.heard("what did I ask you before this")
    await idle(s)
    expect(s.script.news.last?.opening?.contains("no, about stars") == true, s.script.news.last?.opening ?? "")

    // Nobody goes on: it ends without a trace. Stop works too.
    s = set([.steps([type("a")])])
    s.runner.speaking("write a text about plants")
    await wait()
    s.runner.listened()
    same(s.runner.state, .idle)
    await wait()
    same(s.body.acts, [])
    s = set([.steps([type("a")])])
    s.runner.speaking("write a text about plants")
    await wait()
    s.runner.heard("stop")
    await wait()
    same(s.body.acts, [])
    same(s.runner.state, .idle)
    // Someone who talks on and on doesn't cost a question for every few words.
    s = set((0..<30).map { _ in .steps([type("a")]) })
    var long = "write a text about plants"
    for i in 0..<20 { s.runner.speaking(long); long += " word number \(i) and also this"; await wait(0.02) }
    expect(s.script.news.count <= Runner.drafts, "\(s.script.news.count)")
    s.runner.stop()

    // After talk that wasn't meant for it, it waits for the end of the next sentence. A real request changes that.
    s = set([.steps([.ignore]), .steps([.done("ok")]), .steps([tap("Garden")]), .steps([.done("ok")])])
    s.runner.heard("and then she told him the news")
    await idle(s)
    s.runner.speaking("he had never been there before")
    await wait(0.04)
    same(s.script.news.count, 1)
    s.runner.heard("what is on this page here")
    await idle(s)
    s.runner.speaking("go to my garden page")
    await until("began") { s.body.acts.count == 1 }
    s.runner.stop()

    // Simple commands happen at the first pause, once.
    s = set([.steps([type("a")]), .steps([.done("ok")])])
    s.runner.speaking("scroll down")
    s.runner.guess("scroll down")
    await until("scrolled") { s.body.acts.count == 1 }
    s.runner.heard("Scroll down.")
    await wait()
    same(s.body.acts.count, 1)
    same(s.script.news.count, 0)
    s.runner.guess("undo")
    await wait()
    same(s.body.acts.count, 1)
    // They went on: the rest is done as well, also while the first part is under way.
    s.body.slow = 0.05
    s.runner.guess("open notes")
    s.runner.speaking("open notes and write a")
    s.runner.heard("open notes and write a")
    await until("asked") { s.script.news.count == 2 }
    await idle(s)
    same(s.body.acts.suffix(2), [.open(app: "notes"), type("a")])

    // Opening an app and starting something new in it needs one question only.
    s = set([.steps([.open(app: "Safari"), key("cmd+t"), type("cats")]), .steps([.done("ok")])])
    s.body.grays = [200, 90, 90, 90, 90, 90, 40]
    s.body.onAct = { [body = s.body] in if case .press = $0 { body.grays = [40] } }
    s.runner.heard("look for cats on the internet")
    await idle(s)
    same(s.body.acts, [.open(app: "Safari"), key("cmd+t"), type("cats")])
    same(s.script.news.count, 2)
    // Typing without a shortcut before it, or after one that did nothing, isn't.
    for steps in [[Move.open(app: "Word"), type("cats")], [.open(app: "Word"), key("cmd+n"), type("cats")], [.open(app: "Word"), tap("x")], [.open(app: "Word"), key("cmd+a"), type("cats")]] {
        s = set([.steps(steps), .steps([.done("ok")])])
        s.runner.heard("write cats somewhere please")
        await idle(s)
        expect(!s.body.acts.contains(type("cats")) && !s.body.acts.contains(tap("x")) && !s.body.acts.contains(key("cmd+a")), "\(steps)")
        same(s.script.news.count, 2)
    }

    // A page that comes late is waited for. One that comes at once isn't.
    func shots(_ grays: [UInt8]) async -> (UInt8, Int) {
        let s = set([.steps([tap("Next")]), .steps([.done("ok")])])
        s.runner.glance = 100
        s.body.onAct = { [body = s.body] _ in body.grays = grays; body.pictures = 0 }
        s.runner.heard("show me the next page please")
        await idle(s)
        return (s.script.news[1].picture.thumb.cells[0], s.body.pictures)
    }
    var seen = await shots([200, 200, 90, 90, 90])
    same(seen.0, 90)
    seen = await shots([90])
    expect(seen.0 == 90 && seen.1 == 2, "\(seen)")
    seen = await shots([200])
    expect(seen.0 == 200 && seen.1 <= 5, "\(seen)")
}

func testQuicker() async throws {
    func object(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }
    // The instructions are kept on Anthropic's side by themselves, so any new conversation finds them there.
    let post = FakePost([.status(200, #"{"content":[],"stop_reason":"max_tokens","model":"claude-haiku-5-5","usage":{"input_tokens":3,"cache_creation_input_tokens":4000,"cache_read_input_tokens":0,"output_tokens":0}}"#),
                         .ok(SSE.answer([SSE.tool("a", "ignore", "{}")]))])
    let claude = Claude(model: Level.fast.model, post: post, ways: alone())
    let warmed = await claude.warm()
    same(warmed, Usage(input: 3, cacheWrite: 4000))
    _ = try await claude.next(News(opening: "hi", picture: shot())) { _ in }
    let warm = object(post.sent[0]), real = object(post.sent[1])
    same(warm["max_tokens"] as? Int, 0)
    expect(warm["stream"] == nil && warm["fallbacks"] == nil)
    for name in ["system", "tools", "model", "output_config"] { expect((warm[name] as? NSObject) == (real[name] as? NSObject) && real[name] != nil, name) }
    same((((real["system"] as? [[String: Any]])?.last)?["cache_control"] as? [String: String])?["type"], "ephemeral")
    // What a thrown away answer cost is known.
    same(claude.usage, Usage(input: 12, cacheWrite: 300, cacheRead: 2500, output: 77))

    // Searching the web, with its results sent back as they came.
    let found = #"{"type":"web_search_tool_result","tool_use_id":"s1","content":[{"type":"web_search_result","url":"https://a.b/c","title":"T","encrypted_content":"Ab/+=","page_age":null}]}"#
    let query = [#"{"type":"server_tool_use","id":"s1","name":"web_search","input":{}}"#, #"{"type":"input_json_delta","partial_json":"{\"query\": \"cells\"}"}"#]
    let cited = SSE.text("Cells are small.") + [#"{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://a.b/c","encrypted_index":"Zz"}}"#]
    var ended = SSE.answer([query, [found], cited], stop: "end_turn")
    ended = ended.map { $0.replacingOccurrences(of: #""usage":{"output_tokens":77}"#, with: #""usage":{"output_tokens":77,"server_tool_use":{"web_search_requests":1}}"#) }
    let web = FakePost([.ok(SSE.answer([query, [found]], stop: "pause_turn")), .ok(ended), .ok(SSE.answer([SSE.tool("a", "ignore", "{}")]))])
    let mind = Claude(model: Level.fast.model, post: web, ways: alone())
    var calls = [Call]()
    let reply = try await mind.next(News(opening: "what are cells", picture: shot())) { calls.append($0) }
    same(try calls.last?.move.get(), .done("Cells are small."))
    same(calls.count, 1)
    same(reply.usage.searches, 1)
    same(reply.usage.output, 154)
    expect(Purse.cost(reply.usage, model: Level.fast.model) > 0.01)
    let second = object(web.sent[1])["messages"] as! [[String: Any]]
    same(second.map { $0["role"] as! String }, ["user", "assistant"])
    same((second[1]["content"] as! [[String: Any]]).map { $0["type"] as! String }, ["server_tool_use", "web_search_tool_result"])
    _ = try await mind.next(News(opening: "more", picture: shot())) { _ in }
    let third = String(decoding: web.sent[2], as: UTF8.self)
    expect(third.contains(#""input":{"query": "cells"}"#) && third.contains(#""encrypted_content":"Ab/+=""#) && third.contains(#""encrypted_index":"Zz""#) && third.contains(#""page_age":null"#), third.suffix(900).description)
    // An account that doesn't allow it goes on without.
    let no = #"{"type":"error","error":{"type":"invalid_request_error","message":"Web search is not enabled for this organization."}}"#
    let ways = alone(), shy = FakePost([.status(400, no), .ok(SSE.answer([SSE.tool("a", "ignore", "{}")]))])
    _ = try await Claude(model: Level.fast.model, post: shy, ways: ways).next(News(opening: "hi", picture: shot())) { _ in }
    same(ways.search, false)
    same((object(shy.sent[0])["tools"] as? [Any])?.count, 19)
    same((object(shy.sent[1])["tools"] as? [Any])?.count, 18)
    // The owner's half sentence comes last, after the results.
    let half = FakePost([.ok(SSE.answer([SSE.tool("a", "ignore", "{}")]))])
    _ = try await Claude(model: Level.fast.model, post: half, ways: alone()).next(News(opening: "x", phrase: Prompt.phrase("open the", talking: true), picture: shot())) { _ in }
    expect(String(decoding: half.sent[0], as: UTF8.self).contains("still talking"))
}
