import CoreImage
import UIKit

/// The screen as iPadOS shares it with this app, once the owner has allowed it
/// at Start. Every change arrives by itself, so a look takes no time. Nothing
/// is recorded, and no sound is taken. The way through ScreenCaptureKit follows
/// Mobile Dive (Apache-2.0).
///
/// It is only believed as long as it shows the same as a true screenshot. If it
/// doesn't, or if it ends, Bail-Out goes on with screenshots.
@MainActor final class Live {
    var onNote: ((String) -> Void)?
    /// Quarter turns from a frame to the screen as the owner sees it. Nil until
    /// a screenshot has shown it.
    private var turn: Int?
    private var way: UInt8 = 0
    private var shape = CGSize.zero
    private var misses = 0
    /// When it was last compared with a screenshot.
    private var checked = 0.0

    var on: Bool { feed?.running == true && misses < 6 }
    var trusted: Bool { on && turn != nil }

    /// The newest frame, if it is newer than `since` and the iPad is still held the same way.
    func image(way: UInt8, since: Double) async -> CGImage? {
        guard let feed, trusted, let turn else { return nil }
        guard way == self.way, let frame = feed.newest, frame.size == shape else { self.turn = nil; return nil }
        // Now and then a true screenshot, in case the frames stand still.
        guard ProcessInfo.processInfo.systemUptime - checked < 45 else { return nil }
        guard frame.at >= since, ProcessInfo.processInfo.systemUptime - frame.at < 6 else { return nil }
        return await feed.image(turn, scale: 1)
    }
    /// Just enough to see whether something changed.
    func thumb() async -> Thumb? {
        guard let feed, let turn, on else { return nil }
        return await feed.image(turn, scale: 0.25).flatMap(Shot.thumb)
    }
    /// Compares the newest frame with a screenshot taken at the same moment.
    func check(_ shown: Thumb, wide: Bool, way: UInt8) async {
        guard on, let feed, let size = feed.newest?.size else { return }
        var fits = [(Int, Double)]()
        for quarter in 0..<4 where (size.width > size.height) == (wide == (quarter % 2 == 0)) {
            if let thumb = await feed.image(quarter, scale: 0.25).flatMap(Shot.thumb) { fits.append((quarter, thumb.share(shown))) }
        }
        fits.sort { $0.1 < $1.1 }
        // An empty screen looks the same upside down. Then a later one decides.
        guard let best = fits.first, best.1 < 0.06, fits.count < 2 || fits[1].1 > best.1 + 0.02 else {
            if fits.first.map({ $0.1 >= 0.06 }) ?? true { misses += 1 }
            if turn != nil || misses == 6 { onNote?(String(format: "live view doesn't fit, %.2f", fits.first?.1 ?? 1)) }
            turn = nil
            return
        }
        if turn != best.0 { onNote?("live view fits, turned by \(best.0), \(Int(size.width)) by \(Int(size.height))") }
        turn = best.0
        self.way = way
        shape = size
        checked = ProcessInfo.processInfo.systemUptime
        misses = 0
    }

    #if targetEnvironment(simulator)
    private var feed: Feed?
    func start() async -> Bool { false }
    func stop() {}
    #else
    private var feed: Feed?
    private var asking: Asking?
    /// Asks iPadOS to share the whole screen. False when the owner says no.
    func start() async -> Bool {
        let asking = Asking()
        self.asking = asking
        defer { self.asking = nil }
        guard let filter = await asking.filter() else { onNote?("live view: \(asking.why)"); return false }
        let feed = Feed()
        do { try await feed.start(filter) } catch {
            onNote?("live view didn't start: \((error as NSError).domain) \((error as NSError).code)")
            return false
        }
        for _ in 0..<60 where feed.newest == nil && feed.running { try? await Task.sleep(for: .milliseconds(50)) }
        guard feed.newest != nil else {
            onNote?("live view shows nothing")
            feed.stop()
            return false
        }
        self.feed = feed
        onNote?("live view on")
        return true
    }
    func stop() {
        feed?.stop()
        feed = nil
        turn = nil
    }
    #endif
}

