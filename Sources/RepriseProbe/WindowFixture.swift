import AppKit
import RepriseCore

/// Only the fixture host owns windows. A disposable child controls the session lifetime.
/// This deliberately makes no claim about recovery of uncooperative third-party apps.
@MainActor
enum WindowFixture {
    static func control() async throws {
        let ids = CommandLine.arguments.dropFirst(2).compactMap(Int.init)
        try require(ids.count == 2 && ids[0] != ids[1], "Expected two fixture IDs")
        var model = WorkspaceModel(named: "A")
        let a = model.active, b = model.create("B"), lifetime = UUID()
        let keys = ids.map { WorkspaceModel.WindowID(app: "fixture", processLifetime: lifetime, number: $0) }
        model.attach(keys[0])
        model.switchTo(b)
        model.attach(keys[1])
        for workspace in [a, b, a] {
            model.switchTo(workspace)
            guard model.visible.count == 1,
                  let active = keys.firstIndex(where: { model.visible.contains($0) }) else {
                throw ProbeError("Invalid simulated workspace membership")
            }
            try FileHandle.standardOutput.write(contentsOf: Data([UInt8(active)]))
        }
        try await Task.sleep(for: .seconds(15))
    }

    static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.main else { throw ProbeError("No desktop session") }
        let visible = screen.visibleFrame
        let band = CGRect(x: visible.midX - 360, y: visible.midY - 100, width: 720, height: 200)
        guard visible.contains(band) else { throw ProbeError("Display too small for fixture") }

        let frames = ZoneLayout.focus(in: band)
        try require(frames.count == 3, "Missing fixture zones")
        let windows = [frames[0], frames[2]].map { frame -> NSWindow in
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Reprise · Test"
            window.setFrame(frame, display: true)
            let field = NSTextView(frame: window.contentView!.bounds)
            field.string = "Utkast " + (frame == frames[0] ? "A" : "B")
            window.contentView = field
            window.orderFrontRegardless()
            return window
        }
        defer { windows.forEach { $0.close() } }
        let ids = windows.map(\.windowNumber)
        let saved = windows.map(\.frame)
        let originals = windows.map { ($0.contentView as? NSTextView)?.string }
        try require(Set(ids).count == 2 && originals == ["Utkast A", "Utkast B"],
                    "Expected distinct fixture windows")
        func onScreen() -> [Bool] {
            let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] ?? []
            let numbers = Set(entries.compactMap { row -> Int? in
                guard row[kCGWindowOwnerPID as String] as? Int32 == getpid() else { return nil }
                return row[kCGWindowNumber as String] as? Int
            })
            return ids.map { numbers.contains($0) }
        }
        func waitFor(_ expected: [Bool]) throws {
            let end = ProcessInfo.processInfo.systemUptime + 2
            repeat {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
                if onScreen() == expected { return }
            } while ProcessInfo.processInfo.systemUptime < end
            throw ProbeError("Window server did not confirm expected visibility")
        }
        try waitFor([true, true])
        let controller = Process()
        guard let binary = Bundle.main.executableURL else { throw ProbeError("No probe path") }
        controller.executableURL = binary
        controller.arguments = ["fixture-controller"]
        let commands = Pipe()
        controller.standardOutput = commands
        controller.arguments?.append(contentsOf: ids.map(String.init))
        try controller.run()
        defer { if controller.isRunning { controller.terminate() } }
        // A byte from the controller names the only visible window by fixture index.
        for expected in [0, 1, 0] {
            var descriptor = pollfd(fd: commands.fileHandleForReading.fileDescriptor,
                                    events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 3000) == 1,
                  let byte = try commands.fileHandleForReading.read(upToCount: 1)?.first,
                  Int(byte) == expected else { throw ProbeError("Missing or invalid visibility command") }
            let active = Int(byte)
            windows[1 - active].orderOut(nil)
            windows[active].orderFrontRegardless()
            try waitFor([active == 0, active == 1])
        }
        try require(controller.isRunning && onScreen() == [true, false], "Missing negative control")
        controller.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while controller.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        try require(!controller.isRunning && controller.terminationReason == .uncaughtSignal
                    && controller.terminationStatus == SIGTERM, "Expected controller loss")
        // The surviving fixture host restores its own windows on controller loss.
        windows.forEach { $0.orderFrontRegardless() }
        try waitFor([true, true])
        for (i, w) in windows.enumerated() {
            try require(w.frame == saved[i] && visible.contains(w.frame) && w.windowNumber == ids[i]
                        && (w.contentView as? NSTextView)?.string == originals[i],
                        "Recovery lost a window, frame or marker")
        }
        print("PASS W3 · Cooperative AppKit fixture A → B → A. Both windows and drafts recovered after child termination.")
    }
}
