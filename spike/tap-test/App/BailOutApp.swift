import SwiftUI
import UIKit

@main struct BailOutApp: App {
    @StateObject private var test = TapTest()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                Steps(test: test)
                switch test.page {
                case .none: EmptyView()
                case .pad: Pad(test: test).ignoresSafeArea()
                case .typing: TypingPage(test: test)
                case .scrolling: ScrollPage(test: test).ignoresSafeArea()
                }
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
                    Text("Bail-Out type and talk test").font(.largeTitle.bold())
                    Text("Can Bail-Out type, scroll and hear you while another app is open?").foregroundStyle(.secondary)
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
                    Text("Hands off, and turn the volume up. Bail-Out types and scrolls by itself, then opens Calculator and talks to you.")
                    Text("1. When it asks, say **“What is twelve times twelve?”**\n2. When it types ones, say **“Stop.”**")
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
                if !test.results.isEmpty, !test.busy {
                    ForEach(TapTest.Part.allCases, id: \.self) { part in
                        if let ok = test.results[part] {
                            Label(part.rawValue.capitalized, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(ok ? .green : .red)
                        }
                    }
                }
                if let after = test.after {
                    Image(uiImage: after).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                    Text("Calculator after you asked. It should show 144. The picture stays on this iPad, and the report has the words Bail-Out heard.")
                        .font(.footnote).foregroundStyle(.secondary)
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
}

private struct TypingPage: View {
    @ObservedObject var test: TapTest
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Hands off. Bail-Out is typing.").font(.title.bold())
            TextBox { test.box = $0 }.frame(height: 180)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary))
            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
private struct TextBox: UIViewRepresentable {
    let made: (UITextView) -> Void
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .title2)
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        made(view)
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {}
}
private struct ScrollPage: UIViewRepresentable {
    @ObservedObject var test: TapTest
    func makeUIView(context: Context) -> UIScrollView {
        let list = UIScrollView()
        list.backgroundColor = .systemBackground
        list.contentSize = CGSize(width: 300, height: 8000)
        for i in 0..<80 {
            let line = UILabel(frame: CGRect(x: 40, y: CGFloat(i) * 100 + 60, width: 600, height: 60))
            line.text = "Hands off. Line \(i + 1)"
            line.font = .preferredFont(forTextStyle: .title1)
            list.addSubview(line)
        }
        test.list = list
        return list
    }
    func updateUIView(_ view: UIScrollView, context: Context) {}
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
