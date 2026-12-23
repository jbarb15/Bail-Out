import Foundation

/// How a point on the screen, as the person sees it, becomes a point on the
/// touch panel. The panel doesn't turn with the picture, and nobody has written
/// down which way an iPad's panel faces. So the test measures it: it touches one
/// known panel point and looks where that lands.
enum PanelTurn: Int, CaseIterable {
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
        case .quarter: return PanelTurn.threeQuarters.seen(p)
        case .half: return PanelTurn.half.seen(p)
        case .threeQuarters: return PanelTurn.quarter.seen(p)
        }
    }

    /// Off-centre, and its four possible landings are far apart.
    static let feeler = CGPoint(x: 0.3, y: 0.4)

    static func measured(sent: CGPoint, landed: CGPoint, tolerance: Double = 0.03) -> PanelTurn? {
        allCases.first {
            let p = $0.seen(sent)
            return abs(p.x - landed.x) < tolerance && abs(p.y - landed.y) < tolerance
        }
    }
}

extension PanelTurn {
    /// From the way iPadOS says its picture is turned: 1 upright, 2 upside down,
    /// 3 and 4 on its side. Only 3 has been measured. The others follow from it.
    init?(way: UInt8) {
        switch way {
        case 1: self = .none
        case 2: self = .half
        case 3: self = .threeQuarters
        case 4: self = .quarter
        default: return nil
        }
    }
}

extension PanelTurn {
    func turned(_ quarters: Int) -> PanelTurn { PanelTurn(rawValue: ((rawValue + quarters) % 4 + 4) % 4)! }
}
