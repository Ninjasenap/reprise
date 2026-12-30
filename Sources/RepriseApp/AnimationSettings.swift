import AppKit
import Combine
import Observation
import SwiftUI

/// The exact stored state of the one global preference this file may change.
enum WindowAnimationPreference: String, Equatable, Sendable {
    case absent, enabled, disabled
    /// A value that is not a Boolean. It is reported and never overwritten.
    case unsupported

    /// AppKit animates windows when the key is absent.
    var animates: Bool { self != .disabled }
}

@MainActor protocol WindowAnimationStore: AnyObject {
    var isManaged: Bool { get }
    /// The value before Reprise turned animations off; nil when nothing is saved.
    var savedPrevious: WindowAnimationPreference? { get }
    func read() -> WindowAnimationPreference
    /// `.absent` removes the key. Returns false if the change was not accepted.
    func write(_ value: WindowAnimationPreference) -> Bool
    /// Returns true only when the saved value reads back unchanged.
    func savePrevious(_ value: WindowAnimationPreference?) -> Bool
}

/// Touches only NSAutomaticWindowAnimationsEnabled for the current user, any
/// application, any host. The previous value lives in Reprise's own defaults.
@MainActor final class SystemWindowAnimationStore: WindowAnimationStore {
    private let key = "NSAutomaticWindowAnimationsEnabled" as CFString
    private let previousKey = "animationSettings.previousWindowAnimations"

    var isManaged: Bool {
        CFPreferencesAppValueIsForced(key, kCFPreferencesCurrentApplication)
    }

    var savedPrevious: WindowAnimationPreference? {
        UserDefaults.standard.string(forKey: previousKey)
            .flatMap(WindowAnimationPreference.init(rawValue:))
    }

    func read() -> WindowAnimationPreference {
        // Pick up changes made by other processes before reading.
        _ = synchronize()
        guard let value = CFPreferencesCopyValue(
            key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) else { return .absent }
        guard CFGetTypeID(value) == CFBooleanGetTypeID(), let number = value as? NSNumber else {
            return .unsupported
        }
        return number.boolValue ? .enabled : .disabled
    }

    func write(_ value: WindowAnimationPreference) -> Bool {
        let stored: NSNumber?
        switch value {
        case .absent: stored = nil
        case .enabled: stored = NSNumber(value: true)
        case .disabled: stored = NSNumber(value: false)
        case .unsupported: return false
        }
        CFPreferencesSetValue(
            key, stored, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        )
        return synchronize()
    }

    func savePrevious(_ value: WindowAnimationPreference?) -> Bool {
        if let value {
            UserDefaults.standard.set(value.rawValue, forKey: previousKey)
        } else {
            UserDefaults.standard.removeObject(forKey: previousKey)
        }
        return savedPrevious == value
    }

    private func synchronize() -> Bool {
        CFPreferencesSynchronize(
            kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        )
    }
}

/// Requesting a change never writes. Only `confirm` does, and only if the
/// stored value still matches what the user saw when the question was asked.
@MainActor @Observable final class WindowAnimationModel {
    struct Change: Equatable, Sendable {
        let enable: Bool
        let expected: WindowAnimationPreference
    }

    enum Outcome: Equatable, Sendable {
        case applied, managed, unsupported, changedElsewhere, saveFailed
        case failedRestored, failedUnrestored

        var message: String {
            switch self {
            case .applied:
                "Inställningen är sparad. Appar som redan är igång kan behöva öppnas om."
            case .managed:
                "Inställningen styrs av en profil på datorn och kan inte ändras här."
            case .unsupported:
                "Inställningen har ett oväntat värde. Reprise ändrar den inte."
            case .changedElsewhere:
                "Inställningen ändrades någon annanstans. Inget skrevs. Försök igen."
            case .saveFailed:
                "Det tidigare värdet kunde inte sparas. Inget ändrades."
            case .failedRestored:
                "Ändringen kunde inte bekräftas. Det tidigare värdet är återställt."
            case .failedUnrestored:
                "Ändringen kunde inte bekräftas och det tidigare värdet kunde inte återställas. Kontrollera reglaget."
            }
        }
    }

