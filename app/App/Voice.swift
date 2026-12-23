import AVFoundation

/// Says lines out loud, one after another, and makes the small sound that
/// means "I heard you". Falls silent at once when it is told to.
@MainActor final class Voice: Speaker {
    private let ears: Ears
    private let tongue: Tongue?
    private let apple = AVSpeechSynthesizer()
    private var tick: AVAudioPlayer?
    /// The last line asked for. The next one waits for it.
    private var tail: Task<Bool, Never>?
    /// Raised when everything still to be said is void.
    private var round = 0
    /// What can be heard now, or nil.
    private(set) var line: String?
    /// The owner is talking, so nothing new begins.
    var held = false
    private(set) var paused = false
    private var current: Sound?
    var onNote: ((String) -> Void)?

    init(ears: Ears, tongue: Tongue?) {
        self.ears = ears
        self.tongue = tongue
        tick = try? AVAudioPlayer(data: Self.tone)
        tick?.volume = 0.2
        tick?.prepareToPlay()
    }

    nonisolated func say(_ line: String) async -> Bool { await add(line).value }
    nonisolated func mutter(_ line: String) { MainActor.assumeIsolated { _ = add(line) } }
    nonisolated func hush() { MainActor.assumeIsolated { silence() } }

    private func silence() {
        round += 1
        tail = nil
        line = nil
        paused = false
        current?.wanted = false
        apple.stopSpeaking(at: .immediate)
        ears.silence()
    }
    func pause(_ still: Bool) {
        guard line != nil, paused != still else { return }
        paused = still
        ears.pause(still)
    }
    @discardableResult private func add(_ words: String) -> Task<Bool, Never> {
        let before = tail, mine = round
        let task = Task {
            _ = await before?.value
            if round == mine { await speak(words, mine) }
            return round == mine
        }
        tail = task
        return task
    }

    private func speak(_ words: String, _ mine: Int) async {
        let pieces = Lines.pieces(words)
        guard !pieces.isEmpty else { return }
        var patience = 6.0
        while held, round == mine, patience > 0 {
            try? await Task.sleep(for: .milliseconds(50))
            patience -= 0.05
        }
        guard round == mine else { return }
        let sound = Sound()
        current = sound
        /// From here on it can be heard.
        let audible: @Sendable () -> Void = { [weak self] in Task { @MainActor in
            guard let self, self.round == mine else { return }
            self.line = words
            if let wait = sound.first { self.onNote?(String(format: "voice began after %.1f s", wait)) }
        } }
        for piece in pieces {
            guard round == mine else { return }
            // Each piece is made while the one before is heard.
            if let tongue { await tongue.speak(piece) { [ears] part in
                guard sound.wanted else { return false }
                if sound.add(part.count, rate: Tongue.rate) { audible() }
                ears.play(part, rate: Tongue.rate)
                return true
            } } else { await say(apple: piece, sound, audible) }
        }
        // Until it has all been heard, but never for good.
        var waited = 0.0
        while round == mine, ears.talking, waited < sound.seconds + 3 {
            try? await Task.sleep(for: .milliseconds(40))
            if !paused { waited += 0.04 }
        }
        guard round == mine else { return }
        // The room is a little behind.
        try? await Task.sleep(for: .seconds(0.15))
        guard round == mine else { return }
        // It may have been paused in its very last moment.
        pause(false)
        line = nil
    }

    /// How much there is to hear. Filled from the voice's own thread.
    private final class Sound: @unchecked Sendable {
        private let lock = NSLock(), began = Date()
        private var length = 0.0, stopped = false, start: Double?
        var seconds: Double { lock.withLock { length } }
        var first: Double? { lock.withLock { start } }
        var wanted: Bool { get { lock.withLock { !stopped } } set { lock.withLock { stopped = !newValue } } }
        /// Whether it was the first.
        func add(_ count: Int, rate: Double) -> Bool {
            lock.withLock {
                length += Double(count) / rate
                guard start == nil else { return false }
                start = Date().timeIntervalSince(began)
                return true
            }
        }
    }

    // MARK: Apple's voice, until the better one is there

    private static let best: AVSpeechSynthesisVoice? = {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let mine = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language && !$0.voiceTraits.contains(.isNoveltyVoice) }
        return mine.filter { $0.quality != .default }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }()
    private func say(apple text: String, _ sound: Sound, _ audible: @escaping @Sendable () -> Void) async {
        let speech = AVSpeechUtterance(string: text)
        speech.voice = Self.best
        speech.rate = 0.52
        let end = Once()
        let limit = Task { try await Task.sleep(for: .seconds(8)); end.over() }
        apple.write(speech) { [ears] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return end.over() }
            let count = Int(pcm.frameLength), step = pcm.stride
            var samples = [Float](repeating: 0, count: count)
            if let from = pcm.floatChannelData?[0] { for i in 0..<count { samples[i] = from[i * step] } }
            else if let from = pcm.int16ChannelData?[0] { for i in 0..<count { samples[i] = Float(from[i * step]) / 32_768 } }
            guard sound.wanted else { return }
            if sound.add(count, rate: pcm.format.sampleRate) { audible() }
            ears.play(samples, rate: pcm.format.sampleRate)
        }
        await end.wait()
        limit.cancel()
    }
    /// Something that ends once, whoever says so first.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false, waiting: CheckedContinuation<Void, Never>?
        func over() {
            let next = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                done = true
                defer { waiting = nil }
                return waiting
            }
            next?.resume()
        }
        func wait() async {
            await withCheckedContinuation { c in
                if lock.withLock({ if !done { waiting = c }; return done }) { c.resume() }
            }
        }
    }

    // MARK: The small sound

    func heard() { tick?.currentTime = 0; tick?.play() }
    /// A soft tenth of a second.
    private static var tone: Data {
        let rate = 22_050.0, count = 2600
        return Wave.file((0..<count).map { i in
            let t = Double(i) / rate, fade = pow(1 - Double(i) / Double(count), 2) * min(1, Double(i) / 200)
            return Int16(sin(2 * .pi * 587 * t) * fade * 12_000)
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
