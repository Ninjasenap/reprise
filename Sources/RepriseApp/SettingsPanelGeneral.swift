import AppKit
import SwiftUI

/// What concerns the app as a whole and no single workspace.
@MainActor
struct SettingsGeneralTab: View {
    let login: LoginItemModel
    var about = AboutInfo.current

    var body: some View {
        Form {
            Section("Start") {
                Toggle(isOn: Binding(get: { login.isOn }, set: { login.set($0) })) {
                    Text(LoginItemModel.title)
                    Text(LoginItemModel.explanation)
                }
                LabeledContent("Status i macOS") {
                    Label(login.status.label, systemImage: login.status.symbol)
                }
                note(login.status.detail)
                if let failure = login.failure {
                    Label(failure, systemImage: "xmark.octagon.fill")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(LoginItemModel.settingsButton) { login.openSystemSettings() }
            }
            Section(AboutInfo.title) {
                ForEach(about.rows, id: \.label) { row in
                    LabeledContent(row.label, value: row.value)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { login.refresh() }
        // The user may have allowed or removed the item in System Settings meanwhile.
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didBecomeActiveNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in login.refresh() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
