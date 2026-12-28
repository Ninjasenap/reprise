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

    package init(element: AXUIElement, pid: pid_t) {
        self.element = element
        self.pid = pid
    }

    func observe(minimized: Bool) {
        policy.observe(minimized: minimized)
    }

    package func setMinimized(_ value: Bool, verifyOwner: () throws -> Void,
                              pause: () -> Void = { Thread.sleep(forTimeInterval: 0.02) }) throws {
        func verify() throws {
            try verifyOwner()
            var actual: pid_t = 0
            guard pid > 0, AXUIElementGetPid(element, &actual) == .success, actual == pid else {
                throw DockConfirmation.Failure.invalidValue
            }
        }
        try verify()
        guard try sample(kAXRoleAttribute) as? String == kAXWindowRole,
              let minimized = try boolean(kAXMinimizedAttribute) else { throw DockConfirmation.Failure.invalidValue }
        if minimized == value {
            if !minimized && policy.pendingRestore && !policy.observedHide {
                throw DockConfirmation.Failure.timeout
            }
            policy.confirmed(minimized: minimized)
            return
        }
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXMinimizedAttribute as CFString, &writable) == .success,
              writable.boolValue, let subrole = try sample(kAXSubroleAttribute) as? String,
              let full = try boolean("AXFullScreen"),
              policy.permits(minimizing: value, isMinimized: minimized, subrole: subrole, fullScreen: full),
              try boolean(kAXMinimizedAttribute) == minimized else { throw DockConfirmation.Failure.invalidValue }

        try DockConfirmation.change(to: value, verifyOwner: verify, write: {
            let status = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                                       value ? kCFBooleanTrue : kCFBooleanFalse)
            policy.recordWrite(minimizing: value, status: status)
            return status
        }, read: {
            guard let role = try sample(kAXRoleAttribute) else { return nil }
            guard role as? String == kAXWindowRole else { throw DockConfirmation.Failure.invalidValue }
            let result = try boolean(kAXMinimizedAttribute)
            if result == false && !value {
                // AppKit may update the subrole after the Dock reports visible.
                guard try sample(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                      try boolean("AXFullScreen") == false else { return nil }
            }
            return result
        }, pause: pause)
        policy.confirmed(minimized: value)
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
