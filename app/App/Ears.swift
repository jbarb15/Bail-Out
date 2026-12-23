import AVFoundation
import Speech

/// Turns what the microphone hears into words, only on this iPad. Sound is
/// never kept and never sent. Called from several threads, so everything that
/// changes is behind the lock.
final class Ears: @unchecked Sendable {
    enum Problem: Error { case microphoneDenied, noMicrophone, noEngine }

    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private var running = false
    private var notices = [NSObjectProtocol]()
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var analyzer: SpeechAnalyzer?

    /// Seconds of sound given to the engine, and where the present request began.
    private var fed = 0.0
    private var cut = 0.0
    private var settled = ""
    private var latest = ""

    private var floor: Float = 0.004
    private var loudAt = 0.0
    private var heardAt = 0.0
    var onNote: ((String) -> Void)?

    private static var clock: Double { ProcessInfo.processInfo.systemUptime }
    private func note(_ line: String) { DispatchQueue.main.async { self.onNote?(line) } }

    /// The words since the last `forget`, how long it has been quiet, and
    /// whether the microphone still gives any sound at all.
    var now: (words: String, quiet: Double, alive: Bool) {
        lock.withLock { ((settled + latest).trimmingCharacters(in: .whitespacesAndNewlines), Self.clock - loudAt, Self.clock - heardAt < 3) }
    }
    /// Begins a new request. What was said before doesn't belong to it.
    func forget() {
        let analyzer = lock.withLock { () -> SpeechAnalyzer? in
            cut = fed
            settled = ""
            latest = ""
            return self.analyzer
        }
        // Otherwise the engine might go on improving the old sentence.
        if let analyzer { Task { try? await analyzer.finalize(through: nil) } }
    }

    /// Call while Bail-Out is in front, with the audio session already active.
    /// iPadOS doesn't let a hidden app turn the microphone on.
    func start() async throws {
        let allowed = await withCheckedContinuation { c in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }
        guard allowed else { throw Problem.microphoneDenied }
        guard try await startEngine() else { throw Problem.noEngine }
        lock.withLock { running = true; heardAt = Self.clock }
        try listen()
        let center = NotificationCenter.default
        let changed = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not on the engine's own thread, which mustn't wait for itself.
            DispatchQueue.global().async { self?.revive() }
        }
        let interrupted = center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, self.lock.withLock({ self.running }) else { return }
            self.note("something else took the sound")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                try? AVAudioSession.sharedInstance().setActive(true)
                self.revive()
            }
        }
        lock.withLock { notices = [changed, interrupted] }
    }

    private func startEngine() async throws -> Bool {
        guard SpeechTranscriber.isAvailable else { note("speech engine: not on this iPad"); return false }
        var language = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if language == nil { language = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let language else { note("speech engine: no language"); return false }
        let transcriber = SpeechTranscriber(locale: language, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            note("downloading Apple's speech model")
            try await install.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { note("speech engine: no audio format"); return false }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        lock.withLock { self.format = format; self.analyzer = analyzer; self.feed = feed }
        Task.detached { [weak self] in
            do {
                for try await result in transcriber.results { self?.take(result.text, final: result.isFinal, until: result.range.end.seconds) }
            } catch { self?.note("speech engine stopped: \(Self.short(error))") }
        }
        return true
    }
    private func take(_ text: AttributedString, final: Bool, until end: Double) {
        lock.withLock {
            guard end > cut + 0.05 else { return }
            // One result can reach back over the cut. Its older words are left out.
            var words = ""
            for run in text.runs {
                if let range = run.audioTimeRange, (range.start.seconds + range.end.seconds) / 2 < cut { continue }
                words += String(text[run.range].characters)
            }
            if final { settled += words; latest = "" } else { latest = words }
        }
    }

    // MARK: The microphone

    private func listen() throws {
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0 else { throw Problem.noMicrophone }
        lock.withLock { converter = format.flatMap { AVAudioConverter(from: from, to: $0) } }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buffer, _ in self?.take(buffer) }
        engine.prepare()
        try engine.start()
    }
    /// Another app or a headset can end the microphone. Call again until it works.
    func revive() {
        guard lock.withLock({ running }), !engine.isRunning else { return }
        do { try listen(); note("microphone restarted") } catch { note("microphone lost: \(Self.short(error))") }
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
        if let feed, let format, let converter, let copy = Self.convert(buffer, with: converter, to: format) {
            fed += Double(copy.frameLength) / format.sampleRate
            feed.yield(AnalyzerInput(buffer: copy))
        }
    }
    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    func stop() {
        let (feed, analyzer, notices) = lock.withLock {
            running = false
            defer { self.feed = nil; self.analyzer = nil; self.notices = [] }
            return (self.feed, self.analyzer, self.notices)
        }
        notices.forEach(NotificationCenter.default.removeObserver)
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        feed?.finish()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }

    static func short(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) \(e.code)"
    }
}
