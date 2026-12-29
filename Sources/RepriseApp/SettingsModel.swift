import AppKit
import Observation

/// Connects the settings tabs with the app. The tabs read the app's state directly, and `pass` tells them when to read again.
@MainActor
@Observable
final class SettingsModel {
    /// What a visible choice was based on. A choice made on anything else is refused, as in the menu.
    struct Token: Equatable {
        let visit: UUID
        let revision: Int64
        let displays: UInt64
    }

    @ObservationIgnored let owner: AppDelegate
    @ObservationIgnored let screen: NSScreen?
    @ObservationIgnored var close: () -> Void = {}
    /// Runs when the panel has closed.
    @ObservationIgnored private(set) var followup: ((AppDelegate) throws -> Void)?
    private(set) var message: String?
    private(set) var pass = 0

    init(owner: AppDelegate, screen: NSScreen?) {
        self.owner = owner
        self.screen = screen
    }

    var desktop: Desktop {
        _ = pass
        return owner.desktop
    }

    var token: Token {
        Token(visit: desktop.visit, revision: desktop.revision, displays: owner.displayGeneration)
    }

    var canUndo: Bool { desktop.canUndoConfiguration }

    func refresh() { pass &+= 1 }

    func report(_ text: String) { message = text }

    func run(_ expected: Token, _ action: (AppDelegate) throws -> Void) {
        message = nil
        // Always show the actual state afterwards, also when nothing was saved.
        defer { refresh() }
        guard !owner.opening else { return report("Inget ändrades. Vänta tills öppningen är klar.") }
        guard token == expected else { return report("Något har ändrats. Kontrollera valet och försök igen.") }
        owner.performFromSettings(action)
        owner.updateLabel()
    }

    func leave(_ action: @escaping (AppDelegate) throws -> Void) {
        followup = action
        close()
    }
}
