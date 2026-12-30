import AppKit
import SwiftUI

/// The guide's window. An ordinary window and never a dialog: the menu, the dial and every shortcut keep working
/// beside it, which the last step needs. Reprise leaves its own windows out of every workspace, so the guide is
/// never linked, moved or put away.
@MainActor
final class FirstRunWindow: NSObject, NSWindowDelegate {
    static let shared = FirstRunWindow()
    static let title = "Kom igång med Reprise"

    private var window: NSWindow?
    private var model: FirstRunModel?
    /// Where the window was put when it opened. A window that the user has moved is left where it is.
    private var home: CGPoint?
    /// The app whose start opened the guide by itself. Its menu offers the guide until Reprise quits.
    private weak var guided: AppDelegate?

    /// Also while the guide is open, so that the menu leads back to a window that others cover.
    func offers(_ owner: AppDelegate) -> Bool { guided === owner || window != nil }

    /// Notes that this start is the first one, without showing anything.
    func offer(to owner: AppDelegate) { guided = owner }

    /// Brings the open guide in front of other windows. False when there is none.
    @discardableResult
    func bringForward() -> Bool {
        guard let window else { return false }
        Self.front(window)
        return true
    }

    func show(for owner: AppDelegate, atStart: Bool = false) {
        if atStart { offer(to: owner) }
        if bringForward() { return }
        let model = FirstRunModel(owner: owner)
        let window = Self.make(model)
        window.delegate = self
        model.close = { [weak window] in window?.close() }
        model.stepChanged = { [weak self] in self?.arrange(for: $0) }
        // System Settings is in front when the switch is flipped. The guide comes back into view without taking
        // the keyboard from it.
        model.accessGranted = { [weak window] in window?.orderFrontRegardless() }
        model.start()
        self.model = model
        self.window = window
        window.center()
        home = window.frame.origin
        Self.front(window)
    }

    /// Asked for from the settings, the guide opens just as Reprise gives the keyboard back to the app that was in
    /// front, and macOS can then refuse the activation. The window comes in front of the others all the same.
    private static func front(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// The last step is above other windows, and stands aside unless the user has put the guide somewhere.
    private func arrange(for step: FirstRun.Step) {
        guard let window else { return }
        window.level = Self.level(for: step)
        guard step.floats, window.frame.origin == home, let visible = window.screen?.visibleFrame else { return }
        let origin = FirstRun.aside(window.frame, in: visible)
        window.setFrame(NSRect(origin: origin, size: window.frame.size), display: true,
                        animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// Builds the window without showing it. Tests draw it this way.
    static func make(_ model: FirstRunModel) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: FirstRunView.size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.level = level(for: model.step)
        let host = NSHostingController(rootView: FirstRunView(model: model))
        // The window keeps the size that was measured against a small display.
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(FirstRunView.size)
        return window
    }

    static func level(for step: FirstRun.Step) -> NSWindow.Level { step.floats ? .floating : .normal }

    func windowWillClose(_ notification: Notification) {
        model?.stop()
        model = nil
        home = nil
        window?.delegate = nil
        window = nil
    }
}

extension AppDelegate {
    /// Opens the guide, or brings it forward when it is open.
    func showFirstRun(atStart: Bool = false) {
        FirstRunWindow.shared.show(for: self, atStart: atStart)
    }

    /// The menu's row for the guide. Only in the run that began with the guide, so the menu stays short for
    /// everyone else. The settings always offer it.
    func addFirstRun(to menu: NSMenu) {
        guard FirstRunWindow.shared.offers(self) else { return }
        add(FirstRunWindow.title + "…", to: menu) { $0.showFirstRun() }
            .image = NSImage(systemSymbolName: "list.number", accessibilityDescription: nil)
    }
}
