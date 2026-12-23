import Foundation

/// Answers with what it was given, and keeps what it was sent.
final class FakePost: Post {
    enum Answer { case ok([String]), status(Int, String), drop([String]) }
    var answers: [Answer]
    var sent = [Data](), betas = [String?]()
    init(_ answers: [Answer]) { self.answers = answers }
    func send(_ body: Data, betas: String?) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        sent.append(body)
        self.betas.append(betas)
        let answer = answers.isEmpty ? Answer.status(500, "") : answers.removeFirst()
        let (stream, feed) = AsyncThrowingStream<String, Error>.makeStream()
        switch answer {
        case .ok(let lines): lines.forEach { feed.yield($0) }; feed.finish(); return (200, stream)
        case .drop(let lines): lines.forEach { feed.yield($0) }; feed.finish(throwing: URLError(.networkConnectionLost)); return (200, stream)
        case .status(let n, let body): feed.yield(body); feed.finish(); return (n, stream)
        }
    }
}
/// The events of an answer, as Anthropic sends them.
enum SSE {
    static func answer(_ blocks: [[String]], stop: String = "tool_use", model: String = "claude-haiku-5-5", end: Bool = true, id: String = "msg_1") -> [String] {
        var out = [#"event: message_start"#,
                   "data: {\"type\":\"message_start\",\"message\":{\"id\":\"\(id)\",\"model\":\"\(model)\",\"usage\":{\"input_tokens\":12,\"cache_creation_input_tokens\":300,\"cache_read_input_tokens\":2500,\"output_tokens\":1}}}",
                   "event: ping", #"data: {"type":"ping"}"#]
        for (i, block) in blocks.enumerated() {
            out.append("data: {\"type\":\"content_block_start\",\"index\":\(i),\"content_block\":\(block[0])}")
            out += block.dropFirst().map { "data: {\"type\":\"content_block_delta\",\"index\":\(i),\"delta\":\($0)}" }
            out.append("data: {\"type\":\"content_block_stop\",\"index\":\(i)}")
        }
        guard end else { return out }
        return out + ["data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"\(stop)\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":77}}", #"data: {"type":"message_stop"}"#]
    }
    static let thought = [#"{"type":"thinking","thinking":"","signature":""}"#, #"{"type":"signature_delta","signature":"EqQB/ab+c=="}"#]
    static func tool(_ id: String, _ name: String, _ pieces: String...) -> [String] {
        ["{\"type\":\"tool_use\",\"id\":\"\(id)\",\"name\":\"\(name)\",\"input\":{}}"] + pieces.map { "{\"type\":\"input_json_delta\",\"partial_json\":\(JSON.quoted($0))}" }
    }
    static func text(_ s: String) -> [String] { [#"{"type":"text","text":""}"#, "{\"type\":\"text_delta\",\"text\":\(JSON.quoted(s))}"] }
}
func shot(_ gray: UInt8 = 200, app: String? = nil, front: Int32? = 7) -> Picture {
    Picture(jpeg: Data([1, 2, 3, gray]), width: 1180, height: 820, thumb: Thumb(cells: [UInt8](repeating: gray, count: Thumb.across * Thumb.down)), app: app, front: front)
}

/// An account without threads, where every request has the whole conversation.
func alone() -> Ways { let w = Ways(); w.threads = false; return w }

func testClaude() async throws {
    let tap = SSE.tool("toolu_1", "tap", #"{"target": "Bo"#, #"ld", "y": 410,"#, #" "x": 590, "commits": false}"#)
    func ask(_ answers: [FakePost.Answer], model: String = Level.fast.model, news: News = News(opening: "hi", picture: shot())) async -> (post: FakePost, calls: [Call], reply: Result<Reply, Error>) {
        let post = FakePost(answers)
        var calls = [Call]()
        let claude = Claude(model: model, post: post, ways: alone(), pause: { _ in })
        do { let reply = try await claude.next(news) { calls.append($0) }; return (post, calls, .success(reply)) } catch { return (post, calls, .failure(error)) }
    }
    func fault(_ r: Result<Reply, Error>) -> BrainFault? { if case .failure(let e) = r { return e as? BrainFault }; return nil }
    func object(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }

    // Two requests of one conversation.
    let post = FakePost([.ok(SSE.answer([SSE.thought, tap, SSE.tool("toolu_2", "press", #"{"keys":"cmd+b","effect":"bold","commits":false}"#)])),
                         .ok(SSE.answer([SSE.tool("toolu_3", "done", #"{"say":"It's bold."}"#)]))])
    let claude = Claude(model: Level.fast.model, post: post, ways: alone())
    var calls = [Call]()
    let reply = try await claude.next(News(opening: "Make it “bold”\nplease", picture: shot())) { calls.append($0) }
    same(calls.map(\.id), ["toolu_1", "toolu_2"])
    same(try calls[0].move.get(), .tap(x: 0.5, y: 0.5, times: 1, what: "Bold", commits: false))
    same(reply.usage, Usage(input: 12, cacheWrite: 300, cacheRead: 2500, output: 77))
    same(reply.model, "claude-haiku-5-5")
    _ = try await claude.next(News(results: [Outcome(id: "toolu_1", text: "Done.", failed: false), Outcome(id: "toolu_2", text: "No.", failed: true)], words: ["and red"], picture: shot(9))) { calls.append($0) }
    let first = object(post.sent[0]), second = object(post.sent[1])
    same(first["model"] as? String, "claude-haiku-5-5")
    same(first["max_tokens"] as? Int, 8192)
    same(first["stream"] as? Bool, true)
    same((first["output_config"] as? [String: String])?["effort"], "low")
    same((first["cache_control"] as? [String: String])?["type"], "ephemeral")
    expect(first["temperature"] == nil && first["tool_choice"] == nil && first["fallbacks"] == nil && post.betas[0] == nil)
    same((first["tools"] as? [Any])?.count, 19)
    let one = first["messages"] as! [[String: Any]], two = second["messages"] as! [[String: Any]]
    same(one.count, 1)
    same(two.map { $0["role"] as! String }, ["user", "assistant", "user"])
    // The first request is the beginning of the second one, byte for byte.
    let text1 = String(decoding: post.sent[0], as: UTF8.self), text2 = String(decoding: post.sent[1], as: UTF8.self)
    expect(text2.hasPrefix(text1.dropLast(2)))
    // Claude's own words go back as they came: the notes, and the input with its spaces and order.
    expect(text2.contains(#"{"signature":"EqQB/ab+c==","thinking":"","type":"thinking"}"#))
    expect(text2.contains(#""input":{"target": "Bold", "y": 410, "x": 590, "commits": false}}"#))
    let content = two[2]["content"] as! [[String: Any]]
    same(content.map { $0["type"] as! String }, ["tool_result", "tool_result", "text", "text", "image"])
    expect(content[0]["is_error"] == nil && content[1]["is_error"] as? Bool == true)
    same(content[2]["text"] as? String, "The owner says: and red")
    same((content[4]["transformations"] as? [String: String])?["oversized_image"], "error")
    same((content[4]["source"] as? [String: String])?["data"], Data([1, 2, 3, 9]).base64EncodedString())
    same(((one[0]["content"] as! [[String: Any]])[0])["text"] as? String, "Make it “bold”\nplease")

    // A copy goes on by itself, and the first one knows nothing of it.
    let twoPost = FakePost((0..<3).map { _ in .ok(SSE.answer([tap])) })
    let root = Claude(model: Level.fast.model, post: twoPost, ways: alone())
    let rootReply = try await root.next(News(opening: "one", picture: shot())) { _ in }
    same(rootReply.calls, ["toolu_1"])
    let branch = root.fork()
    let owed = [Outcome(id: "toolu_1", text: "Part.", failed: false, closer: Data([5, 6]))]
    _ = try await branch.next(News(opening: "zebra", results: owed, picture: shot())) { _ in }
    _ = try await root.next(News(opening: "giraffe", results: owed, picture: shot())) { _ in }
    let late = String(decoding: twoPost.sent[2], as: UTF8.self)
    expect(late.contains("giraffe") && !late.contains("zebra"))
    same((object(twoPost.sent[2])["messages"] as? [Any])?.count, 3)
    // A closer look comes as a picture inside the result.
    let mixed = (((object(twoPost.sent[1])["messages"] as! [[String: Any]])[2])["content"] as! [[String: Any]])
    same(mixed.map { $0["type"] as! String }, ["tool_result", "text", "image"])
    let inside = mixed[0]["content"] as? [[String: Any]]
    same(inside?.map { $0["type"] as! String }, ["text", "image"])
    same((inside?[1]["source"] as? [String: String])?["data"], Data([5, 6]).base64EncodedString())

    // Sonnet has another model behind it.
    let smart = await ask([.ok(SSE.answer([tap], model: "claude-sonnet-5-6"))], model: Level.smart.model)
    let body = object(smart.post.sent[0])
    same(body["fallbacks"] as? String, "default")
    same((body["output_config"] as? [String: String])?["effort"], "medium")
    same(smart.post.betas[0], "server-side-fallback-2026-07-01,mid-conversation-output-config-2026-07-01")
    let smartest = object(await ask([.ok(SSE.answer([tap], model: "claude-opus-5-6"))], model: Level.smartest.model).post.sent[0])
    expect(smartest["model"] as? String == "claude-opus-5-6" && smartest["fallbacks"] as? String == "default")
    let turned = await ask([.ok(SSE.answer([[#"{"type":"fallback","from":{"model":"a"},"to":{"model":"b"}}"#], tap], model: "claude-sonnet-5"))], model: Level.smart.model)
    expect((try? turned.reply.get().turned) == true)

    // What doesn't fit is handed over as refused, with a reason.
    for bad in [SSE.tool("a", "tap", #"{"target":"x","x":5000,"y":1,"commits":false}"#), SSE.tool("a", "tap", #"{"target":"x","x":5"#), SSE.tool("a", "rm", "{}")] {
        let r = await ask([.ok(SSE.answer([bad]))])
        if case .failure? = r.calls.first?.move { checks += 1 } else { expect(false, "\(bad)") }
        expect((try? r.reply.get()) != nil)
    }
    // Plain words are an answer.
    let talk = await ask([.ok(SSE.answer([SSE.text("It's four.")], stop: "end_turn"))])
    same(try talk.calls.first?.move.get(), .done("It's four."))

    // What goes wrong.
    func error(_ type: String, _ message: String = "") -> String { "{\"type\":\"error\",\"error\":{\"type\":\"\(type)\",\"message\":\"\(message)\"}}" }
    let cases: [(FakePost.Answer, BrainFault, Int)] = [
        (.status(401, error("authentication_error", "invalid x-api-key")), .key, 1),
        (.status(402, error("billing_error")), .credit, 1),
        (.status(400, error("invalid_request_error", "Your credit balance is too low")), .credit, 1),
        (.status(404, error("not_found_error")), .model, 1),
        (.status(429, error("rate_limit_error")), .busy, 3),
        (.status(529, error("overloaded_error")), .busy, 3),
        (.status(429, #"{"type":"error","error":{"type":"rate_limit_error","message":"","details":{"error_code":"enforced_spend_limit_reached"}}}"#), .spendCap, 1),
        (.ok(SSE.answer([], stop: "refusal")), .declined, 1),
        (.ok(SSE.answer([], stop: "max_tokens")), .muddled("stopped by max_tokens"), 1),
        (.drop([]), .offline, 2),
        (.ok(SSE.answer([SSE.thought], end: false)), .offline, 2),
        (.ok(["data: " + error("overloaded_error")]), .busy, 3),
        // A step was handed over, so it isn't asked again.
        (.drop(SSE.answer([tap], end: false)), .offline, 1),
        (.ok(SSE.answer([tap], stop: "refusal")), .declined, 1),
    ]
    for (answer, want, tries) in cases {
        let r = await ask([answer, answer, answer, answer])
        same(fault(r.reply), want)
        same(r.post.sent.count, tries)
    }
    // Busy once is no reason to give up.
    let again = await ask([.status(529, ""), .ok(SSE.answer([tap]))])
    same(again.calls.count, 1)
    // The key is in no error, however Anthropic words it.
    expect(BrainFault.allSpoken.allSatisfy { !$0.contains("sk-") })
}
extension BrainFault {
    static var allSpoken: [String] { [BrainFault.key, .credit, .spendCap, .model, .busy, .offline, .declined, .muddled("sk-ant-1")].map(\.spoken) }
}

/// Against a small server on this computer: the real connection, headers and streaming.
func testNetwork(_ port: String) async throws {
    let base = URL(string: "http://127.0.0.1:\(port)")!
    let good = Anthropic(base: base) { "sk-test" }, bad = Anthropic(base: base) { "wrong" }, none = Anthropic(base: base) { nil }
    same(await good.check(Level.fast.model), nil)
    same(await bad.check(Level.fast.model), .key)
    same(await none.check(Level.fast.model), .key)
    same(await good.check("claude-none"), .model)
    // The first step arrives long before the answer ends.
    let ways = Ways(), claude = Claude(model: Level.fast.model, post: good, ways: ways)
    let began = Date()
    var times = [Double](), names = [String]()
    let reply = try await claude.next(News(opening: "slow", picture: shot())) { times.append(Date().timeIntervalSince(began)); names.append($0.name) }
    same(names, ["tap", "done"])
    expect(times.count == 2 && times[0] < 0.6 && times[1] - times[0] > 0.6, "\(times)")
    same(reply.usage.output, 9)
    // The server checks the second request against the first.
    _ = try await claude.next(News(results: [Outcome(id: "t1", text: "Done.", failed: false), Outcome(id: "t2", text: "Done.", failed: false)], picture: shot())) { _ in }
    // It went on in the same conversation, and nothing had to be given up for it.
    expect(ways.threads && ways.effort && ways.search)
    // Cancelled in the middle: over at once.
    let mind = Claude(model: Level.fast.model, post: good)
    let task = Task { try await mind.next(News(opening: "slow", picture: shot())) { _ in } }
    try await Task.sleep(for: .seconds(0.3))
    let cut = Date()
    task.cancel()
    var cancelled = false
    do { _ = try await task.value } catch is CancellationError { cancelled = true } catch { expect(false, "\(error)") }
    expect(cancelled && Date().timeIntervalSince(cut) < 0.3)
    // Nobody there.
    let nobody = Claude(model: Level.fast.model, post: Anthropic(base: URL(string: "http://127.0.0.1:9")!) { "sk-test" }, pause: { _ in })
    do { _ = try await nobody.next(News(opening: "hi", picture: shot())) { _ in }; expect(false) } catch { same(error as? BrainFault, .offline) }
}
