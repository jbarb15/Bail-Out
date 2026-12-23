import Foundation

/// Notices a voice over Bail-Out's own by loudness alone, long before there
/// are words. Only of use when the iPad takes Bail-Out's own voice out of the sound.
struct Burst {
    /// How loud what is left of Bail-Out's own voice usually is.
    private var leak: Float = 0.005
    private var began = 0.0, loud = 0.0, gap = 0.0, peak: Float = 0
    private(set) var since: Double?

    private static let enough = 0.16

    mutating func take(_ level: Float, seconds: Double, at now: Double, talking: Bool, floor: Float) {
        guard talking else { loud = 0; since = nil; return }
        if level > max(0.014, leak * 3, floor * 4) {
            if loud == 0 { began = now - seconds; peak = 0 }
            loud += seconds
            gap = 0
            peak = max(peak, level)
            if loud >= Self.enough, since == nil { since = began }
        } else {
            gap += seconds
            if gap > 0.12 { loud = 0 }
            leak = level > leak ? leak + (level - leak) * 0.2 : max(leak * 0.998, 0.002)
        }
    }
    /// It wasn't the owner. The same loudness won't count again.
    mutating func wrong() {
        leak = max(leak, min(peak / 2.5, 0.06))
        since = nil
        loud = 0
    }
    /// It has been dealt with.
    mutating func clear() { since = nil; loud = 0 }
}

/// Who may talk. As soon as the owner seems to begin, Bail-Out holds its
/// breath. With words it falls silent, without any it finishes its line.
struct Floor {
    enum Act: Equatable {
        case none
        /// Pause the voice. Words count from this time.
        case hold(from: Double)
        /// It was only a noise.
        case resume
        /// The owner has the floor. The first words heard were still Bail-Out's.
        case yield(skip: Int)
    }
    private var held: Double?

    mutating func tick(at now: Double, line: String?, words: String, burst: Double?, quiet: Double) -> Act {
        guard let line else { held = nil; return .none }
        guard let since = held else {
            if let first = Echo.cutsIn(words, over: line) { return .yield(skip: first) }
            guard let burst else { return .none }
            held = now
            return .hold(from: burst - 0.35)
        }
        if !words.isEmpty {
            if !Echo.only(words, of: line) { held = nil; return .yield(skip: 0) }
            // The owner may well answer in the same words. Then the sound went on
            // after the voice was paused, which its echo doesn't.
            if now - since > 0.9, now - quiet > since + 0.3 { held = nil; return .yield(skip: 0) }
        }
        if now - since > 1.5, quiet > 0.4 || now - since > 3 {
            held = nil
            return .resume
        }
        return .none
    }
}
