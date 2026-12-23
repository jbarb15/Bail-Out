import Foundation

/// One connection from this iPad to itself. The engine's calls block, so they
/// run one after another on a queue of their own.
final class Hands: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Bail-Out hands", qos: .userInitiated)
    /// Questions that may be asked while a finger is moving.
    private let lookups = DispatchQueue(label: "Bail-Out lookups", qos: .userInitiated)
    /// A step holds this from its beginning. After a stop, no part of it is begun.
    let leash = Leash()
    private let flag = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
    private var device: OpaquePointer?
    private var context: OpaquePointer?
    private var names: OpaquePointer?

    init() { flag.initialize(to: 0) }
    deinit {
        if let context { flight_context_free(context) }
        if let names { flight_names_free(names) }
        if let device { rr_device_close(device) }
        flag.deallocate()
    }

    private func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { reply in queue.async { reply.resume(returning: work()) } }
    }
    private func ask<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { reply in lookups.async { reply.resume(returning: work()) } }
    }
    /// Ends whatever is under way. A finger that is down is lifted first.
    func stop() { leash.cut(); rr_flag_raise(flag) }
    /// The same, but the connection can be used again right after.
    func halt() {
        leash.cut()
        rr_flag_raise(flag)
        queue.async { [self] in rr_flag_lower(flag) }
    }
    func close() async {
        stop()
        // Lookups use the connection too, so they end first.
        await ask { [self] in
            if let context { flight_context_free(context) }
            if let names { flight_names_free(names) }
            context = nil
            names = nil
        }
        await run { [self] in
            if let device { rr_device_close(device) }
            device = nil
        }
    }

    func open(_ pairing: Data, port: UInt16) async -> FlightAttempt {
        await run { [self] in
            var result = FlightReach()
            device = pairing.withUnsafeBytes {
                flight_reach_open(port, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, flag, &result)
            }
            guard let device else {
                return .at(FlightStage(rawValue: result.stage) ?? .done, FlightCause(rawValue: result.cause) ?? .internalError,
                           port: port, ms: Int(result.total_ms))
            }
            rr_device_stop_at(device, flag)
            rr_device_bare_inputs(device, true)
            lookups.sync {
                context = flight_context_new()
                names = flight_names_new()
            }
            return .at(.done, .none, port: port, ms: Int(result.total_ms))
        }
    }
    func sweep() async -> (port: UInt16?, line: String) {
        await run { [self] in
            var stats = FlightSweep()
            let port = flight_reach_sweep(nil, 0, 32_000, flag, &stats)
            return (port == 0 ? nil : port, "\(stats.tried) ports, \(stats.silent) silent, \(stats.total_ms) ms")
        }
    }

    // MARK: Apple's developer image

    func support() async -> Int32 { await run { [self] in device.map { flight_image_probe($0) } ?? 0 } }
    func ticketRequest(_ folder: URL) async -> Data? {
        await run { [self] in
            guard let device else { return nil }
            var bytes: UnsafeMutablePointer<UInt8>?
            var count = 0
            let status = flight_image_request(device, folder.path, &bytes, &count)
            defer { if let bytes { flight_image_free(bytes, count) } }
            guard status == 1, let bytes, count > 0 else { return nil }
            return Data(bytes: bytes, count: count)
        }
    }
    func install(_ folder: URL, ticket: Data) async -> Int32 {
        await run { [self] in
            guard let device else { return 0 }
            return ticket.withUnsafeBytes {
                flight_image_install(device, folder.path, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
        }
    }

    static var refusal: String { text(bail_image_refusal()) ?? "" }

    // MARK: Actions

    struct Answer: Decodable {
        var ok = false
        var pid: Int32?
        var error: String?
        var reason: String?
        /// Only for `copied`.
        var text: String?
        var cut = false
        enum CodingKeys: CodingKey { case ok, pid, error, reason, text, cut }
        init(why: String) { error = why }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
            pid = try c.decodeIfPresent(Int32.self, forKey: .pid)
            error = try c.decodeIfPresent(String.self, forKey: .error)
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
            text = try c.decodeIfPresent(String.self, forKey: .text)
            cut = try c.decodeIfPresent(Bool.self, forKey: .cut) ?? false
        }
        var why: String { error ?? reason ?? (ok ? "ok" : "no reason given") }
    }
    private static func text(_ raw: UnsafeMutablePointer<CChar>?) -> String? {
        guard let raw else { return nil }
        defer { rr_string_free(raw) }
        return String(cString: raw)
    }
    private static func answer(_ raw: UnsafeMutablePointer<CChar>?) -> Answer {
        guard let text = text(raw) else { return Answer(why: "no answer") }
        return (try? JSONDecoder().decode(Answer.self, from: Data(text.utf8))) ?? Answer(why: "unreadable answer")
    }

    private func act(_ hold: Int, _ work: @escaping (OpaquePointer) -> UnsafeMutablePointer<CChar>?) async -> Answer {
        await run { [self] in
            // Looked at on the queue: a stop that comes later raises the flag.
            guard leash.holds(hold) else { return Answer(why: "stopped before it began") }
            return device.map { Self.answer(work($0)) } ?? Answer(why: "not connected")
        }
    }
    /// Panel coordinates, 0…1.
    func tap(_ p: CGPoint, times: Int = 1, hold: Int) async -> Answer {
        var answer = Answer(why: "no tap")
        for i in 0..<max(1, times) {
            answer = await act(hold) {
                if i > 0 { usleep(70_000) }
                return rr_device_tap($0, p.x, p.y)
            }
            guard answer.ok else { break }
        }
        return answer
    }
    /// Scrolls exactly as far as the finger goes, with no fling at the end.
    func glide(_ a: CGPoint, _ b: CGPoint, ms: UInt32, hold: Int) async -> Answer { await act(hold) { bail_glide($0, a.x, a.y, b.x, b.y, ms) } }
    /// Keys held together, such as "cmd+shift+t".
    func chord(_ name: String, times: Int, hold: Int) async -> Answer { await act(hold) { bail_chord($0, name, UInt32(times)) } }
    func home(hold: Int) async -> Answer { await act(hold) { rr_device_button($0, "home") } }
    /// Opens the touch and key channels, so that the first step is quick too.
    func warm() async -> Bool { await run { [self] in device.map { flight_warm($0) } ?? false } }
    /// How iPadOS says its picture is turned. 0 when it doesn't say.
    func way() async -> UInt8 { await run { [self] in device.map { rr_device_way($0) } ?? 0 } }
    @discardableResult func loadNames() async -> Bool {
        await ask { [self] in
            guard let names, let device else { return false }
            return flight_names_load(names, device)
        }
    }
    /// The one installed app with this name under its icon.
    func identifier(_ name: String) async -> String? {
        await ask { [self] in
            guard let names, let device else { return nil }
            return Self.text(flight_resolve_application(names, device, name))
        }
    }
    /// A finger from one panel point to another, or resting on one.
    func swipe(_ a: CGPoint, _ b: CGPoint, ms: UInt32, hold: Int) async -> Answer { await act(hold) { rr_device_swipe($0, a.x, a.y, b.x, b.y, ms) } }
    /// Keys of a US keyboard only.
    func type(_ text: String, hold: Int) async -> Answer { await act(hold) { rr_device_type($0, text) } }
    /// Any text, through the clipboard.
    func paste(_ text: String, hold: Int) async -> Answer { await act(hold) { rr_device_paste($0, text) } }
    /// The selected text of the app in front, or all of its text.
    func copied(all: Bool, most: Int, hold: Int) async -> Answer { await act(hold) { bail_copied($0, all, UInt32(most)) } }
    func launch(_ bundle: String, hold: Int) async -> Answer { await act(hold) { rr_device_activate($0, bundle) } }
    /// The process in front.
    func front() async -> Answer {
        await ask { [self] in
            guard let context, let device else { return Answer(why: "not connected") }
            return Self.answer(flight_context_read(context, device, 1200))
        }
    }
    func screenshot() async -> (png: Data?, why: String) {
        await run { [self] in
            guard let device else { return (nil, "not connected") }
            var count = 0
            var error: UnsafeMutablePointer<CChar>?
            guard let bytes = rr_device_screenshot(device, &count, &error) else {
                return (nil, Self.text(error) ?? "no reason given")
            }
            defer { rr_bytes_free(bytes, count) }
            return (Data(bytes: bytes, count: count), "ok")
        }
    }
    /// What iPadOS says about the screen. Sizes and turns only.
    func screenFacts() async -> String {
        await run { [self] in
            guard let device else { return "not connected" }
            return "size \(Self.text(rr_device_screen(device)) ?? "none"), pose \(Self.text(flight_screen_read(device, 1500)) ?? "none"), way \(rr_device_way(device))"
        }
    }
}