/// Frames on their way in. Called from a queue of their own.
class Frames: NSObject, @unchecked Sendable {
    fileprivate let lock = NSLock()
    fileprivate var latest: (pixels: CVPixelBuffer, at: Double)?
    fileprivate var alive = false
    /// Without the graphics chip, which iPadOS takes away from an app that isn't in front.
    private let painter = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private let work = DispatchQueue(label: "Bail-Out pictures", qos: .userInitiated)

    var running: Bool { lock.withLock { alive } }
    var newest: (size: CGSize, at: Double)? {
        lock.withLock { latest.map { (CGSize(width: CVPixelBufferGetWidth($0.pixels), height: CVPixelBufferGetHeight($0.pixels)), $0.at) } }
    }
    func image(_ quarter: Int, scale: Double) async -> CGImage? {
        guard let pixels = lock.withLock({ latest?.pixels }) else { return nil }
        return await withCheckedContinuation { reply in
            work.async { [painter] in
                let ways: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
                var image = CIImage(cvPixelBuffer: pixels).oriented(ways[quarter & 3])
                if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
                reply.resume(returning: painter.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
            }
        }
    }
}

#if targetEnvironment(simulator)
final class Feed: Frames, @unchecked Sendable {}
#else
@preconcurrency import ScreenCaptureKit

final class Feed: Frames, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "Bail-Out live view", qos: .userInitiated)

    func start(_ filter: SCContentFilter) async throws {
        let config = SCStreamConfiguration()
        config.capturesAudio = false
        let points = filter.contentRect.size, scale = CGFloat(filter.pointPixelScale)
        if points.width > 0, points.height > 0, scale > 0 {
            config.width = max(2, Int((points.width * scale / 2).rounded()) * 2)
            config.height = max(2, Int((points.height * scale / 2).rounded()) * 2)
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        lock.withLock { alive = true }
        do { try await stream.startCapture() } catch {
            lock.withLock { alive = false }
            throw error
        }
    }
    func stop() {
        lock.withLock { alive = false; latest = nil }
        let stream = stream
        self.stream = nil
        Task { try? await stream?.stopCapture() }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { lock.withLock { alive = false; latest = nil } }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid else { return }
        let facts = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        if let raw = facts?[.status] as? NSNumber, let status = SCFrameStatus(rawValue: raw.intValue) {
            switch status {
            // Nothing has changed, so the last frame is still true.
            case .idle: return lock.withLock { latest?.at = ProcessInfo.processInfo.systemUptime }
            case .stopped: return lock.withLock { alive = false; latest = nil }
            case .blank, .suspended: return lock.withLock { latest = nil }
            default: break
            }
        }
        guard sample.dataReadiness == .ready, let pixels = sample.imageBuffer else { return }
        lock.withLock { if alive { latest = (pixels, ProcessInfo.processInfo.systemUptime) } }
    }
}

/// iPadOS's own question about sharing the screen.
@MainActor private final class Asking: NSObject, SCContentSharingPickerObserver {
    private let picker = SCContentSharingPicker.shared
    private var reply: CheckedContinuation<SCContentFilter?, Never>?
    private(set) var why = "not allowed"

    func filter() async -> SCContentFilter? {
        guard UIApplication.shared.applicationState == .active, picker.isAvailable else { why = "not available"; return nil }
        picker.add(self)
        var settings = SCContentSharingPickerConfiguration()
        settings.showsMicrophoneControl = false
        picker.defaultConfiguration = settings
        picker.isActive = true
        let limit = Task {
            try await Task.sleep(for: .seconds(40))
            end(nil, "no answer")
        }
        defer {
            limit.cancel()
            picker.remove(self)
        }
        return await withCheckedContinuation {
            reply = $0
            picker.present(using: .display)
        }
    }
    private func end(_ filter: SCContentFilter?, _ why: String) {
        self.why = why
        reply?.resume(returning: filter)
        reply = nil
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { Task { @MainActor in end(nil, "not allowed") } }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) { Task { @MainActor in end(nil, "refused, \((error as NSError).code)") } }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in end(filter.style == .display ? filter : nil, "only a part of the screen was chosen") }
    }
}
#endif
