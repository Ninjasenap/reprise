import Foundation
import Observation

/// Observable theme state. Memory changes only after the store has accepted a write.
@MainActor
@Observable
final class ThemeLibrary {
    /// Only the packaged app reads the user's database. Tests and unbundled tools always
    /// get the default theme. Loading never creates or modifies files.
    static let shared: ThemeLibrary = {
        let packaged = Bundle.main.bundleIdentifier == "se.ninjasenap.Reprise"
        let library = ThemeLibrary(directory: packaged
            ? URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true) : nil)
        library.reload()
        return library
    }()

    private(set) var state = ThemeState.initial
    private(set) var loadError: ThemeFailure?
    @ObservationIgnored private let store: ThemeStore?

    /// Performs no I/O. Call `reload` to read saved themes.
    init(directory: URL?) {
        store = directory.map(ThemeStore.init(directory:))
    }

    var current: DialTheme { state.current }

    /// Keeps the last usable state on failure.
    func reload() {
        guard let store else { return }
        do {
            state = try store.load() ?? .initial
            loadError = nil
        } catch {
            loadError = error as? ThemeFailure ?? .unsafeStorage
        }
    }

    func select(_ id: String) throws {
        var next = state
        next.selected = id
        try commit(next)
    }

    /// Adds or updates a custom theme and selects it.
    func save(_ draft: DialTheme) throws {
        let theme = draft.trimmed
        guard !theme.isPreset, state.issues(for: theme).isEmpty else { throw ThemeFailure.invalid }
        var next = state
        if let index = next.custom.firstIndex(where: { $0.id == theme.id }) {
            next.custom[index] = theme
        } else {
            guard next.custom.count < ThemeState.maximumThemes else { throw ThemeFailure.limit }
            next.custom.append(theme)
        }
        next.selected = theme.id
        try commit(next)
    }

    /// Deleting the selected theme returns to the default.
    func delete(_ id: String) throws {
        var next = state
        next.custom.removeAll { $0.id == id }
        if next.selected == id, !DialTheme.presets.contains(where: { $0.id == id }) {
            next.selected = DialTheme.reprise.id
        }
        try commit(next)
    }

    private func commit(_ next: ThemeState) throws {
        guard next != state else { return }
        guard next.isValid else { throw ThemeFailure.invalid }
        guard let store else { throw ThemeFailure.unavailable }
        try store.save(next, replacing: state)
        state = next
        loadError = nil
    }
}
