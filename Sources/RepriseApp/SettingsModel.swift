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
    /// What the message reports. It gives the foot of the window its symbol, as it gives a notice one.
    private(set) var kind = StatusNotice.Kind.neutral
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

    func report(_ text: String, _ kind: StatusNotice.Kind = .neutral) {
        message = text
        self.kind = kind
        // A refusal here was a dialog before, which VoiceOver reads. The foot of the window is silent, so say it.
        guard kind == .failure || kind == .warning else { return }
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
    }

    func run(_ expected: Token, _ action: (AppDelegate) throws -> Void) {
        message = nil
        kind = .neutral
        // Always show the actual state afterwards, also when nothing was saved.
        defer { refresh() }
        guard !owner.opening else { return report("Inget ändrades. Vänta tills öppningen är klar.", .failure) }
        guard token == expected else {
            return report("Något har ändrats. Kontrollera valet och försök igen.", .failure)
        }
        owner.performFromSettings(action)
        owner.updateLabel()
    }

    func leave(_ action: @escaping (AppDelegate) throws -> Void) {
        followup = action
        close()
    }
}
