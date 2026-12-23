import Foundation
import SherpaOnnxC

/// A small neural voice (Pocket TTS by Kyutai) that runs on this iPad's
/// processor. Nothing it says is sent anywhere. Used from one queue only.
final class Tongue: @unchecked Sendable {
    static let rate = 24_000.0

    private let engine: OpaquePointer
    private var sample: [Float]
    private let sampleRate: Int32
    private let queue = DispatchQueue(label: "Bail-Out voice", qos: .userInitiated)

    /// Takes a second or two. Nil when the files are damaged.
    init?(_ folder: URL, voice: String) {
        var kept = [UnsafeMutablePointer<CChar>]()
        defer { kept.forEach { free($0) } }
        func c(_ s: String) -> UnsafePointer<CChar> { let p = strdup(s)!; kept.append(p); return UnsafePointer(p) }
        func file(_ name: String) -> UnsafePointer<CChar> { c(folder.appending(path: name).path) }

        guard let wave = SherpaOnnxReadWave(file("test_wavs/\(voice).wav")) else { return nil }
        defer { SherpaOnnxFreeWave(wave) }
        // Ten seconds are enough for the sound of a voice.
        sample = Array(UnsafeBufferPointer(start: wave.pointee.samples, count: min(Int(wave.pointee.num_samples), Int(wave.pointee.sample_rate) * 10)))
        sampleRate = wave.pointee.sample_rate

        var config = SherpaOnnxOfflineTtsConfig()
        config.model.pocket.lm_flow = file("lm_flow.int8.onnx")
        config.model.pocket.lm_main = file("lm_main.int8.onnx")
        config.model.pocket.encoder = file("encoder.onnx")
        config.model.pocket.decoder = file("decoder.int8.onnx")
        config.model.pocket.text_conditioner = file("text_conditioner.onnx")
        config.model.pocket.vocab_json = file("vocab.json")
        config.model.pocket.token_scores_json = file("token_scores.json")
        config.model.pocket.voice_embedding_cache_capacity = 2
        config.model.num_threads = 3
        config.model.provider = c("cpu")
        guard let engine = SherpaOnnxCreateOfflineTts(&config) else { return nil }
        self.engine = engine
    }
    deinit { SherpaOnnxDestroyOfflineTts(engine) }

    private final class Listener {
        let take: ([Float]) -> Bool
        init(_ take: @escaping ([Float]) -> Bool) { self.take = take }
    }
    /// Hands the sound over piece by piece, as soon as each is there. Ends when `take` says no.
    func speak(_ text: String, take: @escaping ([Float]) -> Bool) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                let listener = Listener(take)
                var how = SherpaOnnxGenerationConfig()
                how.speed = 1
                how.silence_scale = 1
                how.num_steps = 2
                how.reference_audio_len = Int32(sample.count)
                how.reference_sample_rate = sampleRate
                // A little less wild than usual, so that no word is lost.
                let extra = strdup(#"{"temperature": 0.6, "min_char_in_sentence": 1, "chunk_size": 6}"#)
                defer { free(extra) }
                how.extra = UnsafePointer(extra)
                sample.withUnsafeBufferPointer { voice in
                    how.reference_audio = voice.baseAddress
                    let sound = SherpaOnnxOfflineTtsGenerateWithConfig(engine, text, &how, { samples, count, _, arg in
                        guard let arg, let samples, count > 0 else { return 1 }
                        let listener = Unmanaged<Listener>.fromOpaque(arg).takeUnretainedValue()
                        return listener.take(Array(UnsafeBufferPointer(start: samples, count: Int(count)))) ? 1 : 0
                    }, Unmanaged.passUnretained(listener).toOpaque())
                    if let sound { SherpaOnnxDestroyOfflineTtsGeneratedAudio(sound) }
                }
                withExtendedLifetime(listener) {}
                done.resume()
            }
        }
    }
}
