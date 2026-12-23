import Foundation

/// Lets a stop void every step that began before it, however many parts the
/// step has and whichever thread it is on.
final class Leash: @unchecked Sendable {
    private let lock = NSLock()
    private var round = 0
    func hold() -> Int { lock.withLock { round } }
    func holds(_ mine: Int) -> Bool { lock.withLock { round == mine } }
    func cut() { lock.withLock { round += 1 } }
}
