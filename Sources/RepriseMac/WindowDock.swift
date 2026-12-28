import ApplicationServices
import Foundation

/// One policy per retained window. AppKit can expose a minimized standard window
/// as AXDialog. This exception is strictly for restoring our own preceding hide.
struct DockPolicy {
    private(set) var pendingRestore = false
    private(set) var observedHide = false

    mutating func recordWrite(minimizing: Bool, status: AXError) {
        if minimizing {
            pendingRestore = status == .success || status == .cannotComplete
            observedHide = false
        }
    }

    mutating func confirmed(minimized: Bool) {
        observedHide = minimized && pendingRestore
        if !minimized { pendingRestore = false }
    }

    mutating func observe(minimized: Bool) {
        // A visible read immediately after a timeout cannot rule out a late hide.
        if minimized || observedHide { confirmed(minimized: minimized) }
    }

    func permits(minimizing: Bool, isMinimized: Bool, subrole: String, fullScreen: Bool) -> Bool {
        guard !fullScreen, minimizing != isMinimized else { return false }
        if subrole == kAXStandardWindowSubrole { return true }
        return pendingRestore && !minimizing && isMinimized && subrole == kAXDialogSubrole
    }
}

/// Production supplies a live process and permission check. The local probe
/// exercises the identical adapter on its own two AppKit windows.
@MainActor
package final class WindowDock {
    private let element: AXUIElement
    private let pid: pid_t
    private var policy = DockPolicy()
    /// Weak, so dropping a finish closure abandons its confirmation.
    private weak var active: DockFinish?
    #if DEBUG
    /// Only the synchronous AX setter, excluding checks, readback and polling.
    package private(set) var lastWriteDuration: Duration?
    #endif

    private let queue: DockConfirmationQueue

    package init(element: AXUIElement, pid: pid_t) {
        self.element = element
        self.pid = pid
        queue = .shared
    }

    /// The probe's own AppKit windows need their local event loop while waiting.
    package static func localFixtures(_ handles: [AXUIElement], pause: @escaping @MainActor () -> Void) -> [WindowDock] {
        let local = DockConfirmationQueue(pause: pause)
        return handles.map { WindowDock(element: $0, local: local) }
    }

    private init(element: AXUIElement, local: DockConfirmationQueue) {
        self.element = element
        self.pid = getpid()
        queue = local
    }

    func observe(minimized: Bool) {
        policy.observe(minimized: minimized)
    }

    package func setMinimized(_ value: Bool, verifyOwner: () throws -> Void,
                              pause: () -> Void = { Thread.sleep(forTimeInterval: 0.006) }) throws {
        if try needsWrite(value, verifyOwner: verifyOwner) {
            try DockConfirmation.change(to: value, verifyOwner: { try verify(verifyOwner) },
                                        write: { write(value) },
                                        read: { try readState(restoring: !value) },
                                        pause: pause)
        }
        policy.confirmed(minimized: value)
    }

    /// Nil means another actor already changed the state before we could write.
    /// The caller must not claim ownership of that change.
    package func beginMinimized(
        _ value: Bool, verifyOwner: @escaping @MainActor () throws -> Void
    ) throws -> (@MainActor () throws -> Void)? {
        let verify: @MainActor () throws -> Void = {
            try self.verify { try verifyOwner() }
        }
        guard try needsWrite(value, verifyOwner: { try verifyOwner() }) else {
            policy.confirmed(minimized: value)
            return nil
        }
        let finish = try queue.begin(
            to: value, verifyOwner: verify,
            write: { self.write(value) },
            read: { try self.readState(restoring: !value) })
        active = finish
        return {
            try finish.run()
            self.policy.confirmed(minimized: value)
        }
    }

    private func verify(_ verifyOwner: () throws -> Void) throws {
        try verifyOwner()
        var actual: pid_t = 0
        guard pid > 0, AXUIElementGetPid(element, &actual) == .success, actual == pid else {
            throw DockConfirmation.Failure.invalidValue
        }
    }

    /// Returns false if the window is already in the requested state.
    private func needsWrite(_ value: Bool, verifyOwner: () throws -> Void) throws -> Bool {
        // Never overlap two changes to the same window.
        if let active, active.isPending { throw DockConfirmation.Failure.invalidValue }
        #if DEBUG
        lastWriteDuration = nil
        #endif
        try verify(verifyOwner)
        guard try sample(kAXRoleAttribute) as? String == kAXWindowRole,
              let minimized = try boolean(kAXMinimizedAttribute) else { throw DockConfirmation.Failure.invalidValue }
        if minimized == value {
            try validateUnchanged(minimized: minimized)
            return false
        }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &writable) == .success,
              writable.boolValue, let subrole = try sample(kAXSubroleAttribute) as? String,
              let full = try boolean("AXFullScreen"),
              policy.permits(minimizing: value, isMinimized: minimized, subrole: subrole, fullScreen: full),
              try boolean(kAXMinimizedAttribute) == minimized else { throw DockConfirmation.Failure.invalidValue }
        return true
    }

    /// A visible window is inconclusive while our own unconfirmed hide may still land.
    private func validateUnchanged(minimized: Bool) throws {
        if !minimized && policy.pendingRestore && !policy.observedHide {
            throw DockConfirmation.Failure.timeout
        }
    }

    private func write(_ value: Bool) -> AXError {
        #if DEBUG
        let start = ContinuousClock.now
        #endif
        let status = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                                  value ? kCFBooleanTrue : kCFBooleanFalse)
        #if DEBUG
        lastWriteDuration = start.duration(to: .now)
        #endif
        policy.recordWrite(minimizing: value, status: status)
        return status
    }

    private func readState(restoring: Bool) throws -> Bool? {
        guard let role = try sample(kAXRoleAttribute) else { return nil }
        guard role as? String == kAXWindowRole else { throw DockConfirmation.Failure.invalidValue }
        let result = try boolean(kAXMinimizedAttribute)
        if result == false && restoring {
            // AppKit may update the subrole after the Dock reports visible.
            guard try sample(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  try boolean("AXFullScreen") == false else { return nil }
        }
        return result
    }

    private func sample(_ key: String) throws -> CFTypeRef? {
        var raw: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, key as CFString, &raw)
        return try DockConfirmation.sample(status, raw)
    }

    private func boolean(_ key: String) throws -> Bool? {
        guard let raw = try sample(key) else { return nil }
        guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let flag = raw as? Bool else {
            throw DockConfirmation.Failure.invalidValue
        }
        return flag
    }
}