    private(set) var preference = WindowAnimationPreference.absent
    private(set) var isManaged = false
    private(set) var pending: Change?
    private(set) var outcome: Outcome?
    @ObservationIgnored private let store: any WindowAnimationStore

    init(store: any WindowAnimationStore) { self.store = store }

    var canChange: Bool { !isManaged && preference != .unsupported }

    func refresh() {
        preference = store.read()
        isManaged = store.isManaged
    }

    func request(enable: Bool) {
        refresh()
        outcome = nil
        pending = nil
        if isManaged {
            outcome = .managed
        } else if preference == .unsupported {
            outcome = .unsupported
        } else if preference.animates != enable {
            pending = Change(enable: enable, expected: preference)
        }
    }

    func cancel() { pending = nil }

    func confirm(_ change: Change) {
        pending = nil
        outcome = apply(change)
        refresh()
    }

    private func apply(_ change: Change) -> Outcome {
        guard !store.isManaged else { return .managed }
        let current = store.read()
        guard current != .unsupported else { return .unsupported }
        guard current == change.expected, current.animates != change.enable else {
            return .changedElsewhere
        }

        let target: WindowAnimationPreference
        if change.enable {
            // Without a saved value, animations were turned off outside Reprise.
            target = store.savedPrevious == .absent ? .absent : .enabled
        } else {
            guard store.savePrevious(current) else { return .saveFailed }
            target = .disabled
        }

        if store.write(target), store.read() == target {
            // A leftover record is harmless: the next disable replaces it.
            if change.enable { _ = store.savePrevious(nil) }
            return .applied
        }
        guard store.write(current), store.read() == current else { return .failedUnrestored }
        if !change.enable { _ = store.savePrevious(nil) }
        return .failedRestored
    }
}

/// Fixed System Settings destinations. No URL is ever built from input.
enum AnimationSettingsDestination: CaseIterable, Sendable {
    /// Reduce Motion has its own Motion pane from macOS 26. Earlier versions keep it under Display.
    case accessibilityMotion, accessibilityDisplay, desktopAndDock

    static var reduceMotion: Self {
        if #available(macOS 26, *) { .accessibilityMotion } else { .accessibilityDisplay }
    }

    enum Result: Equatable, Sendable { case requested, openedSettings, failed }

    var address: String {
        switch self {
        case .accessibilityMotion:
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Motion"
        case .accessibilityDisplay:
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Seeing_Display"
        case .desktopAndDock:
            "x-apple.systempreferences:com.apple.Desktop-Settings.extension"
        }
    }

    var path: String {
        switch self {
        case .accessibilityMotion: "Hjälpmedel → Rörelse"
        case .accessibilityDisplay: "Hjälpmedel → Bildskärm"
        case .desktopAndDock: "Skrivbord och Dock"
        }
    }

    func open(using openURL: (URL) -> Bool, fallback: () -> Bool) -> Result {
        if let url = URL(string: address), openURL(url) { return .requested }
        return fallback() ? .openedSettings : .failed
    }

    /// macOS confirms only that the URL was accepted, not which pane appeared.
    func message(for result: Result) -> String {
        switch result {
        case .requested: "Om fel sida visas, gå till \(path) i Systeminställningar."
        case .openedSettings: "Gå till \(path) i Systeminställningar."
        case .failed: "Systeminställningar kunde inte öppnas. Öppna dem från Apple-menyn och gå till \(path)."
        }
    }

    @MainActor func openInSystemSettings() -> Result {
        let workspace = NSWorkspace.shared
        return open(using: { workspace.open($0) }, fallback: {
            guard let app = workspace.urlForApplication(
                withBundleIdentifier: "com.apple.systempreferences"
            ) else { return false }
            return workspace.open(app)
        })
    }
}

