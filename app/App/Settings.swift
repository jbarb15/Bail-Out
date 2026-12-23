import SwiftUI

struct Settings: View {
    @ObservedObject var pilot: Pilot
    @ObservedObject var session: Session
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
                    Toggle("Smarter", isOn: $pilot.smarter)
                } footer: {
                    Text("Off uses Claude Haiku, which is quick and costs very little. On uses Claude Sonnet, which is better at long or tricky jobs, but slower and about 20 times the price.")
                }
                Section {
                    Stepper(value: Binding(get: { pilot.purse.limit }, set: { pilot.setLimit($0) }), in: 0.25...10, step: 0.25) {
                        LabeledContent("Daily limit") { Text(pilot.purse.limit, format: .currency(code: "USD")).monospacedDigit() }
                    }
                    LabeledContent("Spent today") { Text(pilot.purse.spent, format: .currency(code: "USD").precision(.fractionLength(2...4))).monospacedDigit() }
                } footer: { Text("Bail-Out stops asking Claude at the limit. The spending is an estimate. The Claude Console has the exact amount.") }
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
