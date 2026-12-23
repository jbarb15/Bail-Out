import Foundation

/// Conversations Anthropic keeps, thought where it is needed, and long texts in parts.
func testThreads() async throws {
    func object(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }
    func thread(_ d: Data) -> [String: String]? { object(d)["thread"] as? [String: String] }
    func messages(_ d: Data) -> [[String: Any]] { object(d)["messages"] as? [[String: Any]] ?? [] }
    func error(_ code: String, _ message: String = "") -> String { "{\"type\":\"error\",\"error\":{\"type\":\"x\",\"message\":\"\(message)\",\"details\":{\"error_code\":\"\(code)\"}}}" }
    func tap(_ id: String) -> [String] { SSE.tool(id, "tap", #"{"target":"a","x":1,"y":1,"commits":false}"#) }
    func more(_ id: String, hard: Bool = false) -> News { News(results: [Outcome(id: id, text: "Done.", failed: false)], hard: hard, picture: shot(9)) }
    func ways() -> Ways { Ways() }

    // Only what is new goes over the line.
    var post = FakePost([.ok(SSE.answer([tap("a")], id: "m1")), .ok(SSE.answer([tap("b")], id: "m2")), .ok(SSE.answer([tap("c")], id: "m3"))])
    var claude = Claude(model: Level.fast.model, post: post, ways: ways(), pause: { _ in })
    _ = try await claude.next(News(opening: "one", picture: shot())) { _ in }
    same(thread(post.sent[0]), ["type": "create"])
    expect(object(post.sent[0])["system"] != nil && object(post.sent[0])["tools"] != nil)
    expect(post.betas[0]?.contains("message-threads-2026-08-12") == true)
    _ = try await claude.next(more("a")) { _ in }
    same(thread(post.sent[1]), ["type": "continue", "previous_message_id": "m1"])
    expect(object(post.sent[1])["system"] == nil && object(post.sent[1])["tools"] == nil)
    same(messages(post.sent[1]).count, 1)
    same(object(post.sent[1])["model"] as? String, Level.fast.model)

    // Each answer can be gone on from once. A second copy sends it all again.
    let left = claude.fork(), right = claude.fork()
    _ = try await left.next(more("b")) { _ in }
    same(thread(post.sent[2])?["previous_message_id"], "m2")
    post.answers = [.ok(SSE.answer([tap("c")], id: "m4"))]
    _ = try await right.next(more("b")) { _ in }
    same(thread(post.sent[3]), ["type": "create"])
    same(messages(post.sent[3]).count, 5)

    // Forgotten there: sent again, at once and without a word.
    post = FakePost([.ok(SSE.answer([tap("a")], id: "m1")), .status(404, error("thread_not_found")), .ok(SSE.answer([tap("b")], id: "m2")), .ok(SSE.answer([tap("c")], id: "m3"))])
    claude = Claude(model: Level.fast.model, post: post, ways: ways(), pause: { _ in })
    _ = try await claude.next(News(opening: "one", picture: shot())) { _ in }
    _ = try await claude.next(more("a")) { _ in }
    same(thread(post.sent[2]), ["type": "create"])
    same(messages(post.sent[2]).count, 3)
    _ = try await claude.next(more("b")) { _ in }
    same(thread(post.sent[3])?["previous_message_id"], "m2")

    // Not possible for this account: never tried again.
    let none = ways()
    post = FakePost([.status(400, error("thread_unsupported_request")), .ok(SSE.answer([tap("a")])), .ok(SSE.answer([tap("b")]))])
    claude = Claude(model: Level.fast.model, post: post, ways: none, pause: { _ in })
    _ = try await claude.next(News(opening: "one", picture: shot())) { _ in }
    same(none.threads, false)
    _ = try await claude.next(more("a")) { _ in }
    expect(thread(post.sent[1]) == nil && thread(post.sent[2]) == nil)
    same(messages(post.sent[2]).count, 3)

    // A thread may not ask the model behind this one. The whole conversation does.
    post = FakePost([.ok(SSE.answer([], stop: "refusal", model: "claude-sonnet-5-6")), .ok(SSE.answer([tap("a")], model: "claude-sonnet-5"))])
    claude = Claude(model: Level.smart.model, post: post, ways: ways(), pause: { _ in })
    _ = try await claude.next(News(opening: "one", picture: shot())) { _ in }
    expect(thread(post.sent[1]) == nil)

    // Little thought for a plain step, more when it gets hard again.
    func levels(_ d: Data) -> [String] { messages(d).filter { $0["role"] as? String == "system" }.map { ($0["output_config"] as? [String: String])?["effort"] ?? "?" } }
    post = FakePost(["a", "b", "c", "d"].map { .ok(SSE.answer([tap($0)], model: "claude-sonnet-5-6", id: "m" + $0)) })
    claude = Claude(model: Level.smart.model, post: post, ways: ways(), pause: { _ in })
    _ = try await claude.next(News(opening: "one", picture: shot())) { _ in }
    _ = try await claude.next(more("a")) { _ in }
    _ = try await claude.next(more("b")) { _ in }
    _ = try await claude.next(more("c", hard: true)) { _ in }
    same(post.sent.map(levels), [[], ["low"], [], ["medium"]])
    same(messages(post.sent[1]).map { $0["role"] as? String }, ["user", "system"])
    same(post.sent.map { (object($0)["output_config"] as? [String: String])?["effort"] }, ["medium", "medium", "medium", "medium"])
    expect(post.betas.allSatisfy { $0 == post.betas[0] } && post.betas[0]?.contains("mid-conversation-output-config-2026-07-01") == true)
    // The fast one always thinks little.
    post = FakePost([.ok(SSE.answer([tap("a")]))])
    _ = try await Claude(model: Level.fast.model, post: post, ways: ways()).next(News(opening: "one", hard: false, picture: shot())) { _ in }
    same(levels(post.sent[0]), [])
    // Refused: done without.
    let plain = ways()
    post = FakePost([.status(400, error("", "messages.1: output_config is not supported")), .ok(SSE.answer([tap("a")], model: "claude-sonnet-5-6"))])
    _ = try await Claude(model: Level.smart.model, post: post, ways: plain).next(News(opening: "one", hard: false, picture: shot())) { _ in }
    expect(levels(post.sent[1]).isEmpty && !plain.effort && plain.threads)
    // An unknown complaint: once more in the plainest form.
    let odd = ways()
    post = FakePost([.status(400, error("", "beta header is unknown")), .ok(SSE.answer([tap("a")], model: "claude-sonnet-5-6"))])
    _ = try await Claude(model: Level.smart.model, post: post, ways: odd).next(News(opening: "one", hard: false, picture: shot())) { _ in }
    expect(levels(post.sent[1]).isEmpty && thread(post.sent[1]) == nil && !odd.effort && !odd.threads)
    // When that doesn't help either, it wasn't their fault.
    let same2 = ways()
    post = FakePost((0..<3).map { _ in .status(400, error("", "too long")) })
    do { _ = try await Claude(model: Level.smart.model, post: post, ways: same2).next(News(opening: "one", picture: shot())) { _ in }; expect(false) } catch { checks += 1 }
    expect(same2.threads && same2.effort)
    same(post.sent.count, 2)

    // A long text is handed over a paragraph at a time.
    func parts(_ pieces: [String], tool: String = "type") async throws -> [Call] {
        let post = FakePost([.ok(SSE.answer([["{\"type\":\"tool_use\",\"id\":\"t\",\"name\":\"\(tool)\",\"input\":{}}"] + pieces.map { "{\"type\":\"input_json_delta\",\"partial_json\":\(JSON.quoted($0))}" }]))])
        var calls = [Call]()
        _ = try await Claude(model: Level.fast.model, post: post, ways: ways()).next(News(opening: "one", picture: shot())) { calls.append($0) }
        return calls
    }
    func typed(_ c: Call) -> String? { if case .success(.type(let t, _, _, _)) = c.move { return t }; return nil }
    let one = String(repeating: "Plants need light. ", count: 6), two = String(repeating: "“Water” too. ", count: 9), three = "The end."
    let whole = JSON.quoted(one + "\n" + two + "\n" + three).dropFirst().dropLast()
    let head = #"{"field":"page","commits":false,"enter":false,"text":""#
    let cut = stride(from: 0, to: whole.count, by: 7).map { String(whole.dropFirst($0).prefix(7)) }
    let long = try await parts([head] + cut + ["\"}"])
    same(long.map(\.more), [true, true, false])
    same(long.compactMap(typed).joined(), one + "\n" + two + "\n" + three)
    same(typed(long[2]), three)
    same(Swift.Set(long.map(\.id)), ["t"])
    // Return is only pressed at the very end.
    let enter = try await parts([head.replacingOccurrences(of: "\"enter\":false", with: "\"enter\":true")] + cut + ["\"}"])
    same(enter.map { if case .success(.type(_, _, let e, _)) = $0.move { return e }; return true }, [false, false, true])
    // Not while it's unknown whether it sends something, and never in a chat or a password field.
    for bad in [#"{"field":"page","text":""#, #"{"field":"page","commits":true,"text":""#, #"{"field":"message","commits":false,"text":""#, #"{"field":"password","commits":false,"text":""#] {
        same(try await parts([bad] + cut + ["\"}"]).map(\.more), [false])
    }
    // An answer is spoken sentence by sentence.
    let say = try await parts([#"{"say":"Plants make sugar from light, wat"#, #"er and air. Then th"#, #"ey use it to grow. That's a"#, #"ll. Ne"#, #"at, right?"}"#], tool: "done")
    same(say.map { if case .success(.done(let s)) = $0.move { return s }; return "?" }, ["Plants make sugar from light, water and air.", "Then they use it to grow. That's all.", "Neat, right?"])
    same(say.map(\.more), [true, true, false])
    same(try await parts([#"{"say":"It's at 3.5 percent, Dr. Lee said."}"#], tool: "done").count, 1)
}
