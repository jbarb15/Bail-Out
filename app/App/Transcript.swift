import AVFoundation
import Speech

/// Apple's speech engine, on this device only. Takes sound and gives the words
/// since the last `forget`. Called from several threads.
final class Transcript: @unchecked Sendable {
    private let lock = NSLock()
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var analyzer: SpeechAnalyzer?

    /// Seconds of sound given to the engine, and where the present request began.
    private var fed = 0.0
    private var cut = 0.0
    private var settled = ""
    private var latest = ""
    var onNote: ((String) -> Void)?
    private func note(_ line: String) { DispatchQueue.main.async { self.onNote?(line) } }

    var words: String { lock.withLock { (settled + latest).trimmingCharacters(in: .whitespacesAndNewlines) } }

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

    /// False when this device has no engine for the owner's language.
    func start() async throws -> Bool {
        let english = Locale(identifier: "en-US")
        if SpeechTranscriber.isAvailable {
            var language = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
            if language == nil { language = await SpeechTranscriber.supportedLocale(equivalentTo: english) }
            guard let language else { note("speech engine: no language"); return false }
            let engine = SpeechTranscriber(locale: language, transcriptionOptions: [],
                                           reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
            return try await run(engine) { [weak self] in
                for try await result in engine.results { self?.take(result.text, final: result.isFinal, until: result.range.end.seconds) }
            }
        }
        // The one behind the keyboard's microphone key. Also on older chips.
        note("speech engine: the older one")
        var language = await DictationTranscriber.supportedLocale(equivalentTo: .current)
        if language == nil { language = await DictationTranscriber.supportedLocale(equivalentTo: english) }
        guard let language else { note("speech engine: no language"); return false }
        let engine = DictationTranscriber(locale: language, contentHints: [], transcriptionOptions: [.punctuation],
                                          reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
        return try await run(engine) { [weak self] in
            for try await result in engine.results { self?.take(result.text, final: result.isFinal, until: result.range.end.seconds) }
        }
    }
    private func run(_ engine: any SpeechModule, _ read: @escaping () async throws -> Void) async throws -> Bool {
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [engine]) {
            note("downloading Apple's speech model")
            try await install.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine]) else { note("speech engine: no audio format"); return false }
        let analyzer = SpeechAnalyzer(modules: [engine])
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        lock.withLock { self.format = format; self.analyzer = analyzer; self.feed = feed }
        Task.detached { [weak self] in
            do { try await read() } catch { self?.note("speech engine stopped: \(Self.short(error))") }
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

    /// The form of the sound that comes next.
    func expect(_ from: AVAudioFormat) { lock.withLock { converter = format.flatMap { AVAudioConverter(from: from, to: $0) } } }
    func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let feed, let format, let converter, let copy = Self.convert(buffer, with: converter, to: format) else { return }
        fed += Double(copy.frameLength) / format.sampleRate
        feed.yield(AnalyzerInput(buffer: copy))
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

    static func short(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) \(e.code)"
    }
    func stop() {
        let (feed, analyzer) = lock.withLock {
            defer { self.feed = nil; self.analyzer = nil }
            return (self.feed, self.analyzer)
        }
        feed?.finish()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}
