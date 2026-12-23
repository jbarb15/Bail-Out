import Foundation

/// Finds where a request ends. The speech engine gives the words so far again
/// and again. Times are seconds of any steady clock.
struct Cutter {
    enum Cut: Equatable {
        /// Probably over. Claude can start thinking, but nothing is touched yet.
        case maybe(String)
        /// Over.
        case sure(String)
        /// Said on its own, so there is nothing to wait for.
        case stop
    }
    private var text = ""
    private var plain = ""
    private var changed = 0.0
    private var guessed = ""
    private var halted = false

    /// The owner is in the middle of something.
    var open: Bool { !plain.isEmpty }
    var words: String { text }

    mutating func update(_ next: String, at now: Double) -> Cut? {
        text = next.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = Words.plain(text)
        // A full stop added later isn't a new word.
        guard bare != plain else { return nil }
        plain = bare
        changed = now
        if Words.isStop(text) {
            defer { halted = true }
            return halted ? nil : .stop
        }
        halted = false
        return nil
    }
    /// `quiet` is how long the microphone has heard nothing loud.
    mutating func tick(at now: Double, quiet: Double) -> Cut? {
        guard !plain.isEmpty else { return nil }
        let still = now - changed
        if halted {
            // The stop itself has been obeyed. More words may still follow it.
            if still >= 1.0 { clear() }
            return nil
        }
        let half = Self.unfinished(plain)
        // Music or a fan never gets quiet, so the words alone count after a while.
        if still >= (half ? 1.5 : 0.45) && quiet >= (half ? 1.5 : 0.55) || still >= (half ? 2.6 : 1.5) {
            defer { clear() }
            return .sure(text)
        }
        // Where it never gets quiet, no new word for a moment is enough to begin thinking.
        if !half, still >= 0.2 && quiet >= 0.25 || still >= 0.6 && !half, guessed != plain {
            guessed = plain
            return .maybe(text)
        }
        return nil
    }
    mutating func clear() { self = Cutter() }

    /// Nobody ends a request with one of these.
    static func unfinished(_ plain: String) -> Bool {
        guard let last = plain.split(separator: " ").last else { return false }
        return ["and", "then", "to", "the", "a", "an", "um", "uh", "so", "with", "for", "of", "or", "but", "my", "about", "called", "say", "saying", "write", "type", "open", "because", "like", "into", "from", "is", "bail"].contains(String(last))
    }
}
