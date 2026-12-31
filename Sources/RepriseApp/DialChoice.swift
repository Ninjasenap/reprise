import AppKit
import RepriseCore
import RepriseMac

/// A closed app chosen in the dial. Its window comes forward once it is linked, unless the user has done anything
/// else since.
struct AwaitedApp: Equatable {
    /// macOS counts a press up to 430 ms late, so the one that made the choice may not be counted yet.
    static let settling = Duration.milliseconds(500)

    let id = UUID()
    let appKey: AppKey
    let visit: UUID
    /// Clicks and key presses, also in the app itself. Nil until the choice's own press must have been counted.
    private(set) var presses: UInt32?

    init(appKey: AppKey, visit: UUID) {
        self.appKey = appKey
        self.visit = visit
    }

    mutating func settle(_ presses: UInt32) { if self.presses == nil { self.presses = presses } }

    func isStillWanted(_ key: AppKey, visit: UUID, presses: UInt32) -> Bool {
        appKey == key && self.visit == visit
            && (self.presses.map { $0 == presses } ?? true)
    }
}

extension AppDelegate {
    static func windowGone(_ name: String, switched: Bool) -> String {
        (switched ? "Arbetsytan byttes, men " : "") + "\(name) kunde inte tas fram. Fönstret kan ha stängts."
    }

    /// False if the window could not be shown. A failed switch throws and touches no window.
    static func reach(change: (() throws -> Void)?, inFront: () -> Bool, forward: () -> Bool) throws -> Bool {
        try change?()
        // The switch leaves windows in the Dock alone, and another window may have come first.
        return inFront() || forward()
    }

    /// Switches if needed and brings exactly this window forward, or opens the app if it is closed. Never picks
    /// another window instead.
    func choose(_ window: DialWindow, in workspace: UUID) throws {
        let switching = desktop.active.id != workspace
        awaitedApp = nil
        guard let handle = window.handle as? ManagedWindow else {
            guard let key = window.appKey else { throw Desktop.Problem.noWindow }
            if switching { try switchTo(workspace) }
            open(key, named: window.name)
            return
        }
        quietFocus()
        desktop.prefer(handle, in: workspace)
        let shown = try Self.reach(change: switching ? { try self.switchTo(workspace) } : nil,
                                   inFront: { handle.switchFocusConfirmed() },
                                   forward: { self.desktop.bringForward(handle) })
        if !shown { inform(Self.windowGone(window.name, switched: switching), switching ? .warning : .failure) }
        // The activation arrives afterwards and is no choice of its own.
        quietFocus()
        settleChoice()
    }

    /// Counts the click or key press that made the choice as part of it, once macOS has counted it. Until then no
    /// focus change is read as the user's.
    @discardableResult
    func settleChoice(after delay: Duration = AwaitedApp.settling,
                      input: @escaping @MainActor () -> InputCount = { .current() }) -> Task<Void, Never> {
        automaticLinks.pause(input: input)
        let choice = awaitedApp?.id
        return Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            let counted = input()
            minimizedLinks.gate.settle(counted)
            if awaitedApp?.id == choice { awaitedApp?.settle(counted.presses) }
        }
    }

    private func open(_ key: AppKey, named name: String, service: ResumeService = .shared) {
        awaitedApp = AwaitedApp(appKey: key, visit: desktop.visit)
        settleChoice()
        // The switch may already have asked for it, together with the workspace's other apps.
        guard !service.isOpening(key) else { return }
        guard LinkedCopies.running(key: key).isEmpty else {
            showWindow(of: key, named: name)
            return
        }
        inform("Öppnar \(name).")
        openLinkedApp(key, service: service)
    }

    /// Call when the windows of an app that Reprise opened have been linked here.
    func bringForwardIfAwaited(_ window: ManagedWindow, of key: AppKey) {
        guard let awaited = awaitedApp, awaited.appKey == key else { return }
        awaitedApp = nil
        guard awaited.isStillWanted(key, visit: desktop.visit, presses: InputCount.current().presses),
              desktop.isHere(window) else { return }
        quietFocus()
        if !desktop.bringForward(window) { inform(Self.windowGone(window.appName, switched: false), .failure) }
        quietFocus()
    }
}
