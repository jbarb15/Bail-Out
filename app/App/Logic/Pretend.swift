import Foundation

/// Stands in for Claude until there is a key: the same loop, eyes shut.
/// Opens Notes, makes a note, types a line and asks before deleting it.
final class PretendBrain: Brain {
    private var turns: [[Move]]
    private var count = 0
    init(_ turns: [[Move]]) { self.turns = turns }

    static let line = "Hello from Bail-Out! It opened this note and typed this line by itself."
    static var practice: PretendBrain {
        PretendBrain([
            [.open(app: "Notes")],
            [.press(Chord("cmd+n")!, times: 1, why: "new note", commits: false)],
            [.type(text: line, into: "note", enter: false, commits: false)],
            [.press(Chord("backspace")!, times: line.count, why: "delete the line I typed", commits: true)],
            [.done("That's the practice run, and it works. You can also try: scroll down, or: open Safari.")],
        ])
    }
    func next(_ news: News, step: @escaping (Call) -> Void) async throws -> Reply {
        // About as long as Claude takes.
        try await Task.sleep(for: .seconds(0.8))
        // The owner said no.
        if news.results.contains(where: \.failed) { turns = [[.done("Okay, I left it there. That's the practice run.")]] }
        for move in turns.isEmpty ? [.done("Finished.")] : turns.removeFirst() {
            count += 1
            step(Call(id: "\(count)", name: "practice \(count)", move: .success(move)))
        }
        return Reply(usage: Usage(), model: "practice")
    }
}
