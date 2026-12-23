import AVFoundation
import UIKit

/// Everything between Start and End: listens, and hands requests to the loop.
@MainActor final class Pilot: ObservableObject {
    enum Stage: Equatable { case off, starting(String), on }

    @Published private(set) var stage = Stage.off
    @Published private(set) var state = Runner.State.idle
    /// The last thing heard. On the screen only.
    @Published private(set) var heard = ""
    @Published private(set) var problem: String?
    @Published private(set) var purse: Purse
    @Published private(set) var hasKey = KeyStore.present
    @Published private(set) var log = [String]()
    /// Covers the screen while a tap is measured.
    @Published private(set) var measuring = false
    /// What it is after, during a longer job.
    @Published private(set) var goal: String?
    @Published var level: Level { didSet { memory.set(level.rawValue, forKey: "level") } }
    @Published var speaker: String { didSet { memory.set(speaker, forKey: "voice") } }
    /// Whether iPadOS is asked to share the screen at Start.
    @Published var watches: Bool { didSet { memory.set(watches, forKey: "watches") } }
    /// What the owner asked it to remember. Shown in Settings.
    @Published private(set) var facts: [String] { didSet { memory.set(facts, forKey: "facts") } }
    let voices = VoiceStore()

    let session = Session()
    private let memory = UserDefaults.standard
    private var ears: Ears?
    private var voice: Voice?
    private var runner: Runner?
    private var body: IPadBody?
    private var listening: Task<Void, Never>?
    private var landing: CheckedContinuation<CGPoint?, Never>?
    private var began = Date()
    private var lastWord = Date()
    /// Kept between sessions, because it takes a moment to load.
    private var tongue: (name: String, tongue: Tongue)?
    /// Raised at each Start and End.
    private var round = 0

    init() {
        level = Level(rawValue: memory.string(forKey: "level") ?? "") ?? .smart
        speaker = memory.string(forKey: "voice") ?? VoiceStore.voices[0].0
        watches = memory.object(forKey: "watches") as? Bool ?? true
        facts = memory.stringArray(forKey: "facts") ?? []
        purse = Purse(limit: memory.object(forKey: "limit") as? Double ?? 0.5, spent: memory.double(forKey: "spent"), day: memory.string(forKey: "day") ?? "")
        purse.turn(to: Purse.today())
        session.onNote = { [weak self] in self?.note($0) }
        session.busyElsewhere = { [weak self] in self?.stage != .off }
        #if DEBUG
        pose(ProcessInfo.processInfo.environment["BAIL_LOOK"] ?? "")
        #endif
    }
    #if DEBUG
    /// Shows one state of the screen, for pictures of it.
    private func pose(_ look: String) {
        guard !look.isEmpty else { return }
        session.pose(paired: look != "setup")
        switch look {
        case "live": stage = .on; heard = "Find a pasta recipe and put it in my notes"; state = .working("Typing"); goal = "A short pasta recipe in Notes"; hasKey = true
        case "asking": stage = .on; heard = "Send it to Sam"; state = .asking("Should I tap “Send” now?")
        case "trouble": problem = FlightFault.noLanding.message
        case "settings": facts = ["They like dark mode.", "Their shopping list is in Reminders."]; hasKey = true
        case "voice": Task { await sayAloud() }
        default: break
        }
    }
    /// Gets the voice and writes what it says into a file, so that it can be checked.
    private func sayAloud() async {
        let place = URL.documentsDirectory
        var lines = [String]()
        await voices.load(anyNetwork: true)
        while case .loading = voices.state { try? await Task.sleep(for: .seconds(0.2)) }
        lines.append("files: \(voices.state)")
        for (name, _) in VoiceStore.voices {
            let began = Date()
            guard let tongue = await Task.detached(operation: { Tongue(VoiceStore.folder, voice: name) }).value else { lines.append("\(name): no voice"); continue }
            lines.append(String(format: "\(name): loaded in %.1f s", Date().timeIntervalSince(began)))
            var all = [Float]()
            for piece in Lines.pieces("Okay, the recipe is in your notes. I left out the long introduction, since you only wanted the steps. Want me to make a shopping list?") {
                let start = Date(), from = all.count
                var first: Double?
                await tongue.speak(piece) { part in
                    first = first ?? Date().timeIntervalSince(start)
                    all += part
                    return true
                }
                lines.append(String(format: "  %.1f s of sound in %.1f s, the first after %.1f s", Double(all.count - from) / Tongue.rate, Date().timeIntervalSince(start), first ?? -1))
            }
            try? Wave.file(all.map { Int16(max(-1, min(1, $0)) * 32_000) }, rate: UInt32(Tongue.rate)).write(to: place.appending(path: "voice-\(name).wav"))
        }
        try? lines.joined(separator: "\n").write(to: place.appending(path: "voice.txt"), atomically: true, encoding: .utf8)
    }
    #endif

