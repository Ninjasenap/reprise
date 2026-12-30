import AppKit
import RepriseMac
import SwiftUI

/// Presents settings in one app-modal panel. The caller owns dialog state and activation.
@MainActor
enum SettingsPanel {
    // Fits the tallest tab and the footer within the visible area of a 1280x720 display.
    private static let initialSize = NSSize(width: 780, height: 580)
    // Eight tab labels need 692 points at their natural width, and the bar has 16 points on each side.
    private static let minimumSize = NSSize(width: 740, height: 560)

    static func show(_ model: SettingsModel) {
        guard NSApp.modalWindow == nil else { return }

        let panel = SettingsWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Inställningar för Reprise"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        model.close = { [weak panel] in panel?.performClose(nil) }
        let root = SettingsRoot(model: model)
        let host = NSHostingController(rootView: root)
        // The panel controls its own size, so tab changes must not resize it.
        host.sizingOptions = []
        panel.contentViewController = host
        panel.contentMinSize = minimumSize
        panel.setContentSize(initialSize)
        panel.center()

        let lifecycle = SettingsLifecycle()
        panel.delegate = lifecycle
        defer {
            // Detach first so cleanup cannot stop an unrelated modal session.
            panel.delegate = nil
            panel.close()
            panel.contentViewController = nil
        }
        _ = withExtendedLifetime(lifecycle) {
            NSApp.runModal(for: panel)
        }
    }
}

private final class SettingsWindow: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        performClose(sender)
    }
}

@MainActor
private final class SettingsLifecycle: NSObject, NSWindowDelegate {
    private var stopped = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // A nested alert must finish before its parent can close.
        NSApp.modalWindow === sender
    }

    func windowWillClose(_ notification: Notification) {
        guard !stopped else { return }
        stopped = true
        NSApp.stopModal()

        // Wake the modal loop when closing did not originate in an AppKit event.
        if let event = NSEvent.otherEvent(
            with: .applicationDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 0,
            data1: 0,
            data2: 0
        ) {
            NSApp.postEvent(event, atStart: false)
        }
    }
}

enum SettingsTab: String, CaseIterable {
    case workspaces, links, layout, assistant, shortcuts, appearance, animations, general
}

@MainActor
struct SettingsRoot: View {
    let model: SettingsModel
    @State private var tab: SettingsTab
    @State private var login: LoginItemModel

    /// Tests give a stand-in for the login item, so that nothing is asked of macOS.
    init(model: SettingsModel, tab: SettingsTab = .workspaces, loginItem: (any LoginItemService)? = nil) {
        self.model = model
        _tab = State(initialValue: tab)
        _login = State(initialValue: LoginItemModel(service: loginItem ?? SystemLoginItem()))
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $tab) {
                SettingsWorkspaceTab(owner: model.owner, model: model)
                    .tabItem { Label("Arbetsytor", systemImage: "rectangle.3.group") }.tag(SettingsTab.workspaces)
                SettingsLinksTab(model: model)
                    .tabItem { Label("Kopplingar", systemImage: "link") }.tag(SettingsTab.links)
                SettingsLayoutTab(model: model)
                    .tabItem { Label("Layout", systemImage: "rectangle.split.3x1") }.tag(SettingsTab.layout)
                SettingsAssistantTab(model: model)
                    .tabItem { Label("AI", systemImage: "wand.and.stars") }.tag(SettingsTab.assistant)
                SettingsShortcutTab(owner: model.owner, openGuide: { model.leave { $0.showFirstRun() } })
                    .tabItem { Label("Kortkommandon", systemImage: "keyboard") }.tag(SettingsTab.shortcuts)
                SettingsAppearanceTab(model: model)
                    .tabItem { Label("Utseende", systemImage: "paintpalette") }.tag(SettingsTab.appearance)
                AnimationSettingsView()
                    .tabItem { Label("Animationer", systemImage: "sparkles") }.tag(SettingsTab.animations)
                // Last, so that the panel still opens on the workspaces.
                SettingsGeneralTab(login: login)
                    .tabItem { Label("Allmänt", systemImage: "gearshape") }.tag(SettingsTab.general)
            }
            .modifier(VisibleTabs())
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 12)

            Divider()

            HStack(spacing: 12) {
                Label(
                    model.message ?? "Ändringar sparas direkt. Kortkommandon och egna teman sparar du själv.",
                    systemImage: "info.circle"
                )
                .font(.callout)
                .foregroundStyle(model.message == nil ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 12)

                if model.canUndo {
                    Button("Ångra inställningsändring…") {
                        model.run(model.token) { try $0.undoConfigurationChange() }
                    }
                }
                Button("Stäng", action: model.close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Later systems move automatic tabs to the title bar, where this many of them collapse into a menu.
private struct VisibleTabs: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.tabViewStyle(.grouped)
        } else {
            content
        }
    }
}

