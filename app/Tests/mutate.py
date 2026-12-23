"""Breaks one thing at a time and expects the tests to notice. Run from app/, on a Mac."""
import concurrent.futures, os, shutil, subprocess, sys, tempfile

R, U, C, L, W, E = "Runner", "Rules", "Cutter", "Claude", "Words", "Echo"
BREAKS = [
    (R, "if let front, front == own { return", "if let front, front == own, false { return"),
    (R, "if let front, let before = seen.front, front != before { return", "if let front, let before = seen.front, front != before, false { return"),
    (R, "x: spot.x, y: spot.y) > 34", "x: spot.x, y: spot.y) > 999"),
    (R, "let yes = Words.isYes(said, about: what)", "let yes = true"),
    (R, "        body.halt()\n", ""),
    (R, "guard count <= Self.longest else", "guard true else"),
    (R, "guard purse.allows(", "guard true || purse.allows("),
    (R, "stale = true; await gate.wait() }", "break }"),
    (R, "if move.leaps { skip =", "if false { skip ="),
    (R, "shown.count >= pictures, ", "shown.count >= 1000, "),
    (U, "|| looksLikeCard(text)", ""),
    (U, "return commits || risky(what) ? .confirm(what) : .go", "return risky(what) ? .confirm(what) : .go"),
    (U, "return commits || risky(what) ? .confirm(what) : .go", "return commits ? .confirm(what) : .go"),
    (C, "&& quiet >= (half ? 1.5 : 0.55)", ""),
    (C, "return halted ? nil : .stop", "return nil"),
    (E, "return new.count >= 3 ? new.first : nil", "return nil"),
    (E, "cues.contains(all[$0]) && ", ""),
    (R, "                    await ear?.wait()\n                    guard alive() else { return }\n                    if !extra.isEmpty { skip", "                    guard alive() else { return }\n                    if !extra.isEmpty { skip"),
    (R, "? \"\" : Self.tooSoon)", "? \"\" : \"\")"),
    (R, "        if closing { drop() }\n", ""),
    (R, "return clear ? said : said.map { $0 + Self.tooSoon }", "return said"),
    (R, "mind = claude.fork()", "mind = brain()"),
    (R, "if still, waited >= last.rest ||", "if waited >= last.rest ||"),
    (R, "!mild, !ripe ||", "false, !ripe ||"),
    (R, "phrase.whole || (try? call.move.get())?.mild != true {", "false {"),
    (R, "if drafts >= Self.drafts { await untilOver() }", ""),
    (R, "if opened, !blind, !ending, (try? call.move.get())?.launches != true { skip = skip ?? Self.unseen }", ""),
    (R, "now.thumb.share(launched) < 0.002", "false"),
    (R, "still, waited >= last.rest ||", "still || waited >= last.rest ||"),
    (R, "if done == Words.plain(words) { return }", ""),
    (R, "!chatter, ", ""),
    ("Move", "!commits && times == 1 && Rules.judge(self) == .go && Self.lasting", "Self.lasting"),
    ("Floor", "if loud >= Self.enough, since == nil", "if since == nil"),
    (R, "if blind, skip == Self.unseen { skip = nil }", ""),
    (R, "if found, move.aimed != nil,", "if false, move.aimed != nil,"),
    (R, "if all.count > 1 { throw", "if all.count > 1000 { throw"),
    (R, "await body.front() != own else { throw", "true else { throw"),
    (R, "Rules.judge(tap) == .go, ", ""),
    (R, "        latest = nil\n        let mine", "        let mine"),
    (R, "if calm >= 2,", "if calm >= 0,"),
    (R, "guard moves.count == 1 else { return }", ""),
    (R, "let hard = !extra.isEmpty || results", "let hard = results"),
    (R, "whole: piece + line", "whole: line"),
    (L, "threads, !old.used {", "threads {"),
    (L, "if going { link = nil; continue }", ""),
    (L, "so[\"commits\"] as? Bool == false", "so[\"commits\"] as? Bool != true"),
    (L, "guard Rules.judge(move) == .go else { return nil }", ""),
    (L, "fault == .declined, threads, Level.backed(model) {", "false {"),
    (R, "if agreed.contains(Self.name(what)) { break }", ""),
    (R, "agreed.remove(Self.name(what))", ""),
    (R, "if !obeyed, Rules", "if Rules"),
    (R, "if held == Self.moved,", "if false,"),
    (R, "if now.thumb.still(newest.thumb, at: last.aimed) {", "if false {"),
    (R, "if ending, skip == Self.unseen { skip = nil }", ""),
    (R, "if let bottom, now.thumb.share(bottom) < 0.002 { break }", ""),
    (R, "&& !(next?.paused ?? breath)", ""),
    (U, "guard said.isDisjoint(with: [\"don't\"", "guard said.isDisjoint(with: [\"xx\""),
    ("Thumb", " && (spot.map { change(other, x: $0.x, y: $0.y) } ?? 0) < 0.2", ""),
    ("Finder", "guard let first = all.map(\\.y).min() else { return [] }", "return all; let first = 0.0"),
    ("Finder", "if !whole.isEmpty { return apart(whole) }", ""),
    ("Finder", "all.count <= wanted.count + 4", "all.count <= 1000"),
    ("Instant", "!Cutter.unfinished(words), ", ""),
    ("Purse", "if today != day { day = today; spent = 0 }", "day = today"),
]

part, parts = (int(n) for n in sys.argv[1:3]) if len(sys.argv) > 2 else (0, 1)

def attempt(job):
    number, (name, old, new) = job
    folder = os.path.join(tempfile.mkdtemp(), "app")
    shutil.copytree(".", folder, ignore=shutil.ignore_patterns("Engine", "build", "*.a"))
    path = f"{folder}/App/Logic/{name}.swift"
    text = open(path).read()
    if text.count(old) != 1:
        return number, f"{name}: '{old[:50]}' is there {text.count(old)} times", False
    open(path, "w").write(text.replace(old, new))
    env = dict(os.environ, TMPDIR=folder, PORT=str(8800 + number))
    try:
        run = subprocess.run(["bash", "Tests/run.sh"], cwd=folder, env=env, capture_output=True, text=True, timeout=240)
    except subprocess.TimeoutExpired:
        return number, f"{name}: noticed (hung): {new[:60].strip()}", True
    out = run.stdout + run.stderr
    if "error:" in out:
        return number, f"{name}: doesn't compile: {new[:60]}", False
    first = next((l for l in out.splitlines() if l.startswith("FAILED")), "crashed")
    ok = run.returncode != 0
    return number, f"{name}: {'noticed' if ok else 'FAILED, NOT NOTICED'}: {new[:60].strip() or 'line removed'} | {first[:90]}", ok

with concurrent.futures.ThreadPoolExecutor(3) as pool:
    results = list(pool.map(attempt, list(enumerate(BREAKS))[part::parts]))
for _, line, _ in results: print(line)
print(f"mutations: {sum(ok for *_, ok in results)} of {len(results)} noticed")
sys.exit(0 if all(ok for *_, ok in results) else 1)
