import SwiftUI
import UIKit

/// THROWAWAY. Answers one question: can an app on this iPad open another app
/// and tap in it? No AI, no recording, nothing sent anywhere except Apple's
/// developer image being fetched, once, if the iPad lacks it.
@MainActor final class TapTest: ObservableObject {
    enum Outcome { case none, running, passed, failed }

    @Published private(set) var loopback: Bool?
    @Published private(set) var paired = PairStore.present
    @Published private(set) var pairing = false
    @Published private(set) var outcome = Outcome.none
    @Published private(set) var status = ""
    @Published private(set) var needsImage = false
    /// The touch part of the test covers the whole screen with a pad.
    @Published private(set) var padShown = false
    @Published private(set) var target: CGPoint?
    @Published private(set) var before: UIImage?
    @Published private(set) var after: UIImage?
    @Published private(set) var log = [String]()

    var busy: Bool { pairing || outcome == .running }
    var report: String { (["Bail-Out tap test"] + facts + log).joined(separator: "\n") }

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
        before = nil
        after = nil
        began = Date()
        log = []
        Awake.start()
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
                    status = "It works. Bail-Out opened Calculator and tapped in it."
                    note("PASSED")
                } else {
                    needsImage = true
                    outcome = .none
                    status = "Connected. One thing is missing: Apple’s developer tools for this iPad (about 20 MB)."
                }
            } catch { fail(error) }
            padShown = false
            target = nil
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
            installed = try await install(release, &hands)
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
    private func install(_ release: FlightAssets.Release, _ hands: inout Hands) async throws -> Bool {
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

        // 1. Touch a known point of the panel and see where it lands.
        status = "Testing taps. Hands off for a few seconds."
        padShown = true
        try await Task.sleep(for: .seconds(1))
        guard Self.fillsScreen else { throw FlightFault.notFullScreen }
        let sent = Turn.feeler
        guard let landed = try await tapAndWait(hands, panel: sent) else { throw FlightFault.noLanding }
        note(String(format: "first tap: sent %.3f %.3f, landed %.3f %.3f", sent.x, sent.y, landed.x, landed.y))
        guard let turn = Turn.measured(sent: sent, landed: landed) else { throw FlightFault.missed }
        note("panel turn: \(turn)")

        // 2. Aim at a target with what was learned.
        let goal = CGPoint(x: 0.72, y: 0.62)
        target = goal
        try await Task.sleep(for: .seconds(0.8))
        guard let hit = try await tapAndWait(hands, panel: turn.panel(goal)) else { throw FlightFault.noLanding }
        note(String(format: "aimed tap: wanted %.3f %.3f, landed %.3f %.3f", goal.x, goal.y, hit.x, hit.y))
        guard abs(hit.x - goal.x) < 0.03, abs(hit.y - goal.y) < 0.03 else { throw FlightFault.missed }

        // 3. The real question: another app. A Calculator key can do no harm.
        status = "Opening Calculator…"
        let opened = await hands.launch(Self.calculator)
        note("open Calculator: \(opened.why)")
        guard opened.ok else { throw FlightFault.launch(opened.why) }
        try await Task.sleep(for: .seconds(1.5))
        do {
            try await tapCalculator(hands, pid: opened.pid, turn: turn)
        } catch {
            await comeBack(hands)
            throw error
        }
        await comeBack(hands)
    }
    private func tapCalculator(_ hands: Hands, pid: Int32?, turn: Turn) async throws {
        let front = await hands.front()
        let hidden = UIApplication.shared.applicationState == .background
        note("in front: \(front.pid.map { $0 == pid ? "Calculator" : "another app" } ?? front.why); Bail-Out \(hidden ? "hidden" : "still visible")")
        // Tap only what is certainly Calculator. If iPadOS won't name the app
        // in front, Bail-Out being covered is enough.
        guard front.pid.map({ $0 == pid }) ?? hidden else { throw FlightFault.wrongApp }
        // The third column of keys, whichever way the iPad is held.
        let key = CGPoint(x: 0.62, y: 0.66)
        let first = await hands.screenshot()
        note("picture before: \(first.why)")
        let tapped = await hands.tap(turn.panel(key))
        note("tap in Calculator: \(tapped.why)")
        try await Task.sleep(for: .seconds(0.7))
        let second = await hands.screenshot()
        note("picture after: \(second.why)")
        before = first.png.flatMap { Self.marked($0, at: key) }
        after = second.png.flatMap { Self.marked($0, at: key) }
        guard tapped.ok else { throw FlightFault.touch(tapped.why) }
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
    /// A small copy of the picture with a ring where Bail-Out tapped.
    private static func marked(_ png: Data, at p: CGPoint) -> UIImage? {
        guard let image = UIImage(data: png), image.size.width > 0 else { return nil }
        let scale = 1000 / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            UIColor.systemRed.setStroke()
            context.cgContext.setLineWidth(6)
            context.cgContext.strokeEllipse(in: CGRect(x: p.x * size.width - 26, y: p.y * size.height - 26, width: 52, height: 52))
        }
    }
}
