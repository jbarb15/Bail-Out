import AVFoundation

/// Keeps Bail-Out running while Settings or Calculator is in front, by playing
/// silence. iPadOS otherwise pauses a hidden app after about 30 seconds, and the
/// WireGuard answers and the pairing stop with it. Only on during a job.
@MainActor enum Awake {
    private static var player: AVAudioPlayer?
    static var on: Bool { player?.isPlaying == true }

    @discardableResult static func start(microphone: Bool = false) -> Bool {
        if on { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            if microphone {
                try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP])
            } else {
                try session.setCategory(.playback, options: .mixWithOthers)
            }
            try session.setActive(true)
            let next = try AVAudioPlayer(data: silence)
            next.numberOfLoops = -1
            guard next.play() else { return false }
            player = next
            return true
        } catch { return false }
    }
    static func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// One second of 8 kHz, 16-bit, mono silence as a WAV file.
    private static var silence: Data {
        let bytes: UInt32 = 16_000
        var wav = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) } }
        add(36 + bytes)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(8000)); add(UInt32(16_000)); add(UInt16(2)); add(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        add(bytes)
        wav.append(Data(count: Int(bytes)))
        return wav
    }
}
