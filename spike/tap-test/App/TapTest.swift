import SwiftUI
import UIKit
import Vision

/// THROWAWAY. Can an app on this iPad type, scroll, listen and speak while
/// another app is in front? No AI and nothing recorded. Speech is turned into
/// words on the iPad. Only Apple's developer image and speech model are fetched.
@MainActor final class TapTest: ObservableObject {
    enum Outcome { case none, running, passed, failed }
    enum Page { case none, pad, typing, scrolling }
    enum Part: String, CaseIterable { case typing, scrolling, hearing, stopping }

    @Published private(set) var loopback: Bool?
    @Published private(set) var paired = PairStore.present
    @Published private(set) var pairing = false
    @Published private(set) var outcome = Outcome.none
    @Published private(set) var status = ""
    @Published private(set) var needsImage = false
    /// What covers the screen while Bail-Out tests itself.
    @Published private(set) var page = Page.none
    @Published private(set) var results = [Part: Bool]()
    weak var box: UITextView?
    weak var list: UIScrollView?
    @Published private(set) var after: UIImage?
    @Published private(set) var log = [String]()

    var busy: Bool { pairing || outcome == .running }
    var report: String { (["Bail-Out type and talk test"] + facts + log).joined(separator: "\n") }

    private var pending: SelfPair?
    private var landing: CheckedContinuation<CGPoint?, Never>?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var began = Date()
    private var portTaken = false
    private static let calculator = "com.apple.calculator"

    private var facts: [String] {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ["\(model), iPadOS \(UIDevice.current.systemVersion), test build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")"]
    }
    private func note(_ line: String) {
        log.append(String(format: "%6.1f  ", Date().timeIntervalSince(began)) + line)
    }

    // MARK: Reaching this iPad

    /// Runs while the app is open. WireGuard needs this app to answer it.
    func watchLoopback() async {
        while !Task.isCancelled {
            if !busy { await checkLoopback() }
            try? await Task.sleep(for: .seconds(2))
        }
    }
    @discardableResult private func checkLoopback() async -> Bool {
        portTaken = bail_loopback_start() == 1
        // An installer that still holds the port may answer just as well.
        let works = await LoopbackProbe.returns(timeout: 1500)
        loopback = works
        return works
    }
    var loopbackHelp: String { (portTaken ? FlightFault.portTaken : .vpnOff).message }

    /// Lets the installer have the port back, but not in the middle of a job.
    func wentToBackground() { if !busy { bail_loopback_stop() } }

    // MARK: Pairing

    func pair() {
        guard !busy else { return }
        pairing = true
        outcome = .none
        began = Date()
        log = []
        status = "Allow Local Network if iPadOS asks."
        note("pairing started, \(Awake.start() ? "staying awake" : "short background time")")
        let request = SelfPair()
        pending = request
        request.onPublished = { [weak self] in
            self?.status = "Now open Settings › Privacy & Security › Developer Mode, choose Bail-Out and approve it. Then come back here."
            self?.note("visible to Settings")
        }
        request.start { [weak self] result in
            guard let self else { return }
            pending = nil
            pairing = false
            Awake.stop()
            do {
                try PairStore.save(result.get())
                paired = true
                status = "Paired."
                note("paired")
            } catch is CancellationError {
                status = ""
            } catch {
                fail(error)
            }
        }
    }
    func cancelPairing() { pending?.cancel() }
    func forget() {
        guard !busy else { return }
        PairStore.clear()
        paired = false
        status = "Pairing removed from Bail-Out. You can also remove it in Settings › Privacy & Security › Developer Mode."
    }

    private func fail(_ error: Error) {
        let fault = (error as? FlightFault) ?? .support("\(error)")
        note("STOPPED: \(fault)")
        status = fault.message
        outcome = .failed
    }

    // MARK: The test

