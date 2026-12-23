import AVFoundation
import Speech

/// Listens with both of Apple's speech engines at once, only on this iPad.
/// The test is to learn which one keeps working while another app is in front.
/// Called from several threads, so everything that changes is behind the lock.
final class Ears: @unchecked Sendable {
    enum Problem: Error { case microphoneDenied, noMicrophone, noEngine }
    struct Heard { let by: String; let text: String; let delay: Double? }

    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private var texts = [String: String]()
    private var lines = [String]()
    private var muted = true
    private var running = false
    private var buffers = 0
    private var loudest: Float = 0
    private var loudSince: Date?
    private var notices = [NSObjectProtocol]()

    // The newer engine: one long session.
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var analyzer: SpeechAnalyzer?
    private var fed = 0.0
    private var cut = 0.0
    private var settled = ""

    // The older engine: a new request for each thing to hear.
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var round = 0

    private func note(_ line: String) { lock.withLock { if lines.count < 40 { lines.append(line) } } }
    /// What happened since the last call, for the report.
    func takeNotes() -> [String] { lock.withLock { defer { lines = [] }; return lines } }

    // MARK: Setting up

    static func permissions() async -> (microphone: Bool, speech: Bool) {
        let microphone = await withCheckedContinuation { c in AVAudioApplication.requestRecordPermission { c.resume(returning: $0) } }
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
        return (microphone, speech)
    }

    /// Call while Bail-Out is in front, with the audio session already active.
    /// iPadOS doesn't let a hidden app turn the microphone on.
    func start() async throws {
        let allowed = await Self.permissions()
        guard allowed.microphone else { throw Problem.microphoneDenied }
        if allowed.speech, let r = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
           r.supportsOnDeviceRecognition {
            r.queue = OperationQueue()
            lock.withLock { recognizer = r }
        } else { note("older speech engine: \(allowed.speech ? "not on this iPad" : "not allowed")") }
        do { try await startNewer() } catch { note("newer speech engine: \(Self.short(error))") }
        guard lock.withLock({ feed != nil || recognizer != nil }) else { throw Problem.noEngine }

        lock.withLock { running = true }
        try listen()
        let center = NotificationCenter.default
        let changed = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not on the engine's own thread, which mustn't wait for itself.
            DispatchQueue.global().async { self?.audioChanged() }
        }
        let interrupted = center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self, self.lock.withLock({ self.running }) else { return }
            self.note("something else took the sound")
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                try? AVAudioSession.sharedInstance().setActive(true)
                self.audioChanged()
            }
        }
        lock.withLock { notices = [changed, interrupted] }
        note("listening with \(lock.withLock { [feed == nil ? nil : "newer", recognizer == nil ? nil : "older"].compactMap { $0 } }.joined(separator: " and ")) engine")
    }

    private func startNewer() async throws {
        guard SpeechTranscriber.isAvailable else { return note("newer speech engine: not on this iPad") }
        var language = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if language == nil { language = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let language else { return note("newer speech engine: no language") }
        let transcriber = SpeechTranscriber(locale: language, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            note("downloading Apple's speech model")
            try await install.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            return note("newer speech engine: no audio format")
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        lock.withLock { self.format = format; self.analyzer = analyzer; self.feed = feed }
        Task.detached { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.newer(String(result.text.characters), final: result.isFinal, until: result.range.end.seconds)
                }
            } catch { self?.note("newer speech engine stopped: \(Self.short(error))") }
        }
    }
    private func newer(_ text: String, final: Bool, until end: Double) {
        lock.withLock {
            // About sound from before the last clear.
            guard end > cut else { return }
            texts["newer"] = settled + text
            if final { settled += text }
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
    private func audioChanged() {
        guard lock.withLock({ running }), !engine.isRunning else { return }
        do { try listen(); note("microphone restarted") } catch { note("microphone lost: \(Self.short(error))") }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard running else { return }
        buffers += 1
        if muted {
            // Silence, so the engines don't hear Bail-Out's own voice.
            for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
                if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) }
            }
        } else if let samples = buffer.floatChannelData?[0] {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += samples[i * buffer.stride] * samples[i * buffer.stride] }
            let level = (sum / Float(max(1, buffer.frameLength))).squareRoot()
            loudest = max(loudest, level)
            if level > 0.015, loudSince == nil { loudSince = Date() }
        }
        request?.append(buffer)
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

    // MARK: Hearing

    func mute() { lock.withLock { muted = true } }
    /// Forgets everything said so far and listens from now on.
    func open() {
        let old: SFSpeechRecognitionTask? = lock.withLock {
            texts = [:]
            settled = ""
            cut = fed
            buffers = 0
            loudest = 0
            loudSince = nil
            muted = false
            round += 1
            request?.endAudio()
            request = nil
            defer { task = nil }
            return task
        }
        old?.cancel()
        guard let recognizer = lock.withLock({ recognizer }) else { return }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        let mine: Int = lock.withLock { request = next; return round }
        let started = recognizer.recognitionTask(with: next) { [weak self] result, error in
            guard let self else { return }
            let text = result?.bestTranscription.formattedString
            let current = lock.withLock { () -> Bool in
                guard self.round == mine else { return false }
                if let text, !text.isEmpty { self.texts["older"] = text }
                return true
            }
            if current, let error { self.note("older speech engine: \(Self.short(error))") }
        }
        lock.withLock { task = started }
    }

    /// The first engine whose words fit, or nil when the time is up.
    func wait(_ seconds: Double, for fits: (String) -> Bool) async -> Heard? {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if let heard = check(fits) { return heard }
            try? await Task.sleep(for: .milliseconds(40))
        } while Date() < end
        return nil
    }
    func check(_ fits: (String) -> Bool) -> Heard? {
        let (all, loud) = lock.withLock { (texts, loudSince) }
        for name in ["newer", "older"] {
            guard let text = all[name], fits(text) else { continue }
            return Heard(by: name, text: text, delay: loud.map { Date().timeIntervalSince($0) })
        }
        return nil
    }
    /// What each engine has, for the report.
    var summary: String {
        lock.withLock {
            "newer \(texts["newer"].map { "“\($0.suffix(80))”" } ?? "nothing"), older \(texts["older"].map { "“\($0.suffix(80))”" } ?? "nothing"), \(buffers) sound pieces, loudest \(String(format: "%.3f", loudest))"
        }
    }

    func stop() {
        let (task, feed, analyzer, notices) = lock.withLock {
            running = false
            round += 1
            defer { self.task = nil; request = nil; self.feed = nil; self.analyzer = nil; self.notices = [] }
            return (self.task, self.feed, self.analyzer, self.notices)
        }
        notices.forEach(NotificationCenter.default.removeObserver)
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task?.cancel()
        feed?.finish()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }

    private static func short(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) \(e.code) \(e.localizedDescription)"
    }
}

/// Says a line out loud and returns when it has been said.
@MainActor final class Mouth: NSObject, AVSpeechSynthesizerDelegate {
    private let voice = AVSpeechSynthesizer()
    private var waiting: CheckedContinuation<Bool, Never>?
    override init() { super.init(); voice.delegate = self }

    func say(_ line: String) async -> Bool {
        let limit = Task { try await Task.sleep(for: .seconds(12)); finish(false) }
        defer { limit.cancel() }
        return await withCheckedContinuation {
            waiting = $0
            voice.speak(AVSpeechUtterance(string: line))
        }
    }
    private func finish(_ said: Bool) { waiting?.resume(returning: said); waiting = nil }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in finish(true) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in finish(false) }
    }
}
