// Run with: swiftc App/Mapping.swift App/Words.swift Tests/main.swift -o /tmp/m && /tmp/m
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
for heard in ["What is 12 times 12", "twelve times twelve", "12 × 12", "12x12", "Twelve times 12."] { precondition(Words.isTwelveTimesTwelve(heard), heard) }
for heard in ["", "12", "112 times 1", "twelve"] { precondition(!Words.isTwelveTimesTwelve(heard), heard) }
precondition(Words.isStop("Okay, STOP!") && !Words.isStop("nonstop") && !Words.isStop(""))
precondition(Words.same("it’s\n", "it's") && !Words.same("its", "it's"))
print("mapping ok")
