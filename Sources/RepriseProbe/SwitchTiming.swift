import AppKit
import ApplicationServices
import RepriseMac

/// Time only this process's windows. Never activate another app or inspect a user's windows.
@MainActor
enum SwitchTiming {
    private static func pump() {
        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.006),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        NSApp.updateWindows()
    }

    private static func measured(_ operation: () throws -> Void) throws -> Int {
        let start = ContinuousClock.now
        try operation()
        let duration = (ContinuousClock.now - start).components
        return Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
    }

    static func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        guard let visible = NSScreen.main?.visibleFrame else { throw ProbeError("No screen") }
        let windows = [0, 1].map { index in
            let rect = CGRect(x: visible.minX + 4 + CGFloat(index * 174), y: visible.minY + 4,
                              width: 168, height: 80)
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .miniaturizable, .resizable, .closable],
                                  backing: .buffered, defer: false)
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false
            window.title = "Reprise · Test"
            window.orderBack(nil)
            return window
        }
        defer { windows.forEach { $0.close() } }
        let owner = AXUIElementCreateApplication(getpid())
        let frames = windows.map(\.frame)
        for _ in 0..<24 { pump() }
        var values: CFTypeRef?
        guard AXUIElementCopyAttributeValue(owner, kAXWindowsAttribute as CFString, &values) == .success,
              let handles = values as? [AXUIElement], handles.count == 2,
              !CFEqual(handles[0], handles[1]) else { throw ProbeError("Two local handles required") }
        func verify(_ handle: AXUIElement) throws {
            var pid: pid_t = -1
            try require(AXUIElementGetPid(handle, &pid) == .success && pid == getpid(), "Wrong test process")
        }
        for handle in handles { try verify(handle) }
        guard let top = NSScreen.screens.first?.frame.maxY else { throw ProbeError("Missing display") }
        do {
            let cost = try measured { try ManagedWindow.verifySurfaces(pid: getpid(), frames: frames, primaryTop: top) }
            print("Exact surface check passed, ms · \(cost)")
        } catch { print("Exact surface check declined the fixture") }
        let docks = WindowDock.localFixtures(handles, pause: pump)
        func setHidden(_ hidden: Bool) throws {
            try verify(owner)
            let result = AXUIElementSetAttributeValue(owner, kAXHiddenAttribute as CFString,
                hidden ? kCFBooleanTrue : kCFBooleanFalse)
            try require(result == .success, "Application visibility unavailable")
            let end = ContinuousClock.now + .seconds(1)
            while app.isHidden != hidden && ContinuousClock.now < end { pump() }
            try require(app.isHidden == hidden, "Unexpected application state")
        }
        let fast = try measured { try setHidden(true); try setHidden(false) }
        print("Own application AX hide and reveal, round trip ms · \(fast)")
        let serial = try measured {
            for target in [true, false] {
                for (index, dock) in docks.enumerated() {
                    try dock.setMinimized(target, verifyOwner: { try verify(handles[index]) }, pause: pump)
                }
                try require(windows.allSatisfy { $0.isMiniaturized == target }, "Serial visibility mismatch")
            }
        }
        print("Serial Dock round trip for two windows, ms · \(serial)")
        let batch = try measured {
            for target in [true, false] {
                let completions = try docks.enumerated().compactMap { index, dock in
                    try dock.beginMinimized(target, verifyOwner: { try verify(handles[index]) })
                }
                try require(completions.count == 2, "Fixture changed before write")
                #if DEBUG
                print("AX setter durations", docks.compactMap(\.lastWriteDuration))
                #endif
                for complete in completions { try complete() }
                try require(windows.allSatisfy { $0.isMiniaturized == target }, "Batch visibility mismatch")
            }
        }
        print("Batched Dock round trip for two windows, ms · \(batch)")
        var writable = DarwinBoolean(false)
        let hiddenStatus = AXUIElementIsAttributeSettable(handles[0], kAXHiddenAttribute as CFString, &writable)
        print("Individual window AXHidden writable · \(hiddenStatus == .success && writable.boolValue)")
        try require(windows.map(\.frame) == frames && !app.isHidden, "Original layout not restored")
        print("PASS · Local visibility and frame check")
    }
}
