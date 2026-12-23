import Foundation

/// The connection to Anthropic. The key is asked for with each request, put in
/// one header, and kept nowhere.
final class Anthropic: NSObject, Post, URLSessionTaskDelegate {
    private let base: URL
    private let key: () -> String?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.waitsForConnectivity = false
        // Between two pieces of an answer. Claude sends something at least every few seconds.
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 120
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    init(base: URL = URL(string: "https://api.anthropic.com")!, key: @escaping () -> String?) {
        self.base = base
        self.key = key
    }
    deinit { session.invalidateAndCancel() }

    private func request(_ path: String) throws -> URLRequest {
        guard let key = key() else { throw BrainFault.key }
        var r = URLRequest(url: base.appending(path: path))
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue(Claude.version, forHTTPHeaderField: "anthropic-version")
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        return r
    }
    func send(_ body: Data, betas: String?) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        var r = try request("v1/messages")
        r.httpMethod = "POST"
        r.httpBody = body
        if let betas { r.setValue(betas, forHTTPHeaderField: "anthropic-beta") }
        let (bytes, response) = try await session.bytes(for: r)
        let lines = AsyncThrowingStream<String, Error> { feed in
            let task = Task {
                do {
                    for try await line in bytes.lines { feed.yield(line) }
                    feed.finish()
                } catch { feed.finish(throwing: error) }
            }
            feed.onTermination = { _ in task.cancel(); bytes.task.cancel() }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, lines)
    }
    /// Asks about the model. Costs nothing, tells whether the key works, and
    /// leaves the connection open for the first request.
    func check(_ model: String) async -> BrainFault? {
        do {
            let (data, response) = try await session.data(for: try request("v1/models/\(model)"))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200 ? nil : Claude.fault(status, String(decoding: data.prefix(4000), as: UTF8.self))
        } catch let fault as BrainFault { return fault } catch { return .offline }
    }
    /// The key goes to Anthropic and nowhere else.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