struct AnimationSettingsView: View {
    @State private var reduceMotion: Bool
    @State private var model: WindowAnimationModel
    @State private var navigationMessage: String?
    /// Reads the status of Reduce Motion in macOS.
    private let readsReduceMotion: () -> Bool

    /// Tests give a fixed status and a store of their own, so that nothing is read from the Mac.
    init(reduceMotion: Bool? = nil, store: (any WindowAnimationStore)? = nil) {
        let reads = { reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        readsReduceMotion = reads
        _reduceMotion = State(initialValue: reads())
        _model = State(initialValue: WindowAnimationModel(store: store ?? SystemWindowAnimationStore()))
    }

    /// The advice follows the status, so it never asks for what is already done.
    static func reduceMotionNote(on: Bool, path: String) -> String {
        on ? "”Minska rörelse” är på, så macOS minskar redan vissa systemanimationer. Du ändrar det under \(path). "
                + "Reprise kan bara läsa av inställningen."
            : "Slå på ”Minska rörelse” under \(path) för att minska vissa systemanimationer. "
                + "Reprise kan bara läsa av inställningen."
    }

    var body: some View {
        Form {
            Section("Minska rörelse") {
                LabeledContent("Status i macOS", value: reduceMotion ? "På" : "Av")
                note(Self.reduceMotionNote(on: reduceMotion, path: AnimationSettingsDestination.reduceMotion.path))
                Button("Öppna \(AnimationSettingsDestination.reduceMotion.path)…") { open(.reduceMotion) }
            }

            Section("Dock") {
                note("Under ”Minimera fönster med” kan du välja skalning (Scale) i stället för ande-effekten (Genie). Det ger en enklare animation, men stänger inte av den. Reprise ändrar inte Dock.")
                Button("Öppna Skrivbord och Dock…") { open(.desktopAndDock) }
                if let navigationMessage { note(navigationMessage) }
            }

            Section("Fönster i appar") {
                Toggle("Animera fönster som öppnas", isOn: Binding(
                    get: { model.preference.animates },
                    set: { model.request(enable: $0) }
                ))
                .disabled(!model.canChange)
                note("Gäller hela ditt användarkonto, men påverkar bara vissa appar och fönster. Dock, Mission Control och byte av skrivbord påverkas inte. Appar kan behöva öppnas om.")
                if let message = statusMessage { note(message) }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
        .onReceive(
            NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in
            reduceMotion = readsReduceMotion()
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didBecomeActiveNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in refresh() }
        .alert(
            model.pending?.enable == true ? "Slå på fönsteranimationer?" : "Stänga av fönsteranimationer?",
            isPresented: Binding(
                get: { model.pending != nil },
                set: { if !$0 { model.cancel() } }
            ),
            presenting: model.pending
        ) { change in
            Button(change.enable ? "Slå på" : "Stäng av") { model.confirm(change) }
            Button("Avbryt", role: .cancel) { model.cancel() }
        } message: { change in
            Text(change.enable
                ? "Reprise ändrar en global macOS-inställning för ditt konto och återställer det sparade värdet om det finns."
                : "Reprise ändrar en global macOS-inställning för ditt konto. Det tidigare värdet sparas så att du kan slå på animationerna igen här.")
        }
    }

    private var statusMessage: String? {
        if let outcome = model.outcome { return outcome.message }
        if model.isManaged { return WindowAnimationModel.Outcome.managed.message }
        if model.preference == .unsupported { return WindowAnimationModel.Outcome.unsupported.message }
        return nil
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func refresh() {
        reduceMotion = readsReduceMotion()
        model.refresh()
    }

    private func open(_ destination: AnimationSettingsDestination) {
        navigationMessage = destination.message(for: destination.openInSystemSettings())
    }
}
