import SwiftUI

@main struct BailOutApp: App {
    @StateObject private var pilot = Pilot()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Home(pilot: pilot, session: pilot.session)
                if pilot.measuring { Pad(pilot: pilot).ignoresSafeArea() }
            }
            .task { await pilot.session.watchLoopback() }
            .task { await pilot.voices.load() }
            .onChange(of: phase) { _, now in if now == .background { pilot.session.wentToBackground() } }
        }
    }
}

/// Covers the screen for a moment and reports where a touch begins.
private struct Pad: View {
    let pilot: Pilot
    var body: some View {
        ZStack {
            Surface { pilot.landed($0) }
            Text("Hands off for a second").font(.title2.bold()).allowsHitTesting(false)
        }
    }
}
private struct Surface: UIViewRepresentable {
    let landed: (CGPoint) -> Void
    func makeUIView(context: Context) -> Pane { Pane() }
    func updateUIView(_ view: Pane, context: Context) { view.landed = landed }

    final class Pane: UIView {
        var landed: ((CGPoint) -> Void)?
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .systemBackground
        }
        required init?(coder: NSCoder) { nil }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first, let window, window.bounds.width > 0 else { return }
            let p = touch.location(in: window)
            landed?(CGPoint(x: p.x / window.bounds.width, y: p.y / window.bounds.height))
        }
    }
}
