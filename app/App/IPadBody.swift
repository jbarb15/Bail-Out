import UIKit
import Vision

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
    private var times = [Int](), quick = [Int](), reads = [Int]()
    /// The shared screen, if the owner allowed it.
    let view = Live()
    var live: Bool { view.trusted }
    /// When the last step began. A frame from before it says nothing about it.
    private var acted = 0.0

    init(_ hands: Hands, reconnect: @escaping () async throws -> Hands) {
        self.hands = hands
        self.reconnect = reconnect
    }
    var speed: String {
        func line(_ all: [Int], _ name: String) -> String {
            let sorted = all.sorted()
            return sorted.isEmpty ? "no \(name)" : "\(all.count) \(name), usually \(sorted[sorted.count / 2]) ms, at most \(sorted.last!) ms"
        }
        return [line(quick, "live pictures"), line(times, "screenshots"), line(reads, "times the words were read")].joined(separator: "; ")
    }

    // MARK: Looking

    func picture() async throws -> Picture {
        let start = Date()
        if live {
            async let pid = front()
            let way = await hands.way()
            if let image = await view.image(way: way, since: acted), let small = await Task.detached(priority: .userInitiated, operation: { Shot.picture(image) }).value {
                let pid = await pid
                quick.append(Int(Date().timeIntervalSince(start) * 1000))
                wide = small.width > small.height
                return Picture(jpeg: small.jpeg, width: small.width, height: small.height, thumb: small.thumb, app: pid.flatMap { apps[$0] }, full: image, front: pid)
            }
            _ = await pid
        }
        for attempt in 0..<2 {
            let hands = hands, began = Date()
            async let front = front()
            let shot = await hands.screenshot()
            if let image = shot.png.flatMap(Shot.image), let small = await Task.detached(priority: .userInitiated, operation: { Shot.picture(image) }).value {
                let pid = await front
                times.append(Int(Date().timeIntervalSince(began) * 1000))
                wide = small.width > small.height
                if view.on { await view.check(small.thumb, wide: small.width > small.height, way: await hands.way()) }
                return Picture(jpeg: small.jpeg, width: small.width, height: small.height, thumb: small.thumb, app: pid.flatMap { apps[$0] }, full: image, front: pid)
            }
            _ = await front
            try Task.checkCancellation()
            onNote?("picture: \(shot.why)")
            if shot.why.hasPrefix("stopped") { throw Snag(words: "stopped") }
            if attempt == 0 { try await again() }
        }
        throw Snag(words: "no picture")
    }
    func glimpse() async throws -> Thumb {
        if let thumb = await view.thumb() { return thumb }
        return try await picture().thumb
    }
    func lines() async throws -> (picture: Picture, lines: [Spot]) {
        let now = try await picture(), start = Date()
        guard let image = Shot.whole(now) else { throw Snag(words: "The words on the screen can't be read now. Use tap.") }
        let found: [Spot]
        do { found = try await Task.detached(priority: .userInitiated) { try Self.read(image) }.value } catch {
            onNote?("words not read: \((error as NSError).domain) \((error as NSError).code)")
            throw Snag(words: "The words on the screen can't be read now. Use tap.")
        }
        reads.append(Int(Date().timeIntervalSince(start) * 1000))
        return (now, found)
    }
    /// Reads the words in a picture, on this iPad.
    nonisolated private static func read(_ image: CGImage) throws -> [Spot] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Names of buttons aren't sentences.
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { line in
            guard let text = line.topCandidates(1).first?.string else { return nil }
            let box = line.boundingBox
            // Vision counts from the bottom.
            return Spot(text: text, x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }
    }
    func closer(_ picture: Picture, x: Double, y: Double, width: Double, height: Double) async -> Data? {
        guard let image = Shot.whole(picture) else { return nil }
        return await Task.detached(priority: .userInitiated) { Shot.closer(image, CGRect(x: x, y: y, width: width, height: height)) }.value
    }
    /// About 5,000 words.
    private static let most = 30_000
    func words(all: Bool) async throws -> String {
        let answer = await hands.copied(all: all, most: Self.most, hold: hands.leash.hold())
        guard answer.ok else {
            onNote?("not copied: \(answer.why.prefix(160))")
            if answer.why.hasPrefix("stopped") { throw Snag(words: "The owner stopped it.") }
            if !answer.why.hasPrefix("copying") { try await again() }
            throw Snag(words: "The text couldn't be copied. Scroll and look instead.")
        }
        guard let text = answer.text, !text.isEmpty else { throw Snag(words: "Nothing could be copied here. Tap in the text first, or scroll and look instead.") }
        return answer.cut ? text + "\n[It goes on, but this is all that fits.]" : text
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
        let began = Date(), hold = hands.leash.hold()
        acted = ProcessInfo.processInfo.systemUptime
        let answer: Hands.Answer
        switch move {
        case .tap(let x, let y, let times, _, _):
            answer = await hands.tap(try await panel(x, y), times: times, hold: hold)
        case .hold(let x, let y, _):
            let p = try await panel(x, y)
            answer = await hands.swipe(p, p, ms: 900, hold: hold)
        case .drag(let x1, let y1, let x2, let y2, _):
            answer = await hands.swipe(try await panel(x1, y1), try await panel(x2, y2), ms: 900, hold: hold)
        case .scroll(let heading, let share, let x, let y):
            let (a, b) = Typing.path(heading, share: share, x: x, y: y)
            answer = await hands.glide(try await panel(a.x, a.y, aimed: false), try await panel(b.x, b.y, aimed: false), ms: UInt32(300 + share * 500), hold: hold)
        case .type(let text, let field, let enter, _):
            answer = await type(text, field, enter, hold)
        case .press(let chord, let times, _, _):
            answer = chord.key == "home" ? await hands.home(hold: hold) : await hands.chord(chord.name, times: times, hold: hold)
        case .open(let app):
            answer = try await open(app, hold)
        case .look, .find, .zoom, .read, .say, .plan, .remember, .ask, .done, .ignore, .listen: return
        }
        guard !answer.ok else {
            onNote?("done in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return
        }
        // What iPadOS said, but never a name or a text.
        if case .open = move { onNote?("the app didn't open") } else { onNote?("not done: \(answer.why.prefix(160))") }
        if answer.why.hasPrefix("stopped") { throw Snag(words: "The owner stopped it.") }
        // The engine turned the step down before it began. The connection is fine.
        if answer.why.hasPrefix("1 to ") || answer.why.contains("no such key") { throw Snag(words: "That isn't possible: \(answer.why).") }
        try await again()
        // Part of it may have happened, so it isn't repeated blindly.
        throw Snag(words: "It may not have gone through. Look at the new picture.")
    }

    /// Where a point of the picture is on the touch panel, which doesn't turn with it.
    private func panel(_ x: Double, _ y: Double, aimed: Bool = true) async throws -> CGPoint {
        let way = await hands.way()
        guard let turn = PanelTurn(way: way)?.turned(offset) else {
            onNote?("iPadOS didn't say how it is turned (\(way))")
            throw Snag(words: "The iPad didn't say which way it is held. Look again.")
        }
        // Turned since the picture was taken.
        if aimed, let wide, wide != (way == 3 || way == 4) { throw Snag(words: "The iPad was turned. Look at the new picture.") }
        return turn.panel(CGPoint(x: x, y: y))
    }
    private func type(_ text: String, _ field: String, _ enter: Bool, _ hold: Int) async -> Hands.Answer {
        var answer = Hands.Answer(why: "ok")
        if !text.isEmpty {
            // The same text for the same field again: the clipboard didn't work there.
            let again = pasted.map { $0.text == text && $0.field == field && Date().timeIntervalSince($0.at) < 60 } ?? false
            pasted = nil
            switch Typing.way(text, again: again) {
            case .keys(let keys): answer = await hands.type(keys, hold: hold)
            case .clipboard(let all):
                answer = await hands.paste(all, hold: hold)
                pasted = (text, field, Date())
            }
            guard answer.ok else { return answer }
        }
        return enter ? await hands.type("\n", hold: hold) : answer
    }
    private func open(_ name: String, _ hold: Int) async throws -> Hands.Answer {
        for name in Typing.names(name) {
            guard let id = await hands.identifier(name) else { continue }
            let answer = await hands.launch(id, hold: hold)
            if let pid = answer.pid { apps[pid] = name }
            return answer
        }
        onNote?("no app with that name")
        throw Snag(words: "There is no app called \(name) on this iPad. Try its exact name, or look for it on the Home Screen.")
    }
    func close() async {
        view.stop()
        await hands.close()
    }
}
