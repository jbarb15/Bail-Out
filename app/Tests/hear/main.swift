import AVFoundation
import Foundation

// Plays spoken sentences into the speech engine at real speed, with room noise,
// and finds the requests in them, exactly as the app does.
setvbuf(stdout, nil, _IONBF, 0)
let transcript = Transcript()
transcript.onNote = { print("note: \($0)") }
guard try await transcript.start() else { print("hear: no speech engine here"); exit(0) }
let files = CommandLine.arguments.dropFirst()
var samples = [Float](), rate = 0.0, ends = [(Double, String)]()
for file in files {
    let sound = try AVAudioFile(forReading: URL(fileURLWithPath: file))
    rate = sound.processingFormat.sampleRate
    let buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: AVAudioFrameCount(sound.length))!
    try sound.read(into: buffer)
    samples += Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    ends.append((Double(samples.count) / rate, (file as NSString).lastPathComponent))
    samples += [Float](repeating: 0, count: Int(rate * 1.3))
}
samples += [Float](repeating: 0, count: Int(rate * 2))
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
transcript.expect(format)
var cutter = Cutter(), last = "", loud = 0.0, i = 0, found = 0
let began = ProcessInfo.processInfo.systemUptime, step = Int(rate / 25)
while i + step <= samples.count {
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(step))!
    buffer.frameLength = AVAudioFrameCount(step)
    var sum: Float = 0
    for k in 0..<step { let v = samples[i + k]; buffer.floatChannelData![0][k] = v + Float.random(in: -0.001...0.001); sum += v * v }
    transcript.take(buffer)
    i += step
    let at = Double(i) / rate
    if (sum / Float(step)).squareRoot() > 0.008 { loud = at }
    let ahead = at - (ProcessInfo.processInfo.systemUptime - began)
    if ahead > 0 { try await Task.sleep(for: .seconds(ahead)) }
    let words = transcript.words
    if words != last {
        last = words
        if cutter.update(words, at: at) == .stop { print(String(format: "%6.2f STOP", at)) }
    }
    switch cutter.tick(at: at, quiet: at - loud) {
    case .maybe(let w): print(String(format: "%6.2f maybe  ", at) + w)
    case .sure(let w):
        found += 1
        let end = ends.last { $0.0 < at + 0.3 } ?? (0, "?")
        print(String(format: "%6.2f REQUEST %@   [%@, %.2f s after it ended]", at, w, end.1, at - end.0))
        transcript.forget()
        last = ""
    case .stop, nil: break
    }
    if !cutter.open, last != "", Words.isStop(last) { transcript.forget(); last = "" }
}
print("hear: \(found) requests in \(files.count) sentences")
exit(0)
