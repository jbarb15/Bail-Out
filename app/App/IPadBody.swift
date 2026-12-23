import UIKit

/// Carries steps out on this iPad.
@MainActor final class IPadBody: Body {
    private var hands: Hands
    private let reconnect: () async throws -> Hands
    /// How this iPad's panel differs from the usual one, in quarter turns. Measured at Start.
    var offset = 0
    var onNote: ((String) -> Void)?

    private var apps = [Int32: String]()
    private var wide: Bool?
    private var pasted: (text: String, field: String, at: Date)?
    /// Milliseconds each picture took, for the report.
    private var times = [Int]()

    init(_ hands: Hands, reconnect: @escaping () async throws -> Hands) {
        self.hands = hands
        self.reconnect = reconnect
    }
    var speed: String {
        guard !times.isEmpty else { return "no pictures" }
        let sorted = times.sorted()
        return "\(times.count) pictures, usually \(sorted[sorted.count / 2]) ms, at most \(sorted.last!) ms"
    }

    // MARK: Looking

    func picture() async throws -> Picture {
        for attempt in 0..<2 {
            let hands = hands, began = Date()
            async let front = front()
            let shot = await hands.screenshot()
            if let png = shot.png, let small = await Task.detached(priority: .userInitiated, operation: { Shot.picture(png) }).value {
                let pid = await front
                times.append(Int(Date().timeIntervalSince(began) * 1000))
                wide = small.width > small.height
                return Picture(jpeg: small.jpeg, width: small.width, height: small.height, thumb: small.thumb, app: pid.flatMap { apps[$0] }, front: pid)
            }
            _ = await front
            try Task.checkCancellation()
            onNote?("picture: \(shot.why)")
            if shot.why.hasPrefix("stopped") { throw Snag(words: "stopped") }
            if attempt == 0 { try await again() }
        }
        throw Snag(words: "no picture")
    }
    func front() async -> Int32? {
        if UIApplication.shared.applicationState == .active { return getpid() }
        return await hands.front().pid
    }
    func rest(_ seconds: Double) async { if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) } }

    /// The connection can end by itself, for example when the iPad sleeps.
    private var joining: Task<Hands, Error>?
    private func again() async throws {
        let task = joining ?? Task { [reconnect, hands] in
            await hands.close()
            return try await reconnect()
        }
        joining = task
        defer { joining = nil }
        do {
            hands = try await task.value
            onNote?("connected again")
        } catch { throw Broken(spoken: "I lost my hold on the iPad. Open Bail-Out and press Start again.") }
    }

    // MARK: Acting

    nonisolated func halt() { MainActor.assumeIsolated { hands.halt() } }

    func act(_ move: Move) async throws {
        let began = Date()
        let answer: Hands.Answer
        switch move {
        case .tap(let x, let y, let times, _, _):
            answer = await hands.tap(try await panel(x, y), times: times)
        case .hold(let x, let y, _):
            let p = try await panel(x, y)
            answer = await hands.swipe(p, p, ms: 900)
        case .drag(let x1, let y1, let x2, let y2, _):
            answer = await hands.swipe(try await panel(x1, y1), try await panel(x2, y2), ms: 900)
        case .scroll(let heading, let share, let x, let y):
            let (a, b) = Typing.path(heading, share: share, x: x, y: y)
            answer = await hands.glide(try await panel(a.x, a.y), try await panel(b.x, b.y), ms: UInt32(300 + share * 500))
        case .type(let text, let field, let enter, _):
            answer = await type(text, field, enter)
        case .press(let chord, let times, _, _):
            answer = chord.key == "home" ? await hands.home() : await hands.chord(chord.name, times: times)
        case .open(let app):
            answer = try await open(app)
        case .look, .ask, .done, .ignore: return
        }
        guard !answer.ok else {
            onNote?("done in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return
        }
        // What iPadOS said, but never a name or a text.
        onNote?("not done: \(answer.why.prefix(160))")
        if answer.why.hasPrefix("stopped") { throw Snag(words: "The owner stopped it.") }
        try await again()
        // Part of it may have happened, so it isn't repeated blindly.
        throw Snag(words: "It may not have gone through. Look at the new picture.")
    }

    /// Where a point of the picture is on the touch panel, which doesn't turn with it.
    private func panel(_ x: Double, _ y: Double) async throws -> CGPoint {
        let way = await hands.way()
        guard let turn = PanelTurn(way: way)?.turned(offset) else {
            onNote?("iPadOS didn't say how it is turned (\(way))")
            throw Snag(words: "The iPad didn't say which way it is held. Look again.")
        }
        // Turned since the picture was taken.
        if let wide, wide != (way == 3 || way == 4) { throw Snag(words: "The iPad was turned. Look at the new picture.") }
        return turn.panel(CGPoint(x: x, y: y))
    }
    private func type(_ text: String, _ field: String, _ enter: Bool) async -> Hands.Answer {
        var answer = Hands.Answer(why: "ok")
        if !text.isEmpty {
            // The same text for the same field again: the clipboard didn't work there.
            let again = pasted.map { $0.text == text && $0.field == field && Date().timeIntervalSince($0.at) < 60 } ?? false
            pasted = nil
            switch Typing.way(text, again: again) {
            case .keys(let keys): answer = await hands.type(keys)
            case .clipboard(let all):
                answer = await hands.paste(all)
                pasted = (text, field, Date())
            }
            guard answer.ok else { return answer }
        }
        return enter ? await hands.type("\n") : answer
    }
    private func open(_ name: String) async throws -> Hands.Answer {
        for name in Typing.names(name) {
            guard let id = await hands.identifier(name) else { continue }
            let answer = await hands.launch(id)
            if let pid = answer.pid { apps[pid] = name }
            return answer
        }
        onNote?("no app with that name")
        throw Snag(words: "There is no app called \(name) on this iPad. Try its exact name, or look for it on the Home Screen.")
    }
    func close() async { await hands.close() }
}
