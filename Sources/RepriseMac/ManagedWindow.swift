import AppKit
import ApplicationServices

/// An exact, live window selected by the user. Never reacquire a lost window by title or frame.
@MainActor
public final class ManagedWindow {
    public static var trusted: Bool { AXIsProcessTrusted() }

    public let appName: String
    private let app: NSRunningApplication
    private let pid: pid_t
    private let launched: Date?
    private let fixture: Process?
    private let element: AXUIElement

    private enum Failure: String, LocalizedError {
        case permission = "Reprise saknar behörighet att styra fönster."
        case unavailable = "Det valda fönstret är inte tillgängligt."
        case unsupported = "Fönstret stöder inte den här åtgärden."
        case invalidFrame = "Placeringen ligger utanför den tillgängliga skärmytan."
        case unconfirmed = "Fönstret fick inte den begärda ändringen."

        var errorDescription: String? { rawValue }
    }

    private init(app: NSRunningApplication, pid: pid_t, launched: Date?, element: AXUIElement, fixture: Process?) {
        self.fixture = fixture
        self.app = app
        self.pid = pid
        self.launched = launched
        self.element = element
        appName = Self.displayName(app.localizedName)
    }

    nonisolated static func displayName(_ name: String?) -> String {
        guard let name, !name.isEmpty, name.utf8.count <= 256, name.count <= 64,
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              name.unicodeScalars.contains(where: {
                  !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint
              }) else { return "App" }
        return name
    }

    public static func focused(in app: NSRunningApplication) throws -> ManagedWindow {
        try focused(in: app, fixture: nil)
    }

    /// The test child is spawned directly, so LaunchServices may not know its launch date.
    /// Its original Process and the matching live NSRunningApplication must both survive.
    package static func focused(in app: NSRunningApplication, fixture: Process?) throws -> ManagedWindow {
        guard trusted else { throw Failure.permission }
        let pid = app.processIdentifier
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { throw Failure.unavailable }
        let launched = app.launchDate
        if let fixture {
            guard fixture.processIdentifier == pid, fixture.isRunning else { throw Failure.unavailable }
        } else if launched == nil { throw Failure.unavailable }
        let window = ManagedWindow(app: app, pid: pid, launched: launched,
                                   element: try focusedElement(pid), fixture: fixture)
        AXUIElementSetMessagingTimeout(window.element, 0.5)
        try window.requireStandardWindow()
        guard try !window.minimized() else { throw Failure.unsupported }
        return window
    }

