import Foundation

struct Picture {
    let jpeg: Data
    let width: Int
    let height: Int
    let thumb: Thumb
    /// The app in front, when Bail-Out opened it itself.
    var app: String?
    /// As the iPad gave it, at full size. For a closer look.
    var full: Data?
    /// The process in front when it was taken.
    var front: Int32?
}

/// One step Claude asked for.
struct Call {
    let id: String
    let name: String
    let move: Result<Move, Tools.Refused>
}
struct Outcome {
    let id: String; let text: String; let failed: Bool
    /// A closer look at a part of the screen.
    var closer: Data?
}
/// What Claude is told next.
struct News {
    /// Opens a conversation. Nil in the middle of one.
    var opening: String?
    var results = [Outcome]()
    /// The owner's words since the last picture.
    var words = [String]()
    var picture: Picture
}
struct Reply {
    let usage: Usage
    let model: String
    /// Another model took over. Its notes can't be mixed with the first one's.
    var turned = false
    /// Every step of the answer. Each needs a result before Claude can go on.
    var calls = [String]()
}
enum BrainFault: Error, Equatable {
    case key, credit, spendCap, model, busy, offline, declined, muddled(String)
    /// Said once, out loud.
    var spoken: String {
        switch self {
        case .key: return "Claude didn't accept the key. Check it in Settings."
        case .credit: return "Your Claude credit is used up."
        case .spendCap: return "Your Claude account reached its spending limit."
        case .model: return "Your Claude account can't use this model."
        case .busy: return "Claude is busy. Try again in a moment."
        case .offline: return "I can't reach Claude. Check the internet connection."
        case .declined: return "Claude won't help with that one."
        case .muddled: return "Something went wrong. Please ask again."
        }
    }
}

/// Decides the next steps. Steps are handed over one by one, as soon as each is
/// known. Throws CancellationError when cancelled.
protocol Brain: AnyObject {
    func next(_ news: News, step: @escaping (Call) -> Void) async throws -> Reply
    /// A copy that goes on from here, while this one stays as it is.
    func fork() -> Brain
}

/// The way to Anthropic. Adds the key. The rest of the app never sees it.
protocol Post {
    func send(_ body: Data, betas: String?) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>)
}

/// One conversation. What was sent stays as it was, because Claude's own notes
/// are only good for the exact conversation they were written in.
final class Claude: Brain {
    static let version = "2026-10-21"
    /// Tokens an answer may have, with Claude's own notes.
    static let longest = 8192
    /// More than nearly any answer has.
    static let lengthy = 2500

    private let model: String
    private let post: Post
    private let pause: (Double) async throws -> Void
    /// Finished messages, as the text that was sent.
    private var history = [String]()

