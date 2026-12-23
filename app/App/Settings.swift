import SwiftUI

struct Settings: View {
    @ObservedObject var pilot: Pilot
    @ObservedObject var session: Session
    @ObservedObject var voices: VoiceStore
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var saving = false
    @State private var answer: String?
    @State private var copied = false
    @State private var removing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if pilot.hasKey {
                        Label("Your key is saved on this iPad", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("Remove key", role: .destructive) { pilot.removeKey(); answer = nil }
                    } else {
                        SecureField("Paste your key here", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Save key") {
                            saving = true
                            let text = key
                            key = ""
                            Task {
                                answer = await pilot.setKey(text) ?? "The key works."
                                saving = false
                            }
                        }
                        .disabled(key.isEmpty || saving)
                    }
                    if saving { ProgressView() }
                    if let answer { Text(answer) }
                } header: { Text("Claude key") } footer: {
                    Text("Only paste it here, never into a chat. It is sent to Anthropic with each request and to nobody else. Bail-Out never shows it again.")
                }
                Section {
                    Picker("How smart", selection: $pilot.level) {
                        ForEach(Level.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("How smart") } footer: {
                    Text("**Smart** (Claude Sonnet) is right for nearly everything. **Smartest** (Claude Opus) thinks hardest and costs about twice as much. **Cheapest** (Claude Haiku) costs very little, but often misunderstands and then takes longer.")
                }
                Section {
                    Toggle("Live view", isOn: $pilot.watches)
                } header: { Text("Speed") } footer: {
                    Text("At Start, iPadOS asks if Bail-Out may see your screen. With that, it sees every change at once and works much faster. Nothing is recorded. If you cancel, it takes a screenshot after each step instead.")
                }
                Section {
                    switch voices.state {
                    case .ready:
                        Picker("Voice", selection: $pilot.speaker) {
                            ForEach(VoiceStore.voices, id: \.0) { Text($0.1).tag($0.0) }
                        }
                    case .loading(let share): ProgressView(value: share) { Text("Getting the natural voice…") }
                    case .missing, .failed:
                        if case .failed(let why) = voices.state { Text(why) }
                        Button("Download the natural voice") { Task { await voices.load(anyNetwork: true) } }
                    }
                } header: { Text("Voice") } footer: {
                    Text("The natural voice is a free download of about 100 MB, once. It runs on this iPad, so nothing it says is sent anywhere. Until it’s here, Bail-Out uses Apple’s voice.")
                }
                if !pilot.facts.isEmpty {
                    Section {
                        ForEach(pilot.facts, id: \.self) { Text($0) }.onDelete { pilot.forgetFacts(at: $0) }
                    } header: { Text("What it remembers") } footer: {
                        Text("Things you told it about yourself. They are kept on this iPad and go to Claude with your requests. Swipe one to the left to delete it.")
                    }
                }
                Section {
                    Stepper(value: Binding(get: { pilot.purse.limit }, set: { pilot.setLimit($0) }), in: 0.25...10, step: 0.25) {
                        LabeledContent("Daily limit") { Text(pilot.purse.limit, format: .currency(code: "USD")).monospacedDigit() }
                    }
                    LabeledContent("Spent today") { Text(pilot.purse.spent, format: .currency(code: "USD").precision(.fractionLength(2...4))).monospacedDigit() }
                } footer: { Text("Bail-Out stops asking Claude when it gets there. The last answer can go a few cents over. The spending is an estimate. The Claude Console has the exact amount.") }
                Section {
                    Button(copied ? "Copied" : "Copy report") { UIPasteboard.general.string = pilot.report; copied = true }
                } footer: { Text("The report has times and faults, but nothing you said or typed. Send it to Claude when something goes wrong.") }
                if session.paired {
                    Section { Button("Remove pairing", role: .destructive) { removing = true } }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove the pairing? Bail-Out can’t tap or type until you pair again.", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove pairing", role: .destructive) { session.forget() }
            }
        }
    }
}
