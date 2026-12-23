import SwiftUI

struct Home: View {
    @ObservedObject var pilot: Pilot
    @ObservedObject var session: Session
    @AppStorage("told") private var told = false
    @State private var settings = {
        #if DEBUG
        ProcessInfo.processInfo.environment["BAIL_LOOK"] == "settings"
        #else
        false
        #endif
    }()
    @State private var asking = false
    @State private var copied = false

    private var ready: Bool { session.paired && session.loopback == true }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header
                if pilot.stage == .off {
                    if !session.paired || session.loopback == false { setup }
                    start
                    if ready { examples }
                } else { live }
                if let problem = pilot.problem ?? session.problem, pilot.stage == .off { trouble(problem) }
            }
            .padding(28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .sheet(isPresented: $settings) { Settings(pilot: pilot, session: session, voices: pilot.voices) }
        .alert("Before you start", isPresented: $asking) {
            Button("Start") { told = true; pilot.start() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("While Bail-Out works on something, pictures of your screen go to Anthropic. Close anything private first.\n\nYour voice stays on this iPad. The microphone is on until you tap End or say “Stop listening.”")
        }
    }

    private var header: some View {
        HStack {
            Text("Bail-Out").font(.largeTitle.bold())
            Spacer()
            if pilot.hasKey {
                Text("\(pilot.purse.spent, format: .currency(code: "USD").precision(.fractionLength(2...3))) today")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            Button("Settings", systemImage: "gearshape") { settings = true }.labelStyle(.iconOnly).font(.title2)
                .disabled(pilot.stage != .off)
        }
    }

    // MARK: Before the first start

    private var setup: some View {
        VStack(alignment: .leading, spacing: 18) {
            if session.loopback == false {
                row("network", "Turn on WireGuard") { Text(session.loopbackHelp) }
            }
            if !session.paired {
                row("hand.tap", "Pair Bail-Out with this iPad") {
                    Text("Settings will ask you to approve this. It lets Bail-Out tap and type for you.")
                    if session.pairing { Button("Cancel") { session.cancelPairing() }.buttonStyle(.bordered) } else {
                        Button("Pair") { session.pair() }.buttonStyle(.borderedProminent).disabled(session.busy)
                    }
                }
            }
            if !session.status.isEmpty { Text(session.status).font(.headline) }
        }
        .card()
    }
    private func row(_ image: String, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: image).font(.title2).foregroundStyle(.tint).frame(width: 34)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content()
            }
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            if session.needsImage {
                Text("One thing is missing: Apple’s developer tools for this iPad, about 20 MB.").multilineTextAlignment(.center)
                big("Download and start", "arrow.down.circle") { pilot.start(installingImage: true) }
            } else {
                big(pilot.hasKey ? "Start" : "Start the practice run", "mic.fill") {
                    if told { pilot.start() } else { asking = true }
                }
            }
            if session.busy, !session.pairing { Text("Finishing up…").foregroundStyle(.secondary) }
            if !pilot.hasKey {
                Text("No Claude key yet. The practice run shows that Bail-Out can work other apps and hear you. It’s free, and nothing leaves this iPad.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .card()
    }
    private func big(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: image).font(.title2.bold()).frame(maxWidth: .infinity).padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!ready || session.busy)
    }
    private var examples: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(pilot.hasKey ? "Things to say" : "With a key you can say").font(.headline)
            ForEach(["Get me ready for my biology quiz. My notes are in OneNote.", "This intro is boring. Can you fix it?",
                     "What’s this article actually saying?", "Find a good pizza place near me and put it in my notes."], id: \.self) { Text("“\($0)”") }
            Text("Just talk, even while it’s talking or working. It stops and listens. Say **stop** to drop everything.").padding(.top, 4)
        }
        .foregroundStyle(.secondary)
        .card()
    }

    // MARK: While it listens

    private var live: some View {
        VStack(spacing: 22) {
            Image(systemName: icon).font(.system(size: 56)).foregroundStyle(.tint)
                .symbolEffect(.pulse, options: .repeating, isActive: pilot.stage == .on)
                .frame(height: 70)
            Text(title).font(.title.bold()).multilineTextAlignment(.center)
            if pilot.stage == .on {
                if let goal = pilot.goal { Label(goal, systemImage: "scope").font(.headline).multilineTextAlignment(.leading) }
                if !pilot.heard.isEmpty { Text("“\(pilot.heard)”").font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                Text("Go to any app and talk. You can cut in at any time. Say **stop** to drop a request, or **stop listening** to end.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else if !session.status.isEmpty { Text(session.status).foregroundStyle(.secondary) }
            Button(role: .destructive) { Task { await pilot.end() } } label: {
                Text(pilot.stage == .on ? "End" : "Cancel").font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
        }
        .card()
    }
    private var icon: String {
        guard pilot.stage == .on else { return "hourglass" }
        switch pilot.state {
        case .idle: return "ear"
        case .working: return "hand.tap"
        case .asking: return "questionmark.bubble"
        }
    }
    private var title: String {
        if case .starting(let what) = pilot.stage { return what }
        switch pilot.state {
        case .idle: return "Listening"
        case .working(let what): return what
        case .asking(let question): return question
        }
    }

    private func trouble(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(problem, systemImage: "exclamationmark.triangle.fill").font(.headline)
            Button(copied ? "Copied" : "Copy report", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = pilot.report
                copied = true
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(24)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}
