import Foundation

/// The screen as a small gray grid, to see whether it changed.
struct Thumb: Equatable {
    static let across = 96, down = 68
    let cells: [UInt8]
    init(cells: [UInt8]) { self.cells = cells }

    /// How different the surroundings of one spot are, from 0 to 255.
    func change(_ other: Thumb, x: Double, y: Double) -> Double {
        guard cells.count == other.cells.count, cells.count == Self.across * Self.down else { return 255 }
        let cx = Int(x * Double(Self.across)), cy = Int(y * Double(Self.down))
        var sum = 0, count = 0
        for row in max(0, cy - 2)...min(Self.down - 1, max(0, cy + 2)) {
            for col in max(0, cx - 3)...min(Self.across - 1, max(0, cx + 3)) {
                sum += abs(Int(cells[row * Self.across + col]) - Int(other.cells[row * Self.across + col]))
                count += 1
            }
        }
        return count == 0 ? 255 : Double(sum) / Double(count)
    }
    /// Nothing happened, not even something as small as a tick where the finger was.
    func still(_ other: Thumb, at spot: (x: Double, y: Double)?) -> Bool {
        share(other) < 0.001 && (spot.map { change(other, x: $0.x, y: $0.y) } ?? 0) < 0.2
    }
    /// The share of the screen that looks different. The status bar with its
    /// clock and microphone dot doesn't count.
    func share(_ other: Thumb) -> Double {
        guard cells.count == other.cells.count, cells.count > Self.across * 3 else { return 1 }
        var differ = 0
        for i in (Self.across * 3)..<cells.count where abs(Int(cells[i]) - Int(other.cells[i])) > 14 { differ += 1 }
        return Double(differ) / Double(cells.count - Self.across * 3)
    }
}
