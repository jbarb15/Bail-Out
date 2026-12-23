import SwiftUI
import UIKit

@main struct BailOutApp: App {
    @StateObject private var test = TapTest()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Steps(test: test)
                if test.padShown { Pad(test: test).ignoresSafeArea() }
            }
            .task { await test.watchLoopback() }
            .onChange(of: phase) { _, now in if now == .background { test.wentToBackground() } }
        }
    }
}

private struct Steps: View {
    @ObservedObject var test: TapTest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bail-Out tap test").font(.largeTitle.bold())
                    Text("Can this iPad open an app and tap in it by itself?").foregroundStyle(.secondary)
                }
                step(1, "WireGuard", done: test.loopback == true) {
                    Text(test.loopback == true ? "On. The iPad can reach itself." : test.loopback == nil ? "Checking…" : test.loopbackHelp)
                }
                step(2, "Pair Bail-Out with this iPad", done: test.paired) {
                    if test.pairing {
                        Button("Cancel") { test.cancelPairing() }.buttonStyle(.bordered)
                    } else if test.paired {
                        Button("Remove pairing", role: .destructive) { test.forget() }.disabled(test.busy)
                    } else {
                        Text("Settings will ask you to approve this. It lets Bail-Out tap for you.")
                        Button("Pair") { test.pair() }.buttonStyle(.borderedProminent).disabled(test.busy)
                    }
                }
                step(3, "Run the test", done: test.outcome == .passed) {
                    Text("Bail-Out taps its own screen twice, opens Calculator, taps one key and comes back. Keep your hands off until it’s done.")
                    if test.needsImage {
                        Button("Download Apple’s tools and run") { test.start(installingImage: true) }
                            .buttonStyle(.borderedProminent).disabled(test.busy)
                    } else {
                        Button("Run the test") { test.start() }
                            .buttonStyle(.borderedProminent).disabled(test.busy || !test.paired || test.loopback != true)
                    }
                }
                if !test.status.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        if test.busy { ProgressView() }
                        Text(test.status).font(.headline)
                            .foregroundStyle(test.outcome == .failed ? .red : test.outcome == .passed ? .green : .primary)
                    }
                }
                if test.before != nil || test.after != nil {
                    HStack(alignment: .top, spacing: 16) {
                        picture("Before", test.before)
                        picture("After", test.after)
                    }
                    Text("The red ring is where Bail-Out tapped. The pictures stay on this iPad.").font(.footnote).foregroundStyle(.secondary)
                }
                if !test.log.isEmpty, !test.busy {
                    Button("Copy report", systemImage: "doc.on.doc") { UIPasteboard.general.string = test.report }.buttonStyle(.bordered)
                    Text(test.report).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(32)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func step(_ number: Int, _ title: String, done: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title).foregroundStyle(done ? .green : .secondary)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.title3.bold())
                content()
            }
        }
    }
    @ViewBuilder private func picture(_ title: String, _ image: UIImage?) -> some View {
        if let image {
            VStack(alignment: .leading) {
                Text(title).font(.subheadline.bold())
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

/// Covers the screen and reports where touches begin.
private struct Pad: View {
    @ObservedObject var test: TapTest
    var body: some View {
        GeometryReader { space in
            ZStack {
                TouchPad { test.landed($0) }
                VStack(spacing: 8) {
                    Text("Hands off").font(.largeTitle.bold())
                    Text("Bail-Out is testing its taps.")
                }
                .position(x: space.size.width / 2, y: space.size.height * 0.2)
                .allowsHitTesting(false)
                if let p = test.target {
                    Circle().fill(.blue).frame(width: 90, height: 90)
                        .position(x: p.x * space.size.width, y: p.y * space.size.height)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct TouchPad: UIViewRepresentable {
    let landed: (CGPoint) -> Void
    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.landed = landed }

    final class Surface: UIView {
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