    private static func focusedElement(_ pid: pid_t) throws -> AXUIElement {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.5)
        let raw = try read(kAXFocusedWindowAttribute, from: application)
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw Failure.unavailable }
        return raw as! AXUIElement
    }

    var appIsFrontmost: Bool {
        !app.isTerminated && NSWorkspace.shared.frontmostApplication?.isEqual(app) == true
    }

    /// Validate the original handle after other potentially slow checks. Never
    /// query the focused window of a different app if activation changed.
    package func stillFocused() -> Bool {
        guard appIsFrontmost, (try? requireStandardWindow()) != nil,
              (try? minimized()) == false, let focused = try? Self.focusedElement(pid),
              CFEqual(element, focused) else { return false }
        return sameProcess && appIsFrontmost
    }

    private var sameProcess: Bool {
        guard !app.isTerminated, app.processIdentifier == pid,
              let current = NSRunningApplication(processIdentifier: pid) else { return false }
        guard current.isEqual(app) else { return false }
        let child = fixture.map { $0.isRunning && $0.processIdentifier == pid }
        return Self.lifetimeMatches(launched, current: current.launchDate, childStillRunning: child)
    }

    // Only a retained child Process in the diagnostic harness can carry its own
    // lifetime proof. A normal window always requires a stable launch date.
    nonisolated static func lifetimeMatches(_ original: Date?, current: Date?, childStillRunning: Bool?) -> Bool {
        if let childStillRunning { return childStillRunning }
        return original != nil && original == current
    }

    public var alive: Bool {
        guard Self.trusted, sameProcess else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return false }
        return (try? Self.read(kAXRoleAttribute, from: element) as? String) == kAXWindowRole
    }

    /// A timeout or revoked permission is not proof of closure.
    public var closed: Bool {
        if app.isTerminated { return true }
        guard Self.trusted else { return false }
        var role: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .invalidUIElement
    }

    func belongs(to candidate: NSRunningApplication) -> Bool {
        candidate.isEqual(app) && candidate.processIdentifier == pid && candidate.launchDate == launched
    }

    func matches(_ candidate: AXUIElement, owner: pid_t) -> Bool {
        owner == pid && CFEqual(element, candidate) && alive
    }

    /// Ownership comparisons must not depend on two successful remote reads.
    /// A temporary AX timeout cannot turn a known window into an unowned one.
    public func same(as other: ManagedWindow) -> Bool {
        pid == other.pid && launched == other.launched && app.isEqual(other.app)
            && CFEqual(element, other.element)
    }

    public func frame() throws -> CGRect {
        guard alive else { throw Failure.unavailable }
        let position = try value(kAXPositionAttribute, .cgPoint)
        let size = try value(kAXSizeAttribute, .cgSize)
        var frame = CGRect.zero
        guard AXValueGetValue(position, .cgPoint, &frame.origin),
              AXValueGetValue(size, .cgSize, &frame.size), Self.valid(frame) else {
            throw Failure.unavailable
        }
        return try Self.flipped(frame, primaryTop: primaryTop())
    }

    public func place(_ frame: CGRect) throws {
        guard Self.valid(frame), NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) })
        else { throw Failure.invalidFrame }
        try requireStandardWindow()
        guard try !minimized() else { throw Failure.unsupported }
        let original = try self.frame()
        let top = try primaryTop()
        var target = Self.flipped(frame, primaryTop: top)
        let resize = target.size != original.size
        let move = target.origin != Self.flipped(original, primaryTop: top).origin
        if resize { try requireWritable(kAXSizeAttribute) }
        if move { try requireWritable(kAXPositionAttribute) }

        func setOrigin() throws {
            guard let point = AXValueCreate(.cgPoint, &target.origin) else { throw Failure.invalidFrame }
            try apply(kAXPositionAttribute, point)
        }
        // Move before expanding to avoid clamping a large target to the smaller source display.
        if move { try setOrigin() }
        if resize {
            guard let size = AXValueCreate(.cgSize, &target.size) else { throw Failure.invalidFrame }
            try apply(kAXSizeAttribute, size)
        }
        var observed = try self.frame()
        // A shrinking window can be clamped at the destination edge until it fits.
        if move && resize && Self.needsReposition(observed, target: frame) {
            guard try primaryTop() == top else { throw Failure.unconfirmed }
            try setOrigin()
            observed = try self.frame()
        }
        guard Self.matches(observed, frame), try !minimized() else { throw Failure.unconfirmed }
    }

    public func minimized() throws -> Bool {
        guard alive else { throw Failure.unavailable }
        return try boolean(kAXMinimizedAttribute)
    }

    public func setMinimized(_ value: Bool) throws {
        try requireStandardWindow()
        guard try minimized() != value else { return }
        try requireWritable(kAXMinimizedAttribute)
        try requireStandardWindow()
        try DockConfirmation.change(to: value, verifyOwner: {
            guard Self.trusted else { throw Failure.permission }
            var owner: pid_t = 0
            guard sameProcess, AXUIElementGetPid(element, &owner) == .success,
                  owner == pid else { throw Failure.unavailable }
        }, write: {
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString,
                                         value ? kCFBooleanTrue : kCFBooleanFalse)
        }, read: {
            @MainActor func sample(_ key: String) throws -> CFTypeRef? {
                var raw: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, key as CFString, &raw)
                return try DockConfirmation.sample(result, raw)
            }
            guard let role = try sample(kAXRoleAttribute) else { return nil }
            guard role as? String == kAXWindowRole else { throw Failure.unavailable }
            guard let raw = try sample(kAXMinimizedAttribute) else { return nil }
            guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let flag = raw as? Bool else {
                throw DockConfirmation.Failure.invalidValue
            }
            return flag
        })
    }

    public func raise() throws {
        try requireStandardWindow()
        guard try !minimized() else { throw Failure.unsupported }
        guard AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success else {
            throw Failure.unsupported
        }
    }

    // AX and AppKit both use points. AX starts at the top left of the menu bar display.
    static func flipped(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    static func valid(_ frame: CGRect) -> Bool {
        frame.size.width > 0 && frame.size.height > 0
            && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }

    static func matches(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) <= 2 && abs(actual.minY - target.minY) <= 2
            && abs(actual.width - target.width) <= 2 && abs(actual.height - target.height) <= 2
    }

    static func needsReposition(_ actual: CGRect, target: CGRect) -> Bool {
        !matches(actual, target) && abs(actual.width - target.width) <= 2
            && abs(actual.height - target.height) <= 2
    }

    private func primaryTop() throws -> CGFloat {
        guard let top = NSScreen.screens.first?.frame.maxY else { throw Failure.unavailable }
        return top
    }

    private func requireStandardWindow() throws {
        guard Self.trusted else { throw Failure.permission }
        guard alive else { throw Failure.unavailable }
        guard try Self.read(kAXSubroleAttribute, from: element) as? String == kAXStandardWindowSubrole,
              try !boolean("AXFullScreen") else { throw Failure.unsupported }
    }

    private static func read(_ key: String, from element: AXUIElement) throws -> CFTypeRef {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success,
              let raw else { throw Failure.unavailable }
        return raw
    }

    private func boolean(_ key: String) throws -> Bool {
        let raw = try Self.read(key, from: element)
        guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let flag = raw as? Bool else {
            throw Failure.unsupported
        }
        return flag
    }

    private func value(_ key: String, _ type: AXValueType) throws -> AXValue {
        let raw = try Self.read(key, from: element)
        guard CFGetTypeID(raw) == AXValueGetTypeID() else { throw Failure.unsupported }
        let result = raw as! AXValue
        guard AXValueGetType(result) == type else { throw Failure.unsupported }
        return result
    }

    private func requireWritable(_ key: String) throws {
        var writable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success,
              writable.boolValue else { throw Failure.unsupported }
    }

    private func apply(_ key: String, _ value: CFTypeRef) throws {
        try requireStandardWindow()
        if try boolean(kAXMinimizedAttribute) { throw Failure.unsupported }
        guard AXUIElementSetAttributeValue(element, key as CFString, value) == .success else {
            throw Failure.unconfirmed
        }
    }
}
