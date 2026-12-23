import Foundation

/// How a point on the screen, as the person sees it, becomes a point on the
/// touch panel. The panel doesn't turn with the picture, and nobody has written
/// down which way an iPad's panel faces. So the test measures it: it touches one
/// known panel point and looks where that lands.
enum Turn: Int, CaseIterable {
    case none, quarter, half, threeQuarters

    /// Panel point to screen point. All values are 0…1.
    func seen(_ p: CGPoint) -> CGPoint {
        switch self {
        case .none: return p
        case .quarter: return CGPoint(x: 1 - p.y, y: p.x)
        case .half: return CGPoint(x: 1 - p.x, y: 1 - p.y)
        case .threeQuarters: return CGPoint(x: p.y, y: 1 - p.x)
        }
    }
    /// Screen point to panel point.
    func panel(_ p: CGPoint) -> CGPoint {
        switch self {
        case .none: return p
        case .quarter: return Turn.threeQuarters.seen(p)
        case .half: return Turn.half.seen(p)
        case .threeQuarters: return Turn.quarter.seen(p)
        }
    }

    /// Off-centre, and its four possible landings are far apart.
    static let feeler = CGPoint(x: 0.3, y: 0.4)

    static func measured(sent: CGPoint, landed: CGPoint, tolerance: Double = 0.03) -> Turn? {
        allCases.first {
            let p = $0.seen(sent)
            return abs(p.x - landed.x) < tolerance && abs(p.y - landed.y) < tolerance
        }
    }
}