@MainActor
struct SettingsShortcutTab: View {
    private enum Feedback: Equatable {
        case success(String)
        case warning(String)
        case failure(String)

        var text: String {
            switch self {
            case .success(let text), .warning(let text), .failure(let text):
                text
            }
        }

        var symbol: String {
            switch self {
            case .success: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .failure: "xmark.octagon.fill"
            }
        }
    }

    private let owner: AppDelegate
    private let store: ShortcutStore
    private let repair: SavedFileRepair
    /// Why the saved shortcuts could not be read. Nothing when they were.
    @State private var trouble: ProjectStore.StartProblem?
    @State private var draft: ShortcutSettings
    @State private var saved: ShortcutSettings
    @State private var failures: [UInt32]
    @State private var feedback: Feedback?
    /// The modifiers offered for every shortcut at once.
    @State private var common: ShortcutSettings.Modifiers
    /// What the latest change of all modifiers gave. Shown for as long as the draft is that result.
    @State private var commonResult: ShortcutSettings.CommonChange?
    /// Closes the settings and opens the guide for a new user. Nothing when the tab is shown without the panel.
    private let openGuide: (() -> Void)?

    /// `store`, `repair` and `unreadable` are given by tests, which never read the user's folder or show a dialog.
    init(owner: AppDelegate, store: ShortcutStore? = nil, repair: SavedFileRepair? = nil, unreadable: Bool? = nil,
         openGuide: (() -> Void)? = nil) {
        self.owner = owner
        self.openGuide = openGuide
        _common = State(initialValue: owner.shortcutSettings.commonModifiers)
        let store = store ?? ShortcutStore(directory: owner.directory)
        self.store = store
        self.repair = repair ?? .live(owner)
        _trouble = State(initialValue: (unreadable ?? owner.shortcutLoadFailed) ? store.problem() : nil)
        _draft = State(initialValue: owner.shortcutSettings)
        _saved = State(initialValue: owner.shortcutSettings)
        _failures = State(initialValue: owner.failures)
    }

    private var loadFailed: Bool { trouble != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let trouble { loadWarning(trouble) }
            commonRow
            shortcutList
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: draft) { _, _ in
            feedback = nil
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label("Kortkommandon", systemImage: "keyboard")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if let openGuide {
                    Button("Visa guiden…", action: openGuide)
                        .help("Stänger inställningarna och öppnar guiden \(FirstRunWindow.title). "
                            + "Ändringar här som inte är sparade försvinner.")
                }
            }

            Text(
                "Välj modifierare och A till Z, en siffra eller Tab. "
                    + "Ändringarna börjar gälla när du sparar."
            )

            Text(ShortcutSettings.hyperExplanation)