    func start(installingImage: Bool = false) {
        guard !busy else { return }
        outcome = .running
        needsImage = false
        results = [:]
        after = nil
        began = Date()
        log = []
        // Not checked here: the report says if the microphone or the speaker fails.
        Awake.start(microphone: true)
        background = UIApplication.shared.beginBackgroundTask(withName: "Tap test") { [weak self] in
            MainActor.assumeIsolated { self?.note("out of background time"); self?.release() }
        }
        Task {
            var hands = Hands()
            do {
                try await connect(&hands)
                if try await ready(&hands, install: installingImage) {
                    try await test(hands)
                    outcome = .passed
                    status = "It works. Bail-Out typed, scrolled, heard you and stopped when you said so."
                    note("PASSED")
                } else {
                    needsImage = true
                    outcome = .none
                    status = "Connected. One thing is missing: Apple’s developer tools for this iPad (about 20 MB)."
                }
            } catch { fail(error) }
            page = .none
            await hands.close()
            release()
        }
    }
    private func release() {
        if outcome != .running { Awake.stop() }
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func connect(_ hands: inout Hands) async throws {
        status = "Connecting…"
        let pairing = try PairStore.read()
        if DeveloperMode.enabled() == false { throw FlightFault.developerMode }
        guard await checkLoopback() else { throw portTaken ? FlightFault.portTaken : .vpnOff }
        note("loopback works, \(bail_loopback_returned()) packets returned")
        let hints = await FlightPort.look()
        note("pairing service: \(hints.denied ? "Local Network is off" : hints.adverts.contains(where: \.local) ? "advertised" : "not advertised")")

        var last = FlightAttempt()
        for port in FlightPort.order(hints, remembered: FlightPort.remembered()) {
            last = await hands.open(pairing, port: port)
            note("connect: \(last.line)")
            if !last.opening.wrongDoor { break }
        }
        if last.opening.wrongDoor {
            status = "Finding the iPad’s controls. This can take half a minute…"
            let found = await hands.sweep()
            note("search: \(found.line)")
            if let port = found.port {
                last = await hands.open(pairing, port: port)
                note("connect: \(last.line)")
            }
        }
        // iPadOS knew the pairing but went quiet. Nothing has been touched yet,
        // so connecting again is safe.
        for wait in [1.2, 3] where last.opening.stalled {
            await hands.close()
            hands = Hands()
            try await Task.sleep(for: .seconds(wait))
            last = await hands.open(pairing, port: last.port)
            note("connect again: \(last.line)")
        }
        guard last.opening == .ready else { throw FlightFault.connect(last) }
        FlightPort.remember(last.port)
    }

    /// False when Apple's developer image is missing and nobody has agreed to
    /// fetch it yet.
    private func ready(_ hands: inout Hands, install: Bool) async throws -> Bool {
        let state = await hands.support()
        note("developer image: \(state)")
        switch state {
        case 1: return true
        case 2: break
        case 8: throw FlightFault.developerMode
        default: throw FlightFault.support("probe \(state)")
        }
        guard install else { return false }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var installed = false
        for release in FlightAssets.releases(major: system.majorVersion, minor: system.minorVersion) where !installed {
            installed = try await put(release, on: &hands)
        }
        guard installed else { throw FlightFault.support("iPadOS refused both images") }
        for wait in [1.0, 3, 5] {
            try await Task.sleep(for: .seconds(wait))
            await hands.close()
            hands = Hands()
            try await connect(&hands)
            let state = await hands.support()
            note("developer image: \(state)")
            if state == 1 {
                FlightAssets.discard()
                return true
            }
        }
        throw FlightFault.support("services missing after install")
    }

    /// False when iPadOS refused this image. Nothing is left behind then, so
    /// another can be tried.
    private func put(_ release: FlightAssets.Release, on hands: inout Hands) async throws -> Bool {
        status = "Downloading Apple’s developer tools…"
        let folder = try await FlightAssets.prepare(release) { percent in
            Task { @MainActor in
                if self.outcome == .running { self.status = "Downloading Apple’s developer tools… \(percent)%" }
            }
        }
        note("image \(release.version) (\(release.build)) downloaded and checked")
        // The download can outlast the connection.
        await hands.close()
        hands = Hands()
        try await connect(&hands)
        status = "Asking Apple to approve them for this iPad…"
        guard let request = await hands.ticketRequest(folder) else { throw FlightFault.support("request") }
        let ticket = try await FlightAssets.ticket(for: request)
        note("Apple approved the image")
        status = "Installing…"
        let result = await hands.install(folder, ticket: ticket)
        note("install: \(result)")
        if !Hands.refusal.isEmpty { note("iPadOS said: \(Hands.refusal)") }
        if result == 1 || result == 2 { return true }
        guard result <= -5 else { throw FlightFault.support("install \(result)") }
        return false
    }

    private func test(_ hands: Hands) async throws {
        note("screen: \(await hands.screenFacts())")
        // The microphone has to come on while Bail-Out is still in front.
        status = "Getting ready to listen. Allow the microphone and speech if iPadOS asks."
        let ears = Ears()
        var listening = false
        do { try await ears.start(); listening = true } catch { note("microphone: \(error)") }
        ears.takeNotes().forEach(note)
        defer { ears.stop() }

        // Which way the touch panel faces.
        status = "Testing. Hands off for a few seconds."
        page = .pad
        try await Task.sleep(for: .seconds(1))
        guard Self.fillsScreen else { throw FlightFault.notFullScreen }
        let sent = Turn.feeler
        guard let landed = try await tapAndWait(hands, panel: sent) else { throw FlightFault.noLanding }
        guard let turn = Turn.measured(sent: sent, landed: landed) else { throw FlightFault.missed }
        note("panel turn: \(turn)")

        await checkTyping(hands, turn)
        await checkScrolling(hands, turn)
        page = .none

        guard listening else { throw FlightFault.microphone }
        status = "Opening Calculator…"
        let opened = await hands.launch(Self.calculator)
        note("open Calculator: \(opened.why)")
        guard opened.ok else { throw FlightFault.launch(opened.why) }
        try await Task.sleep(for: .seconds(1.5))
        let front = await hands.front()
        let hidden = UIApplication.shared.applicationState == .background
        note("in front: \(front.pid.map { $0 == opened.pid ? "Calculator" : "another app" } ?? front.why); Bail-Out \(hidden ? "hidden" : "still visible")")
        // Type only into what is certainly Calculator.
        guard front.pid.map({ $0 == opened.pid }) ?? hidden else {
            await comeBack(hands)
            throw FlightFault.wrongApp
        }
        await checkTalking(hands, ears)
        await comeBack(hands)
        ears.takeNotes().forEach(note)
        if let after, let words = await Self.read(after) {
            note("Calculator shows 144: \(words.contains { $0.contains("144") } ? "yes" : "no")")
        }
        note(results.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value ? "ok" : "FAILED")" }.joined(separator: ", "))
        guard Part.allCases.allSatisfy({ results[$0] == true }) else { throw FlightFault.parts }
    }

    /// Into a text box of our own, where what arrives can be compared.
    private func checkTyping(_ hands: Hands, _ turn: Turn) async {
        results[.typing] = false
        page = .typing
        try? await Task.sleep(for: .seconds(1))
        guard let box, let window = box.window, window.bounds.width > 0 else { return note("typing: no text box") }
        let middle = box.convert(CGPoint(x: box.bounds.midX, y: box.bounds.midY), to: window)
        let spot = CGPoint(x: middle.x / window.bounds.width, y: middle.y / window.bounds.height)
        note("tap in the text box: \(await hands.tap(turn.panel(spot)).why)")
        try? await Task.sleep(for: .seconds(0.8))
        if !box.isFirstResponder { note("the tap didn't select the text box"); box.becomeFirstResponder() }
        let line = "Hello from Bail-Out! It's typing 100% by itself, on this iPad: (1 + 2) = 3."
        let began = Date()
        let typed = await hands.type(line)
        let took = Date().timeIntervalSince(began)
        try? await Task.sleep(for: .seconds(0.6))
        let got = box.text ?? ""
        results[.typing] = typed.ok && Words.same(got, line)
        note("typing: \(typed.why), \(line.count) characters in \(String(format: "%.1f", took)) s, \(got == line ? "exact" : Words.same(got, line) ? "right, curly marks" : "arrived as “\(got)”")")

        box.text = ""
        let odd = "Café, ½, naïve, 5 × 5 😀"
        let pasted = await hands.paste(odd)
        try? await Task.sleep(for: .seconds(0.8))
        note("pasting: \(pasted.why), \((box.text ?? "") == odd ? "exact" : "arrived as “\(box.text ?? "")”")")
        box.resignFirstResponder()
    }

    private func checkScrolling(_ hands: Hands, _ turn: Turn) async {
        results[.scrolling] = false
        page = .scrolling
        try? await Task.sleep(for: .seconds(1))
        guard let list, list.bounds.height > 0 else { return note("scrolling: no list") }
        let before = list.contentOffset.y
        let moved = await hands.swipe(turn.panel(CGPoint(x: 0.5, y: 0.75)), turn.panel(CGPoint(x: 0.5, y: 0.35)), ms: 400)
        try? await Task.sleep(for: .seconds(1))
        let share = (list.contentOffset.y - before) / list.bounds.height
        results[.scrolling] = moved.ok && share > 0.2
        note("scrolling: \(moved.why), moved \(String(format: "%.2f", share)) of the screen, wanted about 0.40")
    }

    /// The whole loop without an AI: hear, act in another app, be stopped.
    private func checkTalking(_ hands: Hands, _ ears: Ears) async {
        results[.hearing] = false
        results[.stopping] = false
        let mouth = Mouth()
        note("speaking: \(await mouth.say("Say: what is twelve times twelve?") ? "ok" : "no sound")")
        try? await Task.sleep(for: .seconds(0.3))
        ears.open()
        let sum = await ears.wait(12, for: Words.isTwelveTimesTwelve)
        note("asked for twelve times twelve: \(sum.map { "heard by the \($0.by) engine\($0.delay.map { String(format: ", %.1f s after you began", $0) } ?? "")" } ?? "NOT heard")")
        // The other engine may need a moment more.
        try? await Task.sleep(for: .seconds(0.6))
        note("words: \(ears.summary)")
        ears.mute()
        results[.hearing] = sum != nil
        if sum != nil {
            let typed = await hands.type("12*12=")
            note("typed into Calculator: \(typed.why)")
            try? await Task.sleep(for: .seconds(0.8))
        }
        let picture = await hands.screenshot()
        note("picture: \(picture.why)")
        after = picture.png.flatMap(Self.small)

        _ = await mouth.say("Now I'll type ones. Say stop.")
        try? await Task.sleep(for: .seconds(0.3))
        ears.open()
        var count = 0
        var stopped: Ears.Heard?
        while count < 60, stopped == nil {
            let typed = await hands.type("1")
            guard typed.ok else { note("typing ones: \(typed.why)"); break }
            count += 1
            stopped = await ears.wait(0.2, for: Words.isStop)
        }
        results[.stopping] = stopped != nil
        note("stop: \(stopped.map { "heard by the \($0.by) engine\($0.delay.map { String(format: ", %.1f s after you began", $0) } ?? "")" } ?? "NOT heard"), \(count) ones typed")
        note("words: \(ears.summary)")
        ears.mute()
        _ = await mouth.say(stopped != nil ? "Stopped." : "I didn't hear you.")
    }
    private func comeBack(_ hands: Hands) async {
        // The installer may have renamed the app, so ask rather than assume.
        guard let own = Bundle.main.bundleIdentifier else { return }
        note("come back: \(await hands.launch(own).why)")
    }

    // MARK: Taps on our own pad

    private func tapAndWait(_ hands: Hands, panel: CGPoint) async throws -> CGPoint? {
        let answer = Task { await self.nextLanding(within: 15) }
        await Task.yield()
        let sent = await hands.tap(panel)
        note("tap: \(sent.why)")
        guard sent.ok else {
            landed(nil)
            throw FlightFault.touch(sent.why)
        }
        return await answer.value
    }
    private func nextLanding(within seconds: Double) async -> CGPoint? {
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            landed(nil)
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { landing = $0 }
    }
    /// The pad reports where a touch began, as 0…1 of the whole screen.
    func landed(_ point: CGPoint?) {
        landing?.resume(returning: point)
        landing = nil
    }

    private static var fillsScreen: Bool {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let screen = window.windowScene?.screen.bounds.size else { return false }
        return abs(window.bounds.width - screen.width) < 2 && abs(window.bounds.height - screen.height) < 2
    }
    private nonisolated static func small(_ png: Data) -> UIImage? {
        guard let image = UIImage(data: png), image.size.width > 0 else { return nil }
        let scale = 1400 / max(image.size.width, image.size.height)
        return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    }
    private nonisolated static func read(_ image: UIImage) async -> [String]? {
        guard let picture = image.cgImage else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        do { try VNImageRequestHandler(cgImage: picture).perform([request]) } catch { return nil }
        return request.results?.compactMap { $0.topCandidates(1).first?.string }
    }
}
