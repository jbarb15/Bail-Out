import Foundation

/// While Bail-Out talks, the microphone hears it too. Only one thing the owner
/// says counts then: stop.
enum Echo {
    static func interrupts(_ heard: String, saying line: String) -> Bool {
        let own = Words.pieces(line)
        guard !own.contains(where: { ["stop", "stops", "stopped", "stopping", "top", "tops"].contains($0) }) else { return false }
        return Words.pieces(heard).suffix(3).contains("stop")
    }
}
