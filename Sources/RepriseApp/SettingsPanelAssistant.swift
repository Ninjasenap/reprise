import AppKit
import RepriseCore
import SwiftUI

/// Whether an assistant may control Reprise, and the exchange of settings as text.
@MainActor
struct SettingsAssistantTab: View {
    let model: SettingsModel

    var body: some View {
        let token = model.token
        let enabled = model.owner.assistant.enabled
        let desktop = model.desktop
        let display = ConfigurationDisplay.capture(model.screen, generation: model.owner.displayGeneration)
        let export = display.flatMap {
            LayoutPreviewExport(project: desktop.active.id, revision: desktop.revision, visit: desktop.visit, display: $0)
        }
        Form {
            Section("AI-styrning") {
                Toggle(isOn: Binding(get: { enabled },
                                     set: { value in model.run(token) { $0.setAssistantControl(value) } })) {
                    Text("Låt AI styra Reprise")
                    Text("Claude, ChatGPT eller Gemini på den här datorn kan byta arbetsyta, koppla appar och ändra inställningar.")
                }
                Picker("När AI:n själv tar initiativ", selection: Binding(
                    get: { model.owner.assistant.autonomy },
                    set: { value in model.run(token) { $0.assistant.setAutonomy(value) } })) {
                    ForEach(AppDelegate.autonomyNames, id: \.0) { Text($0.1).tag($0.0) }
                }
                .disabled(!enabled)
                Button("Så fungerar det…") {
                    model.run(token) { _ = $0.prompt("AI-styrning", message: AppDelegate.assistantLimits, button: "OK") }
                }
            }
            Section {
                exchange(desktop.active.name, "Den aktiva arbetsytan", .active, display, token)
                exchange("Alla arbetsytor", "Förslaget kan också skapa och ta bort arbetsytor.", .all, display, token)
                LabeledContent {
                    Button("Kopiera…") {
                        model.run(token) {
                            guard let export else { throw Desktop.Problem.displayChanged }
                            try $0.copyLayoutPreview(export)
                        }
                    }
                    .disabled(export == nil)
                    .accessibilityLabel("Kopiera layoutunderlag")
                } label: {
                    Text("Layoutunderlag")
                    Text(export == nil ? "Reprise kunde inte bekräfta en skärm."
                        : "Ett exempel för MCP eller kommandoraden med arbetsytans ID och skärmens mått.")
                }
            } header: {
                Text("Konfigurera med AI via urklipp")
            } footer: {
                Text("Kopiera ett underlag, klistra in det hos din AI och granska sedan svaret här.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refresh() }
    }

    private func exchange(_ title: String, _ detail: String, _ scope: AppDelegate.ConfigurationScope,
                          _ display: ConfigurationDisplay?, _ token: SettingsModel.Token) -> some View {
        LabeledContent {
            Button("Kopiera underlag…") { model.run(token) { try $0.copyConfiguration(scope) } }
                .accessibilityLabel("Kopiera underlag för \(title)")
            Button("Granska förslag…") { model.run(token) { try $0.reviewConfiguration(scope, display: display) } }
                .accessibilityLabel("Granska förslag för \(title)")
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

/// The theme is shared by all workspaces. High contrast is a choice for each.
@MainActor
struct SettingsAppearanceTab: View {
    let model: SettingsModel

    var body: some View {
        let token = model.token
        let project = model.desktop.active
        VStack(spacing: 0) {
            ThemeSettingsView()
            Divider()
            Toggle("Använd hög kontrast i Krans på \(project.name), den aktiva arbetsytan", isOn: Binding(
                get: { project.options.highContrast },
                set: { value in
                    model.run(token) {
                        try $0.desktop.configure(project.id) { $0.highContrast = value }
                        $0.inform(value ? "Hög kontrast är på." : "Hög kontrast är av.", .done)
                    }
                }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .onAppear { model.refresh() }
    }
}
