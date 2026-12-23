import AVFoundation

/// Turns what the microphone hears into words, only on this iPad. Sound is
/// never kept and never sent. Bail-Out's own voice is played from here too, so
/// that the iPad can take it out of what the microphone hears. Called from several threads, so everything that
/// changes is behind the lock.
final class Ears: @unchecked Sendable {
    enum Problem: Error { case microphoneDenied, noMicrophone, noEngine }

    private let lock = NSLock()
    private let engine = AVAudioEngine()
    /// Everything done to the microphone, one after another.
    private let work = DispatchQueue(label: "Bail-Out microphone", qos: .userInitiated)
    private var running = false
    private let mouth = AVAudioPlayerNode()
    private var mouthRate = 0.0
    /// The iPad takes Bail-Out's own voice out of the sound.
    private var clean = false
    private var burst = Burst()
    /// Pieces of sound not played yet, and which of them still count.
    private var queued = 0, round = 0, paused = false
    private var notices = [NSObjectProtocol]()
    private let transcript = Transcript()

    private var floor: Float = 0.004
    private var loudAt = 0.0
    private var heardAt = 0.0
    var onNote: ((String) -> Void)?

    private static var clock: Double { ProcessInfo.processInfo.systemUptime }
    private func note(_ line: String) { DispatchQueue.main.async { self.onNote?(line) } }

    /// The words since the last `forget`, how long it has been quiet, whether
    /// the microphone still gives any sound at all, and when somebody began to
    /// talk over Bail-Out.
    var now: (words: String, quiet: Double, alive: Bool, burst: Double?) {
        lock.withLock { (transcript.words, Self.clock - loudAt, Self.clock - heardAt < 3, clean ? burst.since : nil) }
    }
    /// Begins a new request. What was said before doesn't belong to it.
    func forget(since: Double? = nil) {
        lock.withLock { burst.clear() }
        transcript.forget(since: since)
    }
    func falseAlarm() { lock.withLock { burst.wrong() } }

    // MARK: Bail-Out's voice

    /// Whether anything is still to be heard.
    var talking: Bool { lock.withLock { queued > 0 } }
    func play(_ samples: [Float], rate: Double) {
        guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let mine = lock.withLock { queued += 1; return round }
        work.async { [self] in
            guard lock.withLock({ round == mine && running }), engine.isRunning else { return played(mine) }
            if mouthRate != rate {
                engine.connect(mouth, to: engine.mainMixerNode, format: format)
                mouthRate = rate
            }
            mouth.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in self?.played(mine) }
            if !lock.withLock({ paused }), !mouth.isPlaying { mouth.play() }
        }
    }
    private func played(_ mine: Int) { lock.withLock { if round == mine { queued = max(0, queued - 1) } } }
    /// Stops in the middle of a word, and can go on from there.
    func pause(_ still: Bool) {
        lock.withLock { paused = still }
        work.async { [self] in
            guard engine.isRunning, lock.withLock({ paused == still }) else { return }
            if still { mouth.pause() } else { mouth.play() }
        }
    }
    func silence() {
        lock.withLock { round += 1; queued = 0; paused = false }
        work.async { [self] in if engine.attachedNodes.contains(mouth) { mouth.stop() } }
    }

    /// Call while Bail-Out is in front, with the audio session already active.
    /// iPadOS doesn't let a hidden app turn the microphone on.
    func start() async throws {
        let allowed = await withCheckedContinuation { c in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }
        guard allowed else { throw Problem.microphoneDenied }
        transcript.onNote = { [weak self] in self?.onNote?($0) }
        guard try await transcript.start() else { throw Problem.noEngine }
        lock.withLock { running = true; heardAt = Self.clock }
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            work.async { [self] in reply.resume(with: Result { try begin() }) }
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

    private func begin() throws {
        engine.attach(mouth)
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            // Music and videos stay as loud as they were.
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            try listen()
            lock.withLock { clean = true }
            note("echo is taken out")
        } catch {
            note("echo stays in: \(Transcript.short(error))")
            engine.stop()
            try? engine.inputNode.setVoiceProcessingEnabled(false)
            try listen()
        }
    }
    private func listen() throws {
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0, let single = AVAudioFormat(standardFormatWithSampleRate: from.sampleRate, channels: 1) else { throw Problem.noMicrophone }
        transcript.expect(single)
        engine.connect(mouth, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        mouthRate = 24_000
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: from) { [weak self] buffer, _ in
            // The echo-free sound can come with extra channels. The first one is the voice.
            guard let self, let one = Self.first(buffer, single) else { return }
            self.take(one)
        }
        engine.prepare()
        try engine.start()
    }
    /// Another app or a headset can end the microphone. Call again until it works.
    func revive() {
        work.async { [self] in
            guard lock.withLock({ running }), !engine.isRunning else { return }
            // Nothing that was still to be said will come out anymore.
            lock.withLock { round += 1; queued = 0 }
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                mouth.stop()
                try listen()
                note("microphone restarted")
            } catch { note("microphone lost: \(Transcript.short(error))") }
        }
    }

    private static func first(_ buffer: AVAudioPCMBuffer, _ single: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == single { return buffer }
        guard let from = buffer.floatChannelData?[0], let out = AVAudioPCMBuffer(pcmFormat: single, frameCapacity: buffer.frameLength), let to = out.floatChannelData?[0] else { return nil }
        out.frameLength = buffer.frameLength
        for i in 0..<Int(buffer.frameLength) { to[i] = from[i * buffer.stride] }
        return out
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
            burst.take(level, seconds: Double(buffer.frameLength) / buffer.format.sampleRate, at: now, talking: queued > 0 && !paused, floor: floor)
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
                mouth.stop()
                if engine.isRunning { engine.stop() }
                engine.inputNode.removeTap(onBus: 0)
                reply.resume()
            }
        }
        transcript.stop()
    }
}
