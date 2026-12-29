import AppKit
import ApplicationServices

/// Reports that a window of one of the given applications was minimized, whoever did it. Reads no title or input.
@MainActor
package final class MinimizeWatch {
    private struct Entry {
        let app: NSRunningApplication
        let observer: AXObserver
    }

    /// An application that does not answer is asked again a few times, then left alone.
    private static let attempts = 3

    /// The argument tells whether a window is the one that was minimized.
    private let minimized: (@escaping @MainActor (ManagedWindow) -> Bool) -> Void
    private var entries: [pid_t: Entry] = [:]
    private var refused: [pid_t: Int] = [:]

    package init(minimized: @escaping (@escaping @MainActor (ManagedWindow) -> Bool) -> Void) {
        self.minimized = minimized
    }

    /// Replaces the watched applications. Those already watched are not asked again.
    package func follow(_ apps: [NSRunningApplication]) {
        let wanted = apps.filter { !$0.isTerminated && $0.processIdentifier > 0 && $0.processIdentifier != getpid() }
        for (pid, entry) in entries where !wanted.contains(where: { $0.isEqual(entry.app) }) {
            remove(entry)
            entries[pid] = nil
        }
        refused = refused.filter { pid, _ in wanted.contains { $0.processIdentifier == pid } }
        guard ManagedWindow.trusted else { return }
        for app in wanted where entries[app.processIdentifier] == nil
            && refused[app.processIdentifier, default: 0] < Self.attempts {
            add(app)
        }
    }

    private func add(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, _, context in
            guard let context else { return }
            nonisolated(unsafe) let window = element
            // The source is on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<MinimizeWatch>.fromOpaque(context).takeUnretainedValue().report(window)
            }
        }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.3)
        guard AXObserverCreate(pid, callback, &created) == .success, let created,
              AXObserverAddNotification(created, element, kAXWindowMiniaturizedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success else {
            refused[pid, default: 0] += 1
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        entries[pid] = Entry(app: app, observer: created)
    }

    private func report(_ element: AXUIElement) {
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, entries[owner] != nil else { return }
        AXUIElementSetMessagingTimeout(element, 0.3)
        minimized { $0.matches(element, owner: owner) }
    }

    private func remove(_ entry: Entry) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(entry.observer), .commonModes)
    }

    /// Must be called before the watch is released.
    package func stop() {
        entries.values.forEach(remove)
        entries = [:]
        refused = [:]
    }

    isolated deinit { stop() }
}
