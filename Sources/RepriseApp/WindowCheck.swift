#if DEBUG
import AppKit
import RepriseCore
import RepriseMac

/// Opt-in local fixture. No global selection, simulated input or permission requests.
@MainActor
enum WindowCheck {
    private enum Failure: Error {
        case permission, executable, launch, fixtureParent, display, displaySize, cleanup
        case registration, identity, focus, initialFrame, childExited, draft, timeout, release
        case action(String), changedDespiteError(String), readback(String)
    }

    static func host() throws {
        let parent = getppid()
        guard parent > 1, CommandLine.arguments.dropFirst(2).first == String(parent),
              let executable = Bundle.main.executableURL,
              let launcher = NSRunningApplication(processIdentifier: parent), !launcher.isTerminated,
              launcher.executableURL?.resolvingSymlinksInPath() == executable.resolvingSymlinksInPath()
        else { throw Failure.fixtureParent }
        let project = CommandLine.arguments.dropFirst(3).first
        if let project, project != "A" && project != "B" { throw Failure.fixtureParent }
        guard let screen = NSScreen.main else { throw Failure.display }
        let visible = screen.visibleFrame
        let base = CGRect(x: floor(visible.midX - 210), y: floor(visible.midY - 135),
                          width: 420, height: 270)
        let frame = project == "B" ? base.insetBy(dx: 24, dy: 16) : base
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
        let draft = "Utkast för fönstertest" + (project.map { " " + $0 } ?? "")
        editor.string = draft
        editor.isEditable = false
        editor.isSelectable = false
        window.contentView = editor
        window.isDocumentEdited = true
        window.makeKeyAndOrderFront(nil)
        app.activate()

        let number = window.windowNumber
        var reported: Bool?
        let deadline = ContinuousClock.now + .seconds(50)
        while getppid() == parent && !launcher.isTerminated && ContinuousClock.now < deadline {
            guard window.contentView === editor, editor.string == draft, window.isDocumentEdited else {
                throw Failure.draft
            }
            // Only the two-project fixture has a private output pipe. Confirm
            // each observed state change independently of the parent's AX reads.
            if project != nil {
                let minimized = window.isMiniaturized
                if !minimized && window.isVisible {
                    guard number > 0, window.windowNumber == number, window.frame == frame,
                          window.title == "Reprise · Fönstertest" else { throw Failure.identity }
                }
                if (minimized || window.isVisible) && minimized != reported {
                    try FileHandle.standardOutput.write(contentsOf: Data([minimized ? 1 : 0]))
                    reported = minimized
                }
            }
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

    private static func launch(_ executable: URL, project: String? = nil) throws -> Process {
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--fixture-window", String(getpid())] + (project.map { [$0] } ?? [])
        if project != nil { child.standardOutput = Pipe() }
        do { try child.run() } catch { throw Failure.launch }
        return child
    }

    static func run() throws {
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard let executable = Bundle.main.executableURL else { throw Failure.executable }
        let child = try launch(executable)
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

    static func switchProjects() throws {
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard let executable = Bundle.main.executableURL else { throw Failure.executable }
        let deadline = ContinuousClock.now + .seconds(40)
        let group = WindowGroup<ManagedWindow>()
        let projects = [UUID(), UUID()]
        var children: [Process] = []
        var originals: [(window: ManagedWindow, frame: CGRect)] = []
        defer { for child in children where child.isRunning { child.terminate() } }
        for (index, label) in ["A", "B"].enumerated() {
            let child = try launch(executable, project: label)
            children.append(child)
            let (window, frame) = try focusedChild(child, executable: executable)
            originals.append((window, frame))
            group.bind(window, to: projects[index])
        }
        guard children[0].processIdentifier != children[1].processIdentifier,
              !originals[0].window.same(as: originals[1].window),
              originals[0].frame != originals[1].frame else { throw Failure.identity }

        var previous: [Bool?] = [nil, nil]
        func verify(active: Int?) throws {
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
            guard group.all.count == 2 else { throw Failure.identity }
            for (index, original) in originals.enumerated() {
                let child = children[index], window = original.window
                let minimized = active != nil && active != index
                guard child.isRunning else { throw Failure.childExited }
                guard group.owner(of: window) == projects[index],
                      group.windows(in: projects[index]).first === window else { throw Failure.identity }
                if previous[index] != minimized {
                    try confirm(child, minimized: minimized)
                    previous[index] = minimized
                }
                guard try window.minimized() == minimized,
                      try minimized || window.frame() == original.frame else { throw Failure.readback("switch") }
            }
            guard children.allSatisfy(\.isRunning) else { throw Failure.childExited }
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
        }

        var confirmedWrites = 0
        let read: (ManagedWindow) throws -> Bool = { try $0.minimized() }
        let write: (ManagedWindow, Bool) throws -> Void = { window, minimized in
            try window.setMinimized(minimized)
            confirmedWrites += 1
        }
        try verify(active: nil)
        for index in [0] + Array(repeating: [1, 0], count: 5).joined() {
            var committed = false
            try group.transition(to: projects[index], read: read, write: write) { committed = true }
            guard committed else { throw Failure.action("switch") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
            try verify(active: index)
        }
        // One initial hide, ten two-window switches and one release. Recovery
        // can accept a throwing setter after a good readback. This test cannot.
        guard group.releaseAll(read: read, write: write) == 0, confirmedWrites == 22 else { throw Failure.release }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        try verify(active: nil)
        for child in children { child.terminate() }
        let stopped = ContinuousClock.now + .seconds(3)
        while children.contains(where: \.isRunning) && ContinuousClock.now < stopped {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        guard !children.contains(where: \.isRunning) else { throw Failure.cleanup }
        print("PASS · Five A → B → A cycles and release preserved both fixture identities, frames and drafts.")
    }

    private static func confirm(_ child: Process, minimized: Bool) throws {
        guard let pipe = child.standardOutput as? Pipe else { throw Failure.launch }
        let reader = pipe.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 1500) == 1, descriptor.revents & Int16(POLLIN) != 0,
              try reader.read(upToCount: 1) == Data([minimized ? 1 : 0])
        else { throw Failure.readback("child state") }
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
        do { try action() } catch {
            // Only finite test stage labels and typed fixture/AX failures reach this path.
            print("Window check · \(stage) failed · \(error)")
            failed = true
        }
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
