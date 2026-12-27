import AppKit
import RepriseCore
import RepriseMac

/// Opt-in local fixture. No global selection, simulated input or permission requests.
@MainActor
enum WindowCheck {
    private enum Failure: Error {
        case permission, unavailable, focusTimeout, placement, restoration, minimization, cleanup
    }

    static func host() throws {
        let parent = getppid()
        guard parent > 1, let screen = NSScreen.main else { throw Failure.unavailable }
        let visible = screen.visibleFrame
        let frame = CGRect(x: floor(visible.midX - 210), y: floor(visible.midY - 135),
                           width: 420, height: 270)
        guard visible.contains(frame) else { throw Failure.unavailable }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.tabbingMode = .disallowed
        window.title = "Reprise · Fönstertest"
        window.setFrame(frame, display: true)
        let editor = NSTextView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
        editor.string = "Utkast för fönstertest"
        editor.isEditable = false
        editor.isSelectable = false
        window.contentView = editor
        window.isDocumentEdited = true
        window.makeKeyAndOrderFront(nil)
        app.activate()

        let deadline = ContinuousClock.now + .seconds(50)
        while getppid() == parent && ContinuousClock.now < deadline {
            // Dispatch only AppKit events already queued for this process.
            autoreleasepool {
                if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05),
                                             inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
                app.updateWindows()
            }
        }
    }

    static func run() throws {
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard let executable = Bundle.main.executableURL else { throw Failure.unavailable }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--fixture-window"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }

        let window = try focusedChild(child, executable: executable)
        let original = try window.frame()
        let target = original.insetBy(dx: 36, dy: 24)
        try window.place(target)
        guard try window.frame() == target else { throw Failure.placement }
        try window.place(original)
        guard try window.frame() == original else { throw Failure.restoration }
        for state in [true, false] {
            try window.setMinimized(state)
            guard try window.minimized() == state else { throw Failure.minimization }
        }
        guard child.isRunning, try window.frame() == original else { throw Failure.restoration }

        child.terminate()
        let deadline = ContinuousClock.now + .seconds(3)
        while child.isRunning && ContinuousClock.now < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        guard !child.isRunning else { throw Failure.cleanup }
        print("PASS · ManagedWindow placed, restored, minimized and unminimized its own fixture window.")
    }

    private static func focusedChild(_ child: Process, executable: URL) throws -> ManagedWindow {
        let pid = child.processIdentifier
        let deadline = ContinuousClock.now + .seconds(10)
        while child.isRunning && ContinuousClock.now < deadline {
            guard ManagedWindow.trusted else { throw Failure.permission }
            if let app = NSRunningApplication(processIdentifier: pid), app.processIdentifier == pid,
               app.executableURL?.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath(),
               let window = try? ManagedWindow.focused(in: app, fixture: child), child.isRunning {
                return window
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        throw Failure.focusTimeout
    }
}