    // MARK: What it remembers

    private func learn(_ fact: String) {
        guard !facts.contains(fact) else { return }
        facts = (facts + [fact]).suffix(50)
        note("something to remember")
    }
    func forgetFacts(at places: IndexSet) { facts = facts.enumerated().filter { !places.contains($0.offset) }.map(\.element) }

    // MARK: Settings

    func setLimit(_ dollars: Double) {
        purse.limit = dollars
        memory.set(dollars, forKey: "limit")
        runner?.setLimit(dollars)
    }
    /// Nil when the key is saved and Anthropic accepts it.
    func setKey(_ text: String) async -> String? {
        guard KeyStore.save(text) else { return "That isn't a Claude key. It begins with sk-ant- and is about 100 characters long." }
        hasKey = true
        // Nothing else on this iPad needs it.
        UIPasteboard.general.items = []
        return await Anthropic { KeyStore.read() }.check(level.model).map { $0 == .offline ? "Saved. It couldn't be checked, because Claude can't be reached right now." : $0.spoken }
    }
    func removeKey() { KeyStore.clear(); hasKey = false }

    private func saw(_ next: Purse) {
        purse = next
        memory.set(next.spent, forKey: "spent")
        memory.set(next.day, forKey: "day")
    }

    // MARK: The report

    private func note(_ line: String) {
        // Keeps how it began and what came last.
        if log.count >= 600 { log.remove(at: 60) }
        log.append(String(format: "%6.1f  ", Date().timeIntervalSince(began)) + line)
    }
    var report: String {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return (["Bail-Out report. It has times and faults, but nothing you said or typed.",
                 "\(model), iPadOS \(UIDevice.current.systemVersion), build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"), \(hasKey ? level.name : "practice")"] + log).joined(separator: "\n")
    }

    // MARK: Start and End

    func start(installingImage: Bool = false) {
        guard stage == .off, !session.busy else { return }
        round += 1
        let mine = round
        problem = nil
        heard = ""
        began = Date()
        log = []
        purse.turn(to: Purse.today())
        stage = .starting("Getting ready…")
        Task {
            do { try await begin(mine, installingImage) } catch {
                guard round == mine else { return }
                let fault = (error as? FlightFault) ?? (error is Ears.Problem ? Self.fault(error as! Ears.Problem) : .support("\(error)"))
                note("STOPPED: \(fault)")
                await end(fault.message)
            }
        }
    }
    private static func fault(_ p: Ears.Problem) -> FlightFault { p == .noEngine ? .noSpeech : .microphone }

    private func begin(_ mine: Int, _ installing: Bool) async throws {
        note("sound: \(Awake.start(microphone: true) ? "ok" : "FAILED")")
        let key = hasKey, model = level.model
        let post = Anthropic { KeyStore.read() }
        async let trouble: BrainFault? = key ? post.check(model) : nil

        // The microphone has to come on while Bail-Out is still in front.
        stage = .starting("Getting the microphone ready…")
        let ears = Ears()
        ears.onNote = { [weak self] in self?.note($0) }
        self.ears = ears
        do { try await ears.start() } catch let problem as Ears.Problem { throw problem } catch {
            note("speech engine: \(Transcript.short(error))")
            throw FlightFault.noSpeech
        }
        guard round == mine else { return }
        async let mouth = loadTongue()

        stage = .starting("Connecting to the iPad…")
        guard let hands = try await session.connect(installingImage: installing) else {
            if round == mine { await end(nil) }
            return
        }
        guard round == mine else { return await hands.close() }
        let body = IPadBody(hands) { [session] in try await session.reconnect() }
        body.onNote = { [weak self] in self?.note($0) }
        self.body = body
        try await measure(hands, body)
        guard round == mine else { return }
        if watches {
            stage = .starting("iPadOS asks if Bail-Out may see the screen. Share the entire screen, or cancel to go without.")
            body.view.onNote = { [weak self] in self?.note($0) }
            // A screenshot tells whether what comes in is right, and which way up it is.
            if await body.view.start(), round == mine { _ = try? await body.picture() }
            guard round == mine else { return body.view.stop() }
            stage = .starting("Nearly there…")
        }
        async let warm = hands.warm()
        async let names = hands.loadNames()
        note("touch and keys ready: \(await warm), app names ready: \(await names)")
        if let trouble = await trouble { throw FlightFault.brain(trouble) }
        guard round == mine else { return }

        let voice = Voice(ears: ears, tongue: await mouth)
        voice.onNote = { [weak self] in self?.note($0) }
        guard round == mine else { return }
        self.voice = voice
        var practiced = false
        let runner = Runner(model: model, brain: {
            if key { return Claude(model: model, post: post) }
            defer { practiced = true }
            return practiced ? PretendBrain([[.done("That needs your Claude key. Without it, I can open apps and scroll.")]]) : PretendBrain.practice
        }, body: body, speaker: voice, purse: purse, own: getpid())
        runner.onState = { [weak self] in self?.state = $0 }
        runner.onPurse = { [weak self] in self?.saw($0) }
        runner.onNote = { [weak self] in self?.note($0) }
        runner.onPlan = { [weak self] in self?.goal = $0 }
        runner.onFact = { [weak self] in self?.learn($0) }
        runner.facts = { [weak self] in self?.facts ?? [] }
        if key { runner.warmth = { await Claude(model: model, post: post).warm() } }
        self.runner = runner
        runner.warm()
        stage = .on
        lastWord = Date()
        note("ready")
        listening = Task { await listen(mine, ears, voice, runner) }
        if key { await voice.say(["Hey, I'm here. What are we doing?", "Hi! What do you need?", "Okay, I'm listening."].randomElement()!) } else {
            await voice.say("Hi! This is just a practice run, so I'm not thinking yet. I'll open Notes, write a line, and then ask you something.")
            if round == mine { runner.heard("practice run") }
        }
    }

    /// The neural voice, if its files are there. Otherwise Apple's.
    private func loadTongue() async -> Tongue? {
        guard voices.state == .ready else { note("voice: Apple's"); return nil }
        if let tongue, tongue.name == speaker { return tongue.tongue }
        let name = speaker
        tongue = nil
        let next = await Task.detached(priority: .userInitiated) { () -> Tongue? in
            let tongue = Tongue(VoiceStore.folder, voice: name)
            // The first words take longest, so they are said to nobody.
            await tongue?.speak("Okay.") { _ in true }
            return tongue
        }.value
        note("voice: \(next == nil ? "couldn't be loaded" : name)")
        tongue = next.map { (name, $0) }
        return next
    }

    /// Ends the session. Safe to call at any time.
    func end(_ why: String? = nil, saying line: String? = nil) async {
        guard stage != .off else { return }
        round += 1
        let mine = round
        listening?.cancel()
        listening = nil
        runner?.end()
        runner = nil
        landed(nil)
        measuring = false
        voice?.held = false
        if let line { await voice?.say(line) }
        guard round == mine else { return }
        problem = why
        await ears?.stop()
        ears = nil
        voice = nil
        if let body { note(body.speed); await body.close() }
        body = nil
        Awake.stop()
        note("ended")
        state = .idle
        goal = nil
        stage = .off
    }

    // MARK: Listening

    private func listen(_ mine: Int, _ ears: Ears, _ voice: Voice, _ runner: Runner) async {
        var cutter = Cutter(), last = "", deaf = 0, floor = Floor(), spoke = false, holding = false, skip = 0
        while round == mine, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
            var now = ears.now; let clock = ProcessInfo.processInfo.systemUptime
            if !now.alive {
                // About every two seconds.
                deaf += 1
                if deaf % 50 == 1 { ears.revive(); Awake.revive() }
                // Hearing matters more than seeing quickly.
                if deaf == 100, let view = body?.view, view.on {
                    note("live view ended, because the microphone gave nothing")
                    view.stop()
                }
                if deaf > 750 {
                    note("no sound from the microphone")
                    return await end("The microphone stopped. Press Start again.", saying: "I can't hear anymore.")
                }
            } else { deaf = 0 }

            // They were quicker than the voice, which begins only now.
            if voice.line != nil, !spoke, cutter.open {
                note("the owner was first")
                voice.hush()
            }
            switch floor.tick(at: clock, line: voice.line, words: now.words, burst: now.burst, quiet: now.quiet) {
            case .hold(let from):
                ears.forget(since: from)
                voice.pause(true)
                last = ""
                skip = 0
                spoke = true
                holding = true
                continue
            case .resume:
                ears.falseAlarm()
                voice.pause(false)
                holding = false
                continue
            case .yield(let count):
                note("the owner cut in")
                voice.hush()
                spoke = false
                holding = false
                skip = count
                cutter.clear()
            case .none:
                if voice.line != nil { spoke = true; cutter.clear(); last = ""; continue }
                // It has just finished. What was heard until now was its own voice.
                // Unless the owner had begun already.
                if spoke {
                    spoke = false
                    if !holding { ears.forget(since: clock - 0.25); skip = 0 }
                    holding = false
                    last = ""
                    continue
                }
            }
            if skip > 0 { now.words = Echo.skip(skip, now.words) }
            if now.words != last {
                last = now.words
                lastWord = Date()
                if let cut = cutter.update(now.words, at: clock), cut == .stop {
                    note("heard stop")
                    runner.stop()
                } else if runner.state != .idle, !runner.early, Words.endsInStop(now.words) {
                    note("heard stop after other words")
                    runner.stop()
                    ears.forget()
                    skip = 0
                    cutter.clear()
                    last = ""
                    continue
                } else if cutter.open, !Words.isStop(now.words) {
                    heard = now.words
                    runner.speaking(Self.request(now.words))
                }
            }
            switch cutter.tick(at: clock, quiet: now.quiet) {
            case .maybe(let words): runner.guess(Self.request(words))
            case .sure(let words):
                ears.forget()
                skip = 0
                last = ""
                let asked = Self.request(words)
                if Words.isGoodbye(words) || Words.isGoodbye(asked) {
                    note("told to end")
                    return await end(nil, saying: "Goodbye.")
                }
                guard !asked.isEmpty else { runner.listened(); voice.heard(); continue }
                heard = words
                note("heard \(Words.pieces(words).count) words, \(String(format: "%.1f", clock - now.quiet > 0 ? now.quiet : 0)) s after the last sound")
                if runner.state == .idle || runner.early { voice.heard() }
                runner.heard(asked)
            case .stop, nil: break
            }
            if !cutter.open, last != "", Words.isStop(last) { ears.forget(); skip = 0; last = "" }
            // Nothing is being said after all, so the work goes on.
            if !cutter.open { runner.listened() }
            voice.held = cutter.open
            if runner.state == .idle, Date().timeIntervalSince(lastWord) > 1800 {
                note("half an hour of silence")
                return await end(nil, saying: "I'll stop listening now.")
            }
        }
    }
    /// Without Bail-Out's name in front.
    private static func request(_ words: String) -> String { Words.called(words) ?? words }

    // MARK: Measuring a tap

    /// One tap on Bail-Out's own screen, to be sure that taps land where they
    /// should however this iPad is held. Skipped when Bail-Out shares the screen.
    private func measure(_ hands: Hands, _ body: IPadBody) async throws {
        let way = await hands.way()
        note("screen: \(await hands.screenFacts())")
        guard Self.inFront, let expected = PanelTurn(way: way) else { return note("tap not measured") }
        stage = .starting("Hands off for a second…")
        measuring = true
        defer { measuring = false }
        try? await Task.sleep(for: .seconds(0.6))
        // A tap mustn't land in another app.
        guard Self.inFront else { return note("tap not measured") }
        let answer = Task { await self.nextLanding(within: 6) }
        await Task.yield()
        let sent = await hands.tap(PanelTurn.feeler, hold: hands.leash.hold())
        guard sent.ok else {
            landed(nil)
            throw FlightFault.touch(sent.why)
        }
        guard let place = await answer.value else {
            if !Self.inFront { return note("tap not measured") }
            throw FlightFault.noLanding
        }
        guard let turn = PanelTurn.measured(sent: PanelTurn.feeler, landed: place) else { throw FlightFault.missed }
        body.offset = turn.rawValue - expected.rawValue
        note("panel turn \(turn), way \(way)\(body.offset == 0 ? "" : ", differs by \(body.offset)")")
    }
    private func nextLanding(within seconds: Double) async -> CGPoint? {
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            landed(nil)
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { landing = $0 }
    }
    /// Where a touch began, as 0…1 of the whole screen.
    func landed(_ point: CGPoint?) {
        landing?.resume(returning: point)
        landing = nil
    }
    /// In front, and alone on the screen.
    private static var inFront: Bool {
        guard UIApplication.shared.applicationState == .active, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let screen = window.windowScene?.screen.bounds.size else { return false }
        return abs(window.bounds.width - screen.width) < 2 && abs(window.bounds.height - screen.height) < 2
    }
}
