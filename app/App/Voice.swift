import AVFoundation

/// Says lines out loud, and makes the small sound that means "I heard you".
@MainActor final class Voice: NSObject, Speaker, AVSpeechSynthesizerDelegate {
    private let mouth = AVSpeechSynthesizer()
    private var waiting: CheckedContinuation<Void, Never>?
    /// The line whose end counts. A cut-off one reports its end late.
    private var present: AVSpeechUtterance?
    private var tick: AVAudioPlayer?
    /// What is being said now, or nil.
    private(set) var line: String?
    /// Around each line, so that Bail-Out doesn't take its own voice for the owner's.
    var onTalk: ((Bool) -> Void)?

    override init() {
        super.init()
        mouth.delegate = self
        tick = try? AVAudioPlayer(data: Self.tone)
        tick?.volume = 0.35
        tick?.prepareToPlay()
    }
    private static let best: AVSpeechSynthesisVoice? = {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let mine = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && !$0.voiceTraits.contains(.isNoveltyVoice) }
        return mine.filter { $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }()

    nonisolated func say(_ line: String) async { await speak(line) }
    nonisolated func hush() { MainActor.assumeIsolated { _ = mouth.stopSpeaking(at: .immediate) } }

    private func speak(_ words: String) async {
        guard !words.isEmpty else { return }
        if let present { mouth.stopSpeaking(at: .immediate); finished(present) }
        onTalk?(true)
        line = words
        let speech = AVSpeechUtterance(string: words)
        speech.voice = Self.best
        speech.rate = 0.53
        // Never waits for good, even if iPadOS says nothing about the end.
        let limit = Task {
            try await Task.sleep(for: .seconds(4 + Double(words.count) / 9))
            finished(speech)
        }
        present = speech
        await withCheckedContinuation {
            waiting = $0
            mouth.speak(speech)
        }
        limit.cancel()
        // The room and the speech engine are a little behind.
        try? await Task.sleep(for: .seconds(0.2))
        guard line == words else { return }
        line = nil
        onTalk?(false)
    }
    private func finished(_ speech: AVSpeechUtterance) {
        guard speech === present else { return }
        present = nil
        waiting?.resume()
        waiting = nil
    }
    func heard() { tick?.currentTime = 0; tick?.play() }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { Task { @MainActor in finished(utterance) } }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { Task { @MainActor in finished(utterance) } }

    /// A soft tenth of a second.
    private static var tone: Data {
        let rate = 22_050.0, count = 2600
        return Wave.file((0..<count).map { i in
            let t = Double(i) / rate, fade = pow(1 - Double(i) / Double(count), 2) * min(1, Double(i) / 90)
            return Int16(sin(2 * .pi * 880 * t) * fade * 12_000)
        }, rate: UInt32(rate))
    }
}

/// Sound as a WAV file in memory: 16 bits, one channel.
enum Wave {
    static func file(_ samples: [Int16], rate: UInt32) -> Data {
        let bytes = UInt32(samples.count * 2)
        var wav = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        add(36 + bytes)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(rate); add(rate * 2); add(UInt16(2)); add(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        add(bytes)
        samples.forEach { add($0) }
        return wav
    }
}