            Text(
                "Tangenterna följer den fysiska placeringen på ett amerikanskt "
                    + "ANSI-tangentbord. Med en annan tangentbordslayout kan tecknet på "
                    + "tangenten vara ett annat. Hyper + V är reserverat "
                    + "och kan inte användas här. " + ShortcutSettings.undetectedNote
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Says why, and offers what can help: reading again, the folder, and starting over where the file is at fault.
    private func loadWarning(_ problem: ProjectStore.StartProblem) -> some View {
        // Without a single registered shortcut the defaults are not in use either.
        let idle = Set(failures).isSuperset(of: HotKeys.bindings.map(\.id))
        return VStack(alignment: .leading, spacing: 8) {
            Label(SavedFileTrouble.message(problem, for: .shortcuts, idle: idle),
                  systemImage: "exclamationmark.triangle.fill")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(SavedFileTrouble.retryButton, action: reload)
                Button(SavedFileTrouble.showButton) { repair.show(owner.directory) }
                if SavedFileTrouble.canStartOver(problem) {
                    Button(SavedFileTrouble.startOverButton(.shortcuts), action: startOver)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    /// One choice of modifiers for every row. Like every other choice here it changes the draft and nothing else.
    private var commonRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Samma modifierare för alla")
                    .accessibilityHidden(true)
                Picker("Samma modifierare för alla kortkommandon", selection: $common) {
                    ForEach(ShortcutSettings.Modifiers.allCases, id: \.self) { value in
                        Text(value.label).tag(value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .disabled(loadFailed)
                Button("Byt i alla rader", action: useForAll)
                    .disabled(loadFailed || ShortcutSettings.changingAll(to: common, in: draft, saved: saved) == nil)
                    .help("Ändrar bara utkastet tills du sparar.")
            }
            if let commonResult, commonResult.settings == draft {
                Label(commonResult.text, systemImage: "info.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func useForAll() {
        guard !loadFailed, let change = ShortcutSettings.changingAll(to: common, in: draft, saved: saved)
        else { return }
        draft = change.settings
        commonResult = change
        AccessibilityNotification.Announcement(change.text).post()
    }

    /// Positions in the draft, in the order of the rows: an alternate sits directly below its shortcut.
    private var rowIndices: [Int] {
        let known = 0..<min(draft.choices.count, ShortcutSettings.actions.count)
        return ShortcutSettings.rowOrder.filter(known.contains)
    }

    private var shortcutList: some View {
        let rows = rowIndices
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { index in
                    if index != rows.first { Divider().padding(.leading, 12) }
                    // Disable rows, not the scroll view, so the list still scrolls.
                    row(index).disabled(loadFailed)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor))
        }
    }

    private func row(_ index: Int) -> some View {
        let action = ShortcutSettings.actions[index]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(action)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                Picker(
                    "Modifierare för \(action)",
                    selection: $draft.choices[index].modifiers
                ) {
                    ForEach(ShortcutSettings.Modifiers.allCases, id: \.self) { value in
                        Text(value.label).tag(value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                // Long modifier names keep their full width instead of clipping.
                .fixedSize()
                .frame(minWidth: 210, alignment: .trailing)

                Text("+")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Picker(
                    "Tangent för \(action)",
                    selection: $draft.choices[index].key
                ) {
                    ForEach(ShortcutSettings.keys, id: \.self) { key in
                        Text(key).tag(key)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 76)
            }

            if let text = registrationFailure(index) {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let feedback {
                Label(feedback.text, systemImage: feedback.symbol)
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 12) {
                Button("Återställ standard", systemImage: "arrow.counterclockwise") {
                    draft = .defaults
                    feedback = nil
                }
                .disabled(loadFailed || draft == .defaults)
                .help("Ändrar bara utkastet tills du sparar.")

                Spacer(minLength: 12)

                if draft != saved {
                    Label("Osparade ändringar", systemImage: "pencil.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Button("Spara kortkommandon", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!canSave)
            }
        }
    }

    private var canSave: Bool {
        // The menu owns retries, so an unchanged set is never registered again here.
        !loadFailed && draft != saved
    }

    private func registrationFailure(_ index: Int) -> String? {
        // Failure values are matched against the stable HotKeys binding id.
        // A failed load says nothing about whether a single shortcut is occupied.
        guard !loadFailed,
              HotKeys.bindings.indices.contains(index),
              saved.choices.indices.contains(index),
              failures.contains(HotKeys.bindings[index].id)
        else { return nil }

        return ShortcutSettings.refusedNote(saved.choices[index])
    }

    private func save() {
        guard canSave else { return }

        do {
            try owner.saveShortcuts(draft)
            refreshSaved()
            draft = saved
            if failures.isEmpty {
                report(.success("Kortkommandona har sparats."))
            } else {
                report(.warning(
                    "Kortkommandona har sparats, men alla kunde inte aktiveras. "
                        + "Se raderna med varningar."
                ))
            }
        } catch {
            refreshSaved()
            report(.failure(failureText(for: error)))
        }
    }

    private func failureText(for error: any Error) -> String {
        // Only known app errors carry text written for the user.
        if error is ShortcutSettings.Problem || error is ShortcutStore.Failure {
            return error.localizedDescription
        }
        return "Kortkommandona kunde inte sparas. "
            + "Dina ändringar finns kvar här. Försök igen."
    }

    private func refreshSaved() {
        saved = owner.shortcutSettings
        failures = owner.failures
        // Its words are about a draft that is not saved, and what is shown now was just saved or read.
        commonResult = nil
    }

    /// The app reads the file again and registers what it holds.
    private func reload() {
        owner.performFromSettings { $0.retryShortcuts() }
        refreshSaved()
        draft = saved
        trouble = owner.shortcutLoadFailed ? store.problem() : nil
    }

    private func startOver() {
        guard case .moved(let folder) = repair.startOver(.shortcuts, setAside: { try store.setAside() })
        else { return reload() }
        reload()
        if loadFailed {
            report(.warning(SavedFileTrouble.movedButUnread(to: folder)))
        } else if failures.isEmpty {
            report(.success(SavedFileTrouble.moved(to: folder, .shortcuts)))
        } else {
            report(.warning(SavedFileTrouble.moved(to: folder, .shortcuts)
                + " Alla kunde inte aktiveras. Se raderna med varningar."))
        }
    }

    private func report(_ value: Feedback) {
        feedback = value
        AccessibilityNotification.Announcement(value.text).post()
    }
}
