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
        case excludedSet, perWindowWrite
        case action(String), changedDespiteError(String), readback(String)
    }

    /// Private child argument valid only after a project label.
    private static let hiddenMarker = "app-hidden"

    private enum State: UInt8 { case visible, minimized, hidden }

    /// Catch even a brief miniaturization between two passes of the child event loop.
    @MainActor private final class Watcher: NSObject, NSWindowDelegate {
        private(set) var attempted = false
        func windowWillMiniaturize(_ notification: Notification) { attempted = true }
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
        let marker = CommandLine.arguments.dropFirst(4).first
        guard CommandLine.arguments.count <= 5,
              marker == nil || (project != nil && marker == hiddenMarker) else { throw Failure.fixtureParent }
        let fast = marker != nil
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
        let watcher = fast ? Watcher() : nil
        if let watcher { window.delegate = watcher }
        window.tabbingMode = .disallowed
        window.title = "Reprise · Fönstertest"
        window.setFrame(frame, display: true)
        let editor = NSTextView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
        let draft = "Utkast för fönstertest" + (project.map { " " + $0 } ?? "")
        // Disable editing first because setting text can create an offscreen AppKit input window.
        editor.isEditable = false
        editor.isSelectable = false
        editor.string = draft
        window.contentView = editor
        window.isDocumentEdited = true
        window.makeKeyAndOrderFront(nil)
        app.activate()

        let number = window.windowNumber
        var reported: State?
        let deadline = ContinuousClock.now + .seconds(50)
        while getppid() == parent && !launcher.isTerminated && ContinuousClock.now < deadline {
            guard window.contentView === editor, editor.string == draft, window.isDocumentEdited else {
                throw Failure.draft
            }
            // Only the two-project fixture has a private output pipe. Confirm
            // each observed state change independently of the parent's AX reads.
            if project != nil {
                let state: State = fast ? (app.isHidden ? .hidden : .visible)
                                        : (window.isMiniaturized ? .minimized : .visible)
                // The fast fixture must never miniaturize and keeps its identity even while hidden.
                if fast && (window.isMiniaturized || watcher?.attempted == true) { throw Failure.perWindowWrite }
                if fast || (state == .visible && window.isVisible) {
                    guard number > 0, window.windowNumber == number, window.frame == frame,
                          window.title == "Reprise · Fönstertest" else { throw Failure.identity }
                }
                if (state != .visible || window.isVisible) && state != reported {
                    try FileHandle.standardOutput.write(contentsOf: Data([state.rawValue]))
                    reported = state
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

    private static func launch(_ executable: URL, project: String? = nil, fast: Bool = false) throws -> Process {
        let child = Process()
        child.executableURL = executable
        child.arguments = ["--fixture-window", String(getpid())] + (project.map { [$0] } ?? [])
            + (project != nil && fast ? [hiddenMarker] : [])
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

    /// `fast` requires the production whole-app path for every transition.
    static func switchProjects(fast: Bool = false) throws {
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard let executable = Bundle.main.executableURL else { throw Failure.executable }
        let deadline = ContinuousClock.now + .seconds(40)
        let group = WindowGroup<ManagedWindow>()
        let visibility = WorkspaceVisibility<ManagedWindow>()
        let projects = [UUID(), UUID()]
        var children: [Process] = []
        var originals: [(window: ManagedWindow, frame: CGRect)] = []
        defer { for child in children where child.isRunning { child.terminate() } }
        for (index, label) in ["A", "B"].enumerated() {
            let child = try launch(executable, project: label, fast: fast)
            children.append(child)
            let (window, frame) = try focusedChild(child, executable: executable)
            originals.append((window, frame))
            group.bind(window, to: projects[index])
        }
        guard children[0].processIdentifier != children[1].processIdentifier,
              !originals[0].window.same(as: originals[1].window),
              originals[0].frame != originals[1].frame else { throw Failure.identity }

        var previous: [State?] = [nil, nil]
        func verify(active: Int?) throws {
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
            guard group.all.count == 2 else { throw Failure.identity }
            for (index, original) in originals.enumerated() {
                let child = children[index], window = original.window
                let state: State = active == nil || active == index ? .visible : (fast ? .hidden : .minimized)
                guard child.isRunning else { throw Failure.childExited }
                guard group.owner(of: window) == projects[index],
                      group.windows(in: projects[index]).first === window else { throw Failure.identity }
                if previous[index] != state {
                    try confirm(child, state: state)
                    previous[index] = state
                }
                if fast {
                    guard try window.applicationHidden() == (state == .hidden) else { throw Failure.readback("app hidden") }
                }
                let minimized = state == .minimized
                guard try window.minimized() == minimized,
                      try minimized || window.frame() == original.frame else { throw Failure.readback("switch") }
            }
            guard children.allSatisfy(\.isRunning) else { throw Failure.childExited }
            guard ContinuousClock.now < deadline else { throw Failure.timeout }
        }

        var confirmedWrites = 0
        var refusedWrites = 0
        var timings: [Duration] = []
        let read: (ManagedWindow) throws -> Bool = { try $0.minimizedForSwitch() }
        let write: (ManagedWindow, Bool) throws -> Void = { window, minimized in
            // The group may recover from a throwing setter, so count refusals too.
            if fast {
                refusedWrites += 1
                throw Failure.perWindowWrite
            }
            try window.setMinimized(minimized)
            confirmedWrites += 1
        }
        try verify(active: nil)
        for index in [0] + Array(repeating: [1, 0], count: 5).joined() {
            var committed = false
            if fast {
                // The order alternates from B, so the outgoing project is always the other one.
                let outgoing = 1 - index
                let expected: Set<ObjectIdentifier> = [ObjectIdentifier(originals[outgoing].window)]
                let started = ContinuousClock.now
                try visibility.transition(group: group, from: projects[outgoing], to: projects[index]) { excluded in
                    guard excluded == expected else { throw Failure.excludedSet }
                    try group.transitionBatched(to: projects[index], excluding: excluded, read: read,
                                                begin: { _, _ in
                                                    refusedWrites += 1
                                                    throw Failure.perWindowWrite
                                                }, write: write) { committed = true }
                }
                timings.append(ContinuousClock.now - started)
                guard refusedWrites == 0 else { throw Failure.perWindowWrite }
            } else {
                try group.transition(to: projects[index], read: read, write: write) { committed = true }
            }
            guard committed else { throw Failure.action("switch") }
            if !fast { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35)) }
            try verify(active: index)
        }
        if fast {
            guard visibility.release() == 0 else { throw Failure.release }
        }
        // The baseline needs one initial hide, ten two-window switches and one release.
        // Recovery can accept a throwing setter after a good readback. This test
        // cannot. Fast mode must never have written to an individual window.
        guard group.releaseAll(read: read, write: write) == 0, refusedWrites == 0,
              confirmedWrites == (fast ? 0 : 22) else { throw Failure.release }
        if !fast { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35)) }
        try verify(active: nil)
        for child in children { child.terminate() }
        let stopped = ContinuousClock.now + .seconds(3)
        while children.contains(where: \.isRunning) && ContinuousClock.now < stopped {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        guard !children.contains(where: \.isRunning) else { throw Failure.cleanup }
        if fast {
            // The first transition is setup. Only the ten cycle switches count.
            let switches = Array(timings.dropFirst())
            guard switches.count == 10, let worst = switches.max() else { throw Failure.action("timing") }
            let average = switches.reduce(Duration.zero, +) / 10
            let unit = Duration.milliseconds(1)
            print(String(format: "Fast switch · 10 visibility transactions · average %.1f ms · worst %.1f ms",
                         average / unit, worst / unit))
            print("PASS · Five fast A → B → A cycles and release preserved both fixtures without minimizing.")
        } else {
            print("PASS · Five A → B → A cycles and release preserved both fixture identities, frames and drafts.")
        }
    }

    private static func confirm(_ child: Process, state: State) throws {
        guard let pipe = child.standardOutput as? Pipe else { throw Failure.launch }
        let reader = pipe.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 1500) == 1, descriptor.revents & Int16(POLLIN) != 0,
              try reader.read(upToCount: 1) == Data([state.rawValue])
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
