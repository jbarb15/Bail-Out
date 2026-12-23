import Foundation

/// Reads a tar file as it comes in, and hands out what is in each file.
struct Tar {
    struct Damaged: Error {}
    private var rest = Data(), left = 0, padding = 0, writing = false
    private(set) var ended = false

    /// `begin` gets the path without its first folder, and says whether it is wanted.
    mutating func take(_ data: Data, begin: (String) throws -> Bool, write: (Data) throws -> Void) throws {
        rest.append(data)
        while !ended {
            if left > 0 {
                guard !rest.isEmpty else { return }
                let part = rest.prefix(left)
                if writing { try write(Data(part)) }
                left -= part.count
                rest = Data(rest.dropFirst(part.count))
                if left > 0 { return }
            }
            guard rest.count >= padding + 512 else { return }
            let head = [UInt8](rest.dropFirst(padding).prefix(512))
            rest = Data(rest.dropFirst(padding + 512))
            padding = 0
            if head.allSatisfy({ $0 == 0 }) { ended = true; return }
            func text(_ from: Int, _ count: Int) -> String { String(decoding: head[from..<from + count].prefix { $0 != 0 }, as: UTF8.self) }
            func octal(_ from: Int, _ count: Int) -> Int? { Int(text(from, count).trimmingCharacters(in: .whitespaces), radix: 8) }
            let sum = head.enumerated().reduce(0) { $0 + ((148..<156).contains($1.offset) ? 32 : Int($1.element)) }
            guard octal(148, 8) == sum, let size = octal(124, 12), size >= 0 else { throw Damaged() }
            let prefix = text(257, 5) == "ustar" ? text(345, 155) : ""
            let path = ((prefix.isEmpty ? "" : prefix + "/") + text(0, 100)).split(separator: "/").filter { $0 != "." }
            left = size
            padding = (512 - size % 512) % 512
            let file = head[156] == 48 || head[156] == 0
            guard !path.contains("..") else { throw Damaged() }
            writing = file && path.count > 1 ? try begin(path.dropFirst().joined(separator: "/")) : false
        }
    }
}
