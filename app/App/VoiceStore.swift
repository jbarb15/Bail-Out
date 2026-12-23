import CryptoKit
import Foundation

/// Gets the files of the neural voice, once. They are too big for the app itself.
@MainActor final class VoiceStore: ObservableObject {
    enum State: Equatable { case missing, loading(Double), ready, failed(String) }
    @Published private(set) var state: State

    static let voices = [("bria", "Bria"), ("loona", "Loona")]
    private static let source = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-pocket-tts-int8-2026-01-26.tar.bz2")!
    private static let size = 98_337_865.0
    private static let sum = "f4da7c7bd465f7b91e89191487fe90504396a51d6f0bcf94d0787633e2657293"
    static let folder = URL.applicationSupportDirectory.appending(path: "voice-1", directoryHint: .isDirectory)

    init() { state = FileManager.default.fileExists(atPath: Self.folder.path) ? .ready : .missing }

    /// By itself only over Wi-Fi, because it is about 100 MB.
    func load(anyNetwork: Bool = false) async {
        switch state {
        case .ready, .loading: return
        case .missing, .failed: state = .loading(0)
        }
        do {
            let config = URLSessionConfiguration.ephemeral
            config.allowsExpensiveNetworkAccess = anyNetwork
            config.allowsConstrainedNetworkAccess = anyNetwork
            config.timeoutIntervalForRequest = 60
            let progress = Progress { [weak self] share in Task { @MainActor in
                if case .loading(let now)? = self?.state, share > now { self?.state = .loading(share) }
            } }
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            let (file, response) = try await session.download(from: Self.source, delegate: progress)
            defer { try? FileManager.default.removeItem(at: file) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try await Task.detached(priority: .utility) { try Self.unpack(file) }.value
            state = .ready
        } catch let error as URLError { state = .failed(error.code == .notConnectedToInternet || error.code == .dataNotAllowed ? "It needs Wi-Fi." : "The download didn’t finish.")
        } catch { state = .failed("The download was damaged.") }
    }

    private final class Progress: NSObject, URLSessionDownloadDelegate {
        let tell: (Double) -> Void
        init(_ tell: @escaping (Double) -> Void) { self.tell = tell }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            watch = task.progress.observe(\.completedUnitCount) { [tell] p, _ in tell(min(0.95, Double(p.completedUnitCount) / VoiceStore.size)) }
        }
        private var watch: NSKeyValueObservation?
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }

    private struct Damaged: Error {}
    /// Checks the file against the one that was tested, and only then opens it.
    nonisolated private static func unpack(_ file: URL) throws {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        var hash = SHA256()
        while let part = try reader.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sum else { throw Damaged() }
        try reader.seek(toOffset: 0)

        let files = FileManager.default
        let place = folder.deletingLastPathComponent().appending(path: "voice-new", directoryHint: .isDirectory)
        try? files.removeItem(at: place)
        try files.createDirectory(at: place.appending(path: "test_wavs"), withIntermediateDirectories: true)

        var stream = bz_stream()
        guard BZ2_bzDecompressInit(&stream, 0, 0) == BZ_OK else { throw Damaged() }
        defer { BZ2_bzDecompressEnd(&stream) }
        var tar = Tar(), out: FileHandle?, status = BZ_OK
        var room = [CChar](repeating: 0, count: 1 << 20)
        while status == BZ_OK, var part = try reader.read(upToCount: 1 << 18), !part.isEmpty {
            try part.withUnsafeMutableBytes { bytes in
                stream.next_in = bytes.bindMemory(to: CChar.self).baseAddress
                stream.avail_in = UInt32(bytes.count)
                while status == BZ_OK, stream.avail_in > 0 || stream.avail_out == 0 {
                    let made = room.withUnsafeMutableBufferPointer { space -> Data in
                        stream.next_out = space.baseAddress
                        stream.avail_out = UInt32(space.count)
                        status = BZ2_bzDecompress(&stream)
                        return Data(buffer: UnsafeBufferPointer(start: space.baseAddress, count: space.count - Int(stream.avail_out)))
                    }
                    try tar.take(made, begin: { path in
                        try out?.close()
                        out = nil
                        let target = place.appending(path: path)
                        guard files.createFile(atPath: target.path, contents: nil) else { return false }
                        out = try FileHandle(forWritingTo: target)
                        return true
                    }, write: { try out?.write(contentsOf: $0) })
                }
            }
        }
        try out?.close()
        guard status == BZ_STREAM_END, tar.ended else { throw Damaged() }
        try? files.removeItem(at: folder)
        try files.moveItem(at: place, to: folder)
        var kept = folder, values = URLResourceValues()
        // It can always be downloaded again.
        values.isExcludedFromBackup = true
        try? kept.setResourceValues(values)
    }
}
