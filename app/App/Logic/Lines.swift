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
    private static func abbreviated(_ text: String) -> Bool {
        let last = text.dropLast().split(separator: " ").last.map { $0.lowercased() } ?? ""
        return ["ms", "mr", "mrs", "dr", "st", "vs", "etc", "e.g", "i.e", "no", "prof", "p.m", "a.m"].contains(last) && last != "no" || last.count == 1 && last.first!.isLetter && last != "i"
    }
}