    init(model: String, post: Post, pause: @escaping (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.model = model
        self.post = post
        self.pause = pause
    }

    func fork() -> Brain {
        let copy = Claude(model: model, post: post, pause: pause)
        copy.history = history
        return copy
    }
    func next(_ news: News, step: @escaping (Call) -> Void) async throws -> Reply {
        let said = Self.message(news)
        let body = body(history + [said])
        var tries = 0
        while true {
            var given = 0
            do {
                let answer = try await listen(body, news.picture) { given += 1; step($0) }
                history += [said, answer.message]
                return answer.reply
            } catch let fault as BrainFault {
                tries += 1
                // Only what is likely to pass, and never after a step was handed over.
                guard given == 0, tries < 3, fault == .busy || fault == .offline && tries < 2 else { throw fault }
                try await pause(tries == 1 ? 0.6 : 2)
            }
        }
    }

    // MARK: Asking

    private func body(_ messages: [String]) -> Data {
        var s = "{\"model\":\(JSON.quoted(model)),\"max_tokens\":\(Self.longest),\"stream\":true,\"cache_control\":{\"type\":\"ephemeral\"},"
        s += "\"output_config\":{\"effort\":\"\(Level.effort(model))\"},"
        if Level.backed(model) { s += "\"fallbacks\":\"default\"," }
        s += "\"system\":\(JSON.quoted(Prompt.system)),\"tools\":\(Tools.json),\"messages\":["
        s += messages.joined(separator: ",") + "]}"
        return Data(s.utf8)
    }
    private static func message(_ news: News) -> String {
        func text(_ s: String) -> String { "{\"type\":\"text\",\"text\":\(JSON.quoted(s))}" }
        func image(_ jpeg: Data) -> String {
            "{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":\"image/jpeg\",\"data\":\"\(jpeg.base64EncodedString())\"},\"transformations\":{\"oversized_image\":\"error\"}}"
        }
        var parts = news.results.map { r in
            let content = r.closer.map { "[\(text(r.text)),\(image($0))]" } ?? JSON.quoted(r.text)
            return "{\"type\":\"tool_result\",\"tool_use_id\":\(JSON.quoted(r.id)),\"content\":\(content)\(r.failed ? ",\"is_error\":true" : "")}"
        }
        if let opening = news.opening { parts.append(text(opening)) }
        if !news.words.isEmpty { parts.append(text("The owner says: " + news.words.joined(separator: " "))) }
        let p = news.picture
        if news.opening == nil { parts.append(text(Prompt.size(p))) }
        parts.append(image(p.jpeg))
        return "{\"role\":\"user\",\"content\":[" + parts.joined(separator: ",") + "]}"
    }
    /// Never too low: a picture costs a token for each 28 by 28 pixels.
    static func estimate(pictures: [(Int, Int)], words: Int) -> Int {
        4_500 + words / 2 + pictures.reduce(0) { $0 + (($1.0 + 27) / 28) * (($1.1 + 27) / 28) }
    }

    // MARK: Listening

    /// One block of the answer while it arrives.
    private struct Block {
        var head: [String: Any]
        var text = "", thinking = "", signature = "", input = ""
        var type: String { head["type"] as? String ?? "" }

        /// The same block, to send back. The input keeps Claude's own spelling.
        func back(valid: Bool) -> String {
            var h = head
            if type == "text" { h["text"] = (head["text"] as? String ?? "") + text }
            if type == "thinking" {
                h["thinking"] = (head["thinking"] as? String ?? "") + thinking
                h["signature"] = (head["signature"] as? String ?? "") + signature
            }
            h["input"] = nil
            var s = String(decoding: (try? JSONSerialization.data(withJSONObject: h, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8), as: UTF8.self)
            if type == "tool_use" { s.removeLast(); s += ",\"input\":\(valid && !input.isEmpty ? input : "{}")}" }
            return s
        }
    }

    private func listen(_ body: Data, _ picture: Picture, step: (Call) -> Void) async throws -> (message: String, reply: Reply) {
        var blocks = [Int: Block]()
        var done = [(Int, String)]()
        var usage = Usage(), served = model, stop = "", steps = 0, said = "", ended = false, turned = false, calls = [String]()
        do {
            let answer = try await post.send(body, betas: Level.backed(model) ? "server-side-fallback-2026-07-01" : nil)
            guard answer.status == 200 else {
                var text = ""
                for try await line in answer.lines where text.count < 4000 { text += line }
                throw Self.fault(answer.status, text)
            }
            for try await line in answer.lines {
                guard line.hasPrefix("data:"), let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
                      let type = event["type"] as? String else { continue }
                let index = event["index"] as? Int ?? -1
                switch type {
                case "message_start":
                    let message = event["message"] as? [String: Any]
                    served = message?["model"] as? String ?? served
                    Self.read(message?["usage"], into: &usage)
                case "content_block_start":
                    let head = event["content_block"] as? [String: Any] ?? [:]
                    blocks[index] = Block(head: head)
                    if head["type"] as? String == "fallback" { turned = true }
                case "content_block_delta":
                    guard let delta = event["delta"] as? [String: Any] else { continue }
                    blocks[index]?.text += delta["text"] as? String ?? ""
                    blocks[index]?.thinking += delta["thinking"] as? String ?? ""
                    blocks[index]?.signature += delta["signature"] as? String ?? ""
                    blocks[index]?.input += delta["partial_json"] as? String ?? ""
                case "content_block_stop":
                    guard let block = blocks[index] else { continue }
                    var valid = true
                    if block.type == "tool_use" {
                        let id = block.head["id"] as? String ?? "", name = block.head["name"] as? String ?? ""
                        let input = block.input.isEmpty ? [:] : (try? JSONSerialization.jsonObject(with: Data(block.input.utf8))) as? [String: Any]
                        valid = input != nil
                        try Task.checkCancellation()
                        steps += 1
                        calls.append(id)
                        step(Call(id: id, name: name, move: input.map { Tools.read(name, $0, width: picture.width, height: picture.height) }
                                  ?? .failure(.init(why: "The input wasn't valid JSON: \(block.input.prefix(300))"))))
                    } else if block.type == "text" { said += block.text }
                    // Anthropic refuses an empty text sent back.
                    if block.type != "text" || !block.text.isEmpty { done.append((index, block.back(valid: valid))) }
                case "message_delta":
                    stop = (event["delta"] as? [String: Any])?["stop_reason"] as? String ?? stop
                    Self.read(event["usage"], into: &usage)
                case "message_stop": ended = true
                case "error":
                    let kind = (event["error"] as? [String: Any])?["type"] as? String ?? ""
                    throw ["overloaded_error", "api_error", "rate_limit_error", "timeout_error"].contains(kind) ? BrainFault.busy : .muddled(kind)
                default: break
                }
            }
        } catch let fault as BrainFault { throw fault
        } catch is CancellationError { throw CancellationError()
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw BrainFault.offline
        }
        try Task.checkCancellation()
        guard ended else { throw BrainFault.offline }
        switch stop {
        case "refusal": throw BrainFault.declined
        case "tool_use" where steps > 0: break
        case "end_turn" where steps == 0 && !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            // It just talked. That is an answer too.
            step(Call(id: "", name: "done", move: .success(.done(String(said.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))))))
        default: throw BrainFault.muddled("stopped by \(stop.isEmpty ? "nothing" : stop)")
        }
        let content = done.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: ",")
        return ("{\"role\":\"assistant\",\"content\":[\(content)]}", Reply(usage: usage, model: served, turned: turned, calls: calls))
    }
    /// Later counts replace earlier ones: they are totals.
    private static func read(_ any: Any?, into usage: inout Usage) {
        guard let u = any as? [String: Any] else { return }
        if let n = u["input_tokens"] as? Int { usage.input = n }
        if let n = u["cache_creation_input_tokens"] as? Int { usage.cacheWrite = n }
        if let n = u["cache_read_input_tokens"] as? Int { usage.cacheRead = n }
        if let n = u["output_tokens"] as? Int { usage.output = n }
    }
    static func fault(_ status: Int, _ body: String) -> BrainFault {
        let error = ((try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any])?["error"] as? [String: Any]
        let kind = error?["type"] as? String ?? "", message = error?["message"] as? String ?? ""
        if (error?["details"] as? [String: Any])?["error_code"] as? String == "enforced_spend_limit_reached" { return .spendCap }
        switch status {
        case 401, 403: return .key
        case 402: return .credit
        case 400 where kind == "billing_error" || message.contains("credit balance"): return .credit
        case 404: return .model
        case 408, 429, 500...599: return .busy
        default: return .muddled("\(status) \(kind): \(message.prefix(200))")
        }
    }
}
