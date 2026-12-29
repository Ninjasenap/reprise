import AppKit
import ApplicationServices

/// Reports that one application may have changed its focused window, or minimized one. Reads no window, title or input.
@MainActor
package final class FocusWatch {
    /// The argument is true when a window has come back from the Dock.
    private let changed: (Bool) -> Void
    private let minimized: () -> Void
    private var observer: AXObserver?
    package private(set) var pid: pid_t?

    private static let notifications = [
        kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowDeminiaturizedNotification,
        kAXWindowMiniaturizedNotification
    ]

    package init(minimized: @escaping () -> Void, changed: @escaping (Bool) -> Void) {
        self.minimized = minimized
        self.changed = changed
    }

    func report(_ notification: String) {
        if notification == kAXWindowMiniaturizedNotification { minimized() } else {
            changed(notification == kAXWindowDeminiaturizedNotification)
        }
    }

    /// Watches only the given application. False if it did not answer, so that the caller can ask again.
    @discardableResult
    package func follow(_ app: NSRunningApplication?) -> Bool {
        guard let app, ManagedWindow.trusted, !app.isTerminated, app.processIdentifier > 0,
              app.processIdentifier != getpid() else { stop(); return true }
        guard app.processIdentifier != pid else { return true }
        stop()
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, name, context in
            guard let context else { return }
            let name = name as String
            // The source is on the main run loop.
            MainActor.assumeIsolated { Unmanaged<FocusWatch>.fromOpaque(context).takeUnretainedValue().report(name) }
        }
        guard AXObserverCreate(app.processIdentifier, callback, &created) == .success, let created else { return false }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var added = false
        for name in Self.notifications {
            let status = AXObserverAddNotification(created, element, name as CFString, context)
            added = added || status == .success
            // An app that does not answer must not cost one timeout per notification.
            if status == .cannotComplete { break }
        }
        guard added else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        pid = app.processIdentifier
        return true
    }

    /// Must be called before the watch is released.
    package func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        pid = nil
    }

    isolated deinit { stop() }
}

/// How much the user has clicked and typed. Counts and time only, never which key or where.
package struct InputCount: Equatable, Sendable {
    package let presses: UInt32
    package let secondsSince: Double

    package init(presses: UInt32, secondsSince: Double) {
        self.presses = presses
        self.secondsSince = secondsSince
    }

    private static let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]

    package static func current() -> InputCount {
        InputCount(
            presses: types.reduce(0) {
                $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
            },
            secondsSince: types.map {
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
            }.min() ?? .infinity
        )
    }
}
