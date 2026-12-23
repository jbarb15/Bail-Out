import UIKit

/// The iPad's connection to itself: WireGuard's answer, the pairing, and
/// Apple's developer image.
@MainActor final class Session: ObservableObject {
    @Published private(set) var loopback: Bool?
    @Published private(set) var paired = PairStore.present
    @Published private(set) var pairing = false
    @Published private(set) var needsImage = false
    @Published private(set) var status = ""
    @Published private(set) var problem: String?

    var busy: Bool { pairing || connecting }
    var onNote: ((String) -> Void)?
    /// True while Bail-Out is listening, so nothing is taken away from it.
    var busyElsewhere: () -> Bool = { false }

    private var pending: SelfPair?
    private var portTaken = false
    private var connecting = false
    private var installing = false
    private func note(_ line: String) { onNote?(line) }

    #if DEBUG
    private var posing = false
    func pose(paired: Bool) { posing = true; self.paired = paired; loopback = paired }
    #endif

    // MARK: Reaching this iPad

    /// Runs while the app is open. WireGuard needs this app to answer it.
    func watchLoopback() async {
        #if DEBUG
        if posing { return }
        #endif
        while !Task.isCancelled {
            // The installer needs the port while Bail-Out is hidden.
            if !busy, !busyElsewhere(), UIApplication.shared.applicationState != .background { await checkLoopback() }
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
    func wentToBackground() { if !busy, !busyElsewhere() { bail_loopback_stop() } }

    // MARK: Pairing

    func pair() {
        guard !busy, !busyElsewhere() else { return }
        pairing = true
        problem = nil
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
                let fault = (error as? FlightFault) ?? .support("\(error)")
                note("pairing stopped: \(fault)")
                status = ""
                problem = fault.message
            }
        }
    }
    func cancelPairing() { pending?.cancel() }
    func forget() {
        guard !busy, !busyElsewhere() else { return }
        PairStore.clear()
        paired = false
        status = "Pairing removed from Bail-Out. You can also remove it in Settings › Privacy & Security › Developer Mode."
    }

    // MARK: Connecting

    /// A working connection, or nil when Apple's developer image is missing and
    /// nobody has agreed to fetch it yet.
    func connect(installingImage: Bool) async throws -> Hands? {
        connecting = true
        installing = installingImage
        needsImage = false
        problem = nil
        defer { connecting = false; installing = false; status = "" }
        var hands = Hands()
        do {
            try await connect(&hands)
            if try await ready(&hands, install: installingImage) { return hands }
            needsImage = true
        } catch {
            await hands.close()
            throw error
        }
        await hands.close()
        return nil
    }
    /// In the middle of a session. Everything was fine a moment ago.
    func reconnect() async throws -> Hands {
        var hands = Hands()
        try await connect(&hands)
        return hands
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
                if self.installing { self.status = "Downloading Apple’s developer tools… \(percent)%" }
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
}
