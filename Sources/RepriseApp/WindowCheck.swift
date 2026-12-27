#if DEBUG
import AppKit
import RepriseCore
import RepriseMac

/// Opt-in local fixture. No global selection, simulated input or permission requests.
@MainActor
enum WindowCheck {
    private enum Failure: Error {
        case permission, executable, launch, fixtureParent, display, displaySize, cleanup
        case registration, identity, focus, initialFrame, childExited
        case action(String), changedDespiteError(String), readback(String)
    }

    static func host() throws {
        let parent = getppid()
        guard parent > 1, CommandLine.arguments.dropFirst(2).first == String(parent),
              let executable = Bundle.main.executableURL,
              let launcher = NSRunningApplication(processIdentifier: parent), !launcher.isTerminated,
              launcher.executableURL?.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath()
        else { throw Failure.fixtureParent }
        guard let screen = NSScreen.main else { throw Failure.display }
        let visible = screen.visibleFrame
        let frame = CGRect(x: floor(visible.midX - 210), y: floor(visible.midY - 135),
                           width: 420, height: 270)
        guard visible.contains(frame) else { throw Failure.displaySize }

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
        while getppid() == parent && !launcher.isTerminated && ContinuousClock.now < deadline {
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
        guard let executable = Bundle.main.executableURL else { throw Failure.executable }
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--fixture-window", String(getpid())]
        do { try child.run() } catch { throw Failure.launch }
        var terminating = false
        defer { if !terminating && child.isRunning { child.terminate() } }

        let (window, original) = try focusedChild(child, executable: executable)
        let target = original.insetBy(dx: 36, dy: 24)
        try check("place", child, action: { try window.place(target) },
                  read: { try window.frame() == target })
        try check("restore", child, action: { try window.place(original) },
                  read: { try window.frame() == original })
        try check("minimize", child, action: { try window.setMinimized(true) },
                  read: { try window.minimized() })
        try check("unminimize", child, action: { try window.setMinimized(false) },
                  read: { try !window.minimized() && window.frame() == original })

        terminating = true
        child.terminate()
        let deadline = ContinuousClock.now + .seconds(3)
        while child.isRunning && ContinuousClock.now < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        guard !child.isRunning else { throw Failure.cleanup }
        print("PASS · ManagedWindow placed, restored, minimized and unminimized its own fixture window.")
    }

    private static func focusedChild(_ child: Process, executable: URL) throws -> (ManagedWindow, CGRect) {
        let pid = child.processIdentifier
        let deadline = ContinuousClock.now + .seconds(10)
        var stage = Failure.registration
        while ContinuousClock.now < deadline {
            guard child.isRunning else { throw Failure.childExited }
            guard ManagedWindow.trusted else { throw Failure.permission }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            stage = .registration
            guard let app = NSRunningApplication(processIdentifier: pid), app.processIdentifier == pid else { continue }
            stage = .identity
            guard app.executableURL?.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath() else { continue }
            stage = .focus
            guard let window = try? ManagedWindow.focused(in: app, fixture: child) else { continue }
            stage = .initialFrame
            guard let original = try? window.frame() else { continue }
            // Wait for AppKit activation and the child's launch identity to settle before the first write.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
            guard child.isRunning, (try? window.frame()) == original, (try? window.minimized()) == false else { continue }
            return (window, original)
        }
        throw stage
    }

    /// Run each action once. A late Dock update is useful diagnostic evidence,
    /// but a throwing action must still fail the check.
    private static func check(_ stage: String, _ child: Process, action: () throws -> Void,
                              read: () throws -> Bool) throws {
        guard child.isRunning else { throw Failure.childExited }
        guard ManagedWindow.trusted else { throw Failure.permission }
        var failed = false
        do { try action() } catch { failed = true }
        let deadline = ContinuousClock.now + .seconds(3)
        var stableSince: ContinuousClock.Instant?
        while ContinuousClock.now < deadline {
            guard child.isRunning else { throw Failure.childExited }
            guard ManagedWindow.trusted else { throw Failure.permission }
            if (try? read()) == true {
                if let since = stableSince, ContinuousClock.now - since >= .milliseconds(300) {
                    if failed { throw Failure.changedDespiteError(stage) }
                    print("Window check · \(stage) confirmed")
                    return
                }
                if stableSince == nil { stableSince = ContinuousClock.now }
            } else {
                stableSince = nil
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        throw failed ? Failure.action(stage) : Failure.readback(stage)
    }
}
#endif
