import Foundation

/// Stands in for Claude until there is a key: the same loop, eyes shut.
/// Opens Notes, makes a note, types a line and asks before deleting it.
final class PretendBrain: Brain {
    private var turns: [[Move]]
    private var count = 0
    init(_ turns: [[Move]]) { self.turns = turns }
    func fork() -> Brain { self }
    let usage: Usage? = nil

    static let line = "Hello from Bail-Out! It typed this line all by itself."
    static var practice: PretendBrain {
        PretendBrain([
            [.open(app: "Notes")],
            [.press(Chord("cmd+n")!, times: 1, why: "new note", commits: false)],
            [.type(text: line, into: "note", enter: false, commits: false)],
            [.press(Chord("backspace")!, times: line.count, why: "delete the line I typed", commits: true)],
            [.done("And that's it, everything works! You can also try saying, scroll down, or, open Safari.")],
        ])
    }
    func next(_ news: News, step: @escaping (Call) -> Void) async throws -> Reply {
        // The owner said no.
        if news.results.contains(where: \.failed) { turns = [[.done("Okay, I left it there. That's it, everything works!")]] }
        for move in turns.isEmpty ? [.done("Finished.")] : turns.removeFirst() {
            count += 1
            step(Call(id: "\(count)", name: "practice \(count)", move: .success(move)))
        }
        // It names no calls, so nothing is kept for the next request.
        return Reply(usage: Usage(), model: "practice")
    }
}
