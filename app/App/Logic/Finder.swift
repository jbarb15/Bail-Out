import Foundation

/// A line of text on the screen. Places are 0…1 of the picture.
struct Spot: Equatable {
    let text: String
    let x, y, width, height: Double
}

/// Finds a thing on the screen by the words on it, so that a step can be
/// planned for a page nobody has seen yet.
enum Finder {
    /// The best fits. More than one means that the words don't tell them apart.
    static func match(_ words: String, _ lines: [Spot]) -> [Spot] {
        let wanted = Words.pieces(words)
        guard !wanted.isEmpty else { return [] }
        let name = wanted.joined(separator: " ")
        let whole = lines.filter { Words.plain($0.text) == name }
        if !whole.isEmpty { return apart(whole) }
        let parts = lines.compactMap { part(wanted, $0) }
        if !parts.isEmpty { return apart(parts) }
        guard name.count >= 6 else { return [] }
        return apart(lines.filter { distance(Array(Words.plain($0.text)), Array(name)) <= (name.count >= 12 ? 2 : 1) })
    }
    /// The words inside a slightly longer line, and about where they are in it.
    private static func part(_ wanted: [String], _ line: Spot) -> Spot? {
        let all = Words.pieces(line.text)
        guard all.count > wanted.count, all.count <= wanted.count + 4,
              (0...(all.count - wanted.count)).contains(where: { Array(all[$0..<($0 + wanted.count)]) == wanted }),
              let from = line.text.range(of: wanted[0], options: .caseInsensitive)?.lowerBound,
              let to = line.text.range(of: wanted.last!, options: .caseInsensitive, range: from..<line.text.endIndex)?.upperBound else { return nil }
        let count = Double(line.text.count), start = Double(line.text.distance(from: line.text.startIndex, to: from)) / count
        // The whole line, because its other words can matter, as in “Delete page”.
        return Spot(text: line.text, x: line.x + line.width * start, y: line.y, width: line.width * Double(line.text.distance(from: from, to: to)) / count, height: line.height)
    }
    private static func apart(_ all: [Spot]) -> [Spot] {
        all.reduce(into: []) { out, s in if !out.contains(where: { abs($0.x - s.x) < 0.01 && abs($0.y - s.y) < 0.01 }) { out.append(s) } }
    }
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        guard abs(a.count - b.count) <= 2 else { return 9 }
        var row = Array(0...b.count)
        for i in 0..<a.count {
            var last = row[0]
            row[0] = i + 1
            for j in 0..<b.count {
                let here = min(row[j + 1] + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1))
                last = row[j + 1]
                row[j + 1] = here
            }
        }
        return row[b.count]
    }
}
