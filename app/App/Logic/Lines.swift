import Foundation

/// Cuts what is to be said into pieces that sound right on their own, the
/// first one short, so that the voice begins soon.
enum Lines {
    static func pieces(_ text: String) -> [String] {
        let tidy = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
        var out = [String](), one = ""
        let all = Array(tidy)
        for (i, c) in all.enumerated() {
            one.append(c)
            let next = i + 1 < all.count ? all[i + 1] : " "
            // Not in 3.5, nor after "Ms." or a single letter.
            guard ".!?…".contains(c), next == " ", c != "." || !abbreviated(one) else { continue }
            out.append(one)
            one = ""
        }
        out.append(one)
        let whole = out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
        // A word alone sounds clipped, so it goes with its neighbor.
        var joined = [String]()
        for piece in whole {
            if let last = joined.last, last.count < 14 { joined[joined.count - 1] = last + " " + piece } else { joined.append(piece) }
        }
        return joined
    }
    /// Where a text that is still being written can be cut: behind its last
    /// whole paragraph, or its last whole sentence.
    static func paragraphs(_ text: Substring) -> Substring.Index? {
        cut(text, 80) { all, i in all[i].isNewline }
    }
    static func sentences(_ text: Substring) -> Substring.Index? {
        cut(text, 30) { all, i in
            guard all[i] == " ", i > all.startIndex else { return false }
            let mark = all[all.index(before: i)]
            return ".!?…".contains(mark) && (mark != "." || !abbreviated(String(all[..<i])))
        }
    }
    private static func cut(_ text: Substring, _ least: Int, _ ends: (Substring, Substring.Index) -> Bool) -> Substring.Index? {
        // Something has to follow, or there would be nothing left for the end.
        guard text.count > least, let from = text.index(text.startIndex, offsetBy: least - 1, limitedBy: text.endIndex) else { return nil }
        var i = text.index(before: text.endIndex)
        while i > from {
            i = text.index(before: i)
            if ends(text, i) { return text.index(after: i) }
        }
        return nil
    }
    private static func abbreviated(_ text: String) -> Bool {
        let last = text.dropLast().split(separator: " ").last.map { $0.lowercased() } ?? ""
        return ["ms", "mr", "mrs", "dr", "st", "vs", "etc", "e.g", "i.e", "no", "prof", "p.m", "a.m"].contains(last) && last != "no" || last.count == 1 && last.first!.isLetter && last != "i"
    }
}
