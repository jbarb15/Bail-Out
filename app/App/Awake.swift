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
    /// After something else took the sound away.
    static func revive() { if let player, !player.isPlaying { player.play() } }
    static func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    private static var silence: Data { Wave.file([Int16](repeating: 0, count: 8000), rate: 8000) }
}
