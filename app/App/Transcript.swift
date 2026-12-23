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

    /// Seconds of sound given to the engine.
    private var fed = 0.0
    /// When the last of it was given.
    private var fedAt = 0.0
    private var heard = Heard()
    var onNote: ((String) -> Void)?
    private func note(_ line: String) { DispatchQueue.main.async { self.onNote?(line) } }

    var words: String { lock.withLock { heard.words } }

    /// Begins a new request. What was said before doesn't belong to it.
    /// `since` is the time from which words count again, if that is a moment ago.
    func forget(since: Double? = nil) {
        let analyzer = lock.withLock { () -> SpeechAnalyzer? in
            heard.forget(at: since.map { max(0, fed - max(0, fedAt - $0)) } ?? fed)
            return self.analyzer
        }
        // Otherwise the engine might go on improving the old sentence. Not in
        // the middle of the owner's first word.
        if let analyzer, since == nil { Task { try? await analyzer.finalize(through: nil) } }
    }

    func start() async throws -> Bool {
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
                for try await result in transcriber.results { self?.take(result.text, final: result.isFinal, range: result.range) }
            } catch { self?.note("speech engine stopped: \(Transcript.short(error))") }
        }
        return true
    }
    private func take(_ text: AttributedString, final: Bool, range: CMTimeRange) {
        let pieces = text.runs.map { Heard.Piece(text: String(text[$0.range].characters), start: $0.audioTimeRange?.start.seconds, end: $0.audioTimeRange?.end.seconds) }
        lock.withLock { heard.take(pieces, from: range.start.seconds, until: range.end.seconds, final: final) }
    }

    /// The form of the sound that comes next.
    func expect(_ from: AVAudioFormat) { lock.withLock { converter = format.flatMap { AVAudioConverter(from: from, to: $0) } } }
    func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let feed, let format, let converter, let copy = Self.convert(buffer, with: converter, to: format) else { return }
        fed += Double(copy.frameLength) / format.sampleRate
        fedAt = ProcessInfo.processInfo.systemUptime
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
