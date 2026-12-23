import Foundation

/// How a text gets into a field, and which names an app may go by.
enum Typing {
    enum Way: Equatable { case keys(String), clipboard(String) }
    /// Keys are certain to arrive, but take 11 ms each, and iPadOS may correct
    /// what they spell. The clipboard is exact and takes no time.
    static let most = 160

    static func way(_ text: String, again: Bool = false) -> Way {
        let plain = text.replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2018}", with: "'").replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\r\n", with: "\n")
        let typable = plain.unicodeScalars.allSatisfy { $0 == "\n" || (32...126).contains($0.value) }
        return typable && (plain.count <= most || again && plain.count <= 2000) ? .keys(plain) : .clipboard(text)
    }
    static func names(_ said: String) -> [String] {
        let name = said.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var all = [name]
        for maker in ["microsoft ", "google ", "apple ", "the ", "ms "] where name.lowercased().hasPrefix(maker) { all.append(String(name.dropFirst(maker.count))) }
        if name.lowercased().hasSuffix(" app") { all.append(String(name.dropLast(4))) }
        all += all.map { $0.replacingOccurrences(of: " ", with: "") }
        all += ["Google ", "Microsoft "].map { $0 + name }
        var seen = Set<String>()
        return all.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    /// The finger's way over the screen, as the owner sees it. It starts and
    /// ends well inside, because the edges belong to iPadOS.
    static func path(_ way: Heading, share: Double, x: Double, y: Double) -> (CGPoint, CGPoint) {
        func inside(_ v: Double) -> Double { min(max(v, 0.14), 0.86) }
        let along = way == .down || way == .up ? y : x
        let middle = min(max(along, 0.14 + share / 2), 0.86 - share / 2)
        let a = inside(middle + share / 2), b = inside(middle - share / 2)
        switch way {
        case .down: return (CGPoint(x: inside(x), y: a), CGPoint(x: inside(x), y: b))
        case .up: return (CGPoint(x: inside(x), y: b), CGPoint(x: inside(x), y: a))
        case .right: return (CGPoint(x: a, y: inside(y)), CGPoint(x: b, y: inside(y)))
        case .left: return (CGPoint(x: b, y: inside(y)), CGPoint(x: a, y: inside(y)))
        }
    }
}
