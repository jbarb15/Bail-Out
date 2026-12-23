// Run with: swiftc App/Mapping.swift Tests/main.swift -o /tmp/m && /tmp/m
import Foundation
for turn in Turn.allCases {
    let landed = turn.seen(Turn.feeler)
    precondition(Turn.measured(sent: Turn.feeler, landed: landed) == turn)
    for p in [CGPoint(x: 0.72, y: 0.62), CGPoint(x: 0.1, y: 0.9)] {
        let back = turn.seen(turn.panel(p))
        precondition(abs(back.x - p.x) < 1e-9 && abs(back.y - p.y) < 1e-9)
    }
}
precondition(Turn.measured(sent: Turn.feeler, landed: CGPoint(x: 0.5, y: 0.5)) == nil)
print("mapping ok")
