import AVFoundation

/// Turns what the microphone hears into words, only on this iPad. Sound is
/// never kept and never sent. Called from several threads, so everything that
/// changes is behind the lock.
final class Ears: @unchecked Sendable {
    enum Problem: Error { case microphoneDenied, noMicrophone, noEngine }

    private let lock = NSLock()
    private let engine = AVAudioEngine()
    /// Everything done to the microphone, one after another.
    private let work = DispatchQueue(label: "Bail-Out microphone", qos: .userInitiated)
    private var running = false
    private var notices = [NSObjectProtocol]()
    private let transcript = Transcript()

    private var floor: Float = 0.004
    private var loudAt = 0.0
    private var heardAt = 0.0
    var onNote: ((String) -> Void)?

    private static var clock: Double { ProcessInfo.processInfo.systemUptime }
    private func note(_ line: String) { DispatchQueue.main.async { self.onNote?(line) } }

    /// The words since the last `forget`, how long it has been quiet, and
    /// whether the microphone still gives any sound at all.
    var now: (words: String, quiet: Double, alive: Bool) {
        lock.withLock { (transcript.words, Self.clock - loudAt, Self.clock - heardAt < 3) }
    }
    /// Begins a new request. What was said before doesn't belong to it.
    func forget() { transcript.forget() }

    /// Call while Bail-Out is in front, with the audio session already active.
    /// iPadOS doesn't let a hidden app turn the microphone on.
    func start() async throws {
        let allowed = await withCheckedContinuation { c in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }
        guard allowed else { throw Problem.microphoneDenied }
        transcript.onNote = { [weak self] in self?.onNote?($0) }
        guard try await transcript.start() else { throw Problem.noEngine }
        lock.withLock { running = true; heardAt = Self.clock }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            work.async { [self] in reply.resume(with: Result { try listen() }) }
        }
        let center = NotificationCenter.default
        let changed = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.revive()
        }
        let interrupted = center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, self.lock.withLock({ self.running }) else { return }
            self.note("something else took the sound")
            self.work.asyncAfter(deadline: .now() + 0.5) { self.revive() }
        }
        lock.withLock { notices = [changed, interrupted] }
    }

    // MARK: The microphone

    private func listen() throws {
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0 else { throw Problem.noMicrophone }
        transcript.expect(from)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buffer, _ in self?.take(buffer) }
        engine.prepare()
        try engine.start()
    }
    /// Another app or a headset can end the microphone. Call again until it works.
    func revive() {
        work.async { [self] in
            guard lock.withLock({ running }), !engine.isRunning else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                try listen()
                note("microphone restarted")
            } catch { note("microphone lost: \(Transcript.short(error))") }
        }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        let now = Self.clock
        heardAt = now
        if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i * buffer.stride] * samples[i * buffer.stride] }
            let level = (sum / Float(buffer.frameLength)).squareRoot()
            // Follows the noise of the room: down at once, up slowly.
            floor = level < floor ? max(level, 0.0005) : min(floor * 1.01, 0.05)
            if level > max(0.008, floor * 3) { loudAt = now }
        }
        transcript.take(buffer)
    }
    func stop() async {
        let notices = lock.withLock {
            running = false
            defer { self.notices = [] }
            return self.notices
        }
        notices.forEach(NotificationCenter.default.removeObserver)
        await withCheckedContinuation { reply in
            work.async { [self] in
                if engine.isRunning { engine.stop() }
                engine.inputNode.removeTap(onBus: 0)
                reply.resume()
            }
        }
        transcript.stop()
    }
}
