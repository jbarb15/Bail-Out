import Foundation

/// One connection from this iPad to itself. The engine's calls block, so they
/// run one after another on a queue of their own.
final class Hands: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Bail-Out hands", qos: .userInitiated)
    private let flag = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
    private var device: OpaquePointer?
    private var context: OpaquePointer?

    init() { flag.initialize(to: 0) }
    deinit {
        if let context { flight_context_free(context) }
        if let device { rr_device_close(device) }
        flag.deallocate()
    }

    private func run<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { reply in queue.async { reply.resume(returning: work()) } }
    }
    /// Ends whatever is under way. A finger that is down is lifted first.
    func stop() { rr_flag_raise(flag) }
    func close() async {
        stop()
        await run { [self] in
            if let context { flight_context_free(context) }
            if let device { rr_device_close(device) }
            context = nil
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
            context = flight_context_new()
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
        enum CodingKeys: CodingKey { case ok, pid, error, reason }
        init(why: String) { error = why }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
            pid = try c.decodeIfPresent(Int32.self, forKey: .pid)
            error = try c.decodeIfPresent(String.self, forKey: .error)
            reason = try c.decodeIfPresent(String.self, forKey: .reason)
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

    /// Panel coordinates, 0…1.
    func tap(_ p: CGPoint) async -> Answer {
        await run { [self] in device.map { Self.answer(rr_device_tap($0, p.x, p.y)) } ?? Answer(why: "not connected") }
    }
    /// A finger from one panel point to another, held still before it lifts.
    func swipe(_ a: CGPoint, _ b: CGPoint, ms: UInt32) async -> Answer {
        await run { [self] in device.map { Self.answer(rr_device_swipe($0, a.x, a.y, b.x, b.y, ms)) } ?? Answer(why: "not connected") }
    }
    /// Keys of a US keyboard only.
    func type(_ text: String) async -> Answer {
        await run { [self] in device.map { Self.answer(rr_device_type($0, text)) } ?? Answer(why: "not connected") }
    }
    /// Any text, through the clipboard.
    func paste(_ text: String) async -> Answer {
        await run { [self] in device.map { Self.answer(rr_device_paste($0, text)) } ?? Answer(why: "not connected") }
    }
    func launch(_ bundle: String) async -> Answer {
        await run { [self] in device.map { Self.answer(rr_device_activate($0, bundle)) } ?? Answer(why: "not connected") }
    }
    /// The process in front.
    func front() async -> Answer {
        await run { [self] in
            guard let device, let context else { return Answer(why: "not connected") }
            return Self.answer(flight_context_read(context, device, 1800))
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
