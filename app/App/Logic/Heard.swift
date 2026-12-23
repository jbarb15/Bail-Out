import Foundation

/// The words since the last cut. The speech engine sends each stretch of sound
/// several times, better each time, and may reach back to before the cut.
struct Heard {
    struct Piece { let text: String, start: Double?, end: Double? }
    private var cut = 0.0
    private var settled = "", latest = ""

    var words: String { (settled + latest).trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func forget(at now: Double) { cut = now; settled = ""; latest = "" }

    /// `from` and `until` are the stretch, in seconds of sound.
    mutating func take(_ pieces: [Piece], from: Double, until: Double, final: Bool) {
        guard until > cut + 0.05 else { return }
        var kept = ""
        for piece in pieces {
            if let a = piece.start, let b = piece.end { if (a + b) / 2 < cut { continue } }
            // Without a time of its own it goes with its neighbors.
            else if kept.isEmpty, from < cut { continue }
            kept += piece.text
        }
        if final { settled += kept; latest = "" } else { latest = kept }
    }
}
