import AppKit
import ApplicationServices
import RepriseCore

/// An exact, live window selected by the user. Never reacquire a lost window by title or frame.
@MainActor
public final class ManagedWindow {
    public static var trusted: Bool { AXIsProcessTrusted() }

    /// Lets macOS show its own request. Returns at once, and the user's answer never changes this result.
    /// The key is the documented value of `kAXTrustedCheckOptionPrompt`, a global that Swift 6 cannot read safely.
    package static func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public let appName: String
    /// Menu disclosure only. A bundle identifier proves neither signature nor ownership.
    package let isWordCandidate: Bool
    /// Opaque for the lifetime of this exact handle. Never persist an AX object or a window title.
    package let roleID = UUID()
    private let app: NSRunningApplication
    let pid: pid_t
    let launched: Date?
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

    /// The app named something as its focused window that says it is no window, like Finder with only its desktop in
    /// front. A type of its own, so that the user is told to pick a window.
    package struct NotAWindow: LocalizedError {
        package init() {}
        package var errorDescription: String? { "Klicka i ett fönster först. Skrivbordet går inte att koppla." }
    }

    private init(app: NSRunningApplication, pid: pid_t, launched: Date?, element: AXUIElement, fixture: Process?) {
        self.fixture = fixture
        self.app = app
        self.pid = pid
        self.launched = launched
        self.element = element
        appName = Self.displayName(app.localizedName)
        isWordCandidate = app.bundleIdentifier == "com.microsoft.Word"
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

    /// The test child also carries its own proof of being alive. Its original Process and the matching live
    /// NSRunningApplication must both survive.
    ///
    /// With only its desktop in front, Finder names the desktop as its focused window or names nothing. The desktop
    /// is a scroll area, which the sample below refuses, and the capture then fails with `NotAWindow`. An app that
    /// names nothing fails as before, since nothing tells its desktop from an app without a window.
    package static func focused(in app: NSRunningApplication, fixture: Process?) throws -> ManagedWindow {
        guard trusted else { throw Failure.permission }
        let pid = app.processIdentifier
        guard !Task.isCancelled, pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { throw Failure.unavailable }
        let launched = ProcessStart.of(app)
        if let fixture {
            guard fixture.processIdentifier == pid, fixture.isRunning else { throw Failure.unavailable }
        } else if launched == nil { throw Failure.unavailable }
        let window = ManagedWindow(app: app, pid: pid, launched: launched,
                                   element: try focusedElement(pid), fixture: fixture)
        AXUIElementSetMessagingTimeout(window.element, 0.5)
        do {
            try DragFocus.requireVisible(
                verify: window.verifyWindowOwner,
                copy: window.copyVisibility,
                legacy: { try Self.read($0, from: window.element) },
                observe: { window.dock.observe(minimized: $0) }
            )
        } catch {
            throw Self.refusal(error)
        }
        return window
    }

    /// What a refused look at the element in front means to the caller.
    nonisolated static func refusal(_ error: any Error) -> any Error {
        switch error {
        case let failure as Failure: failure
        case DragFocus.Rejection.unsupported: Failure.unsupported
        case DragFocus.Rejection.notWindow: NotAWindow()
        default: Failure.unavailable
        }
    }

    /// The app's windows. Titles are never read. `patience` is how long the app may take to list them.
    private static func elements(in app: NSRunningApplication, patience: Float = 0.4) throws -> [AXUIElement] {
        try windowsOnly(listed(in: app, patience: patience), role: role(of:))
    }

    /// An app's window list can hold what is no window. Finder lists the desktop there, as a scroll area without a
    /// subrole that covers every display. Leaves out each entry that says it is something else than a window. One
    /// that does not say stays, so that the caller's own reads decide about it as before. An app that stops answering
    /// ends the look at once, since every further question would cost another timeout.
    nonisolated static func windowsOnly<Entry>(
        _ listed: [Entry], role: (Entry) -> (status: AXError, value: CFTypeRef?)
    ) throws -> [Entry] {
        try listed.filter { entry in
            let (status, value) = role(entry)
            guard status != .cannotComplete else { throw Failure.unavailable }
            guard status == .success, let value, CFGetTypeID(value) == CFStringGetTypeID(),
                  let name = value as? String else { return true }
            return name == kAXWindowRole
        }
    }

    private nonisolated static func role(of element: AXUIElement) -> (status: AXError, value: CFTypeRef?) {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        return (status, value)
    }

    /// Everything in the app's window list, of which some may be no window. Enumerate only an explicitly verified
    /// application. Revalidate each PID and ignore titles.
    private static func listed(in app: NSRunningApplication, patience: Float = 0.4) throws -> [AXUIElement] {
        let pid = app.processIdentifier
        guard trusted, pid > 0, pid != getpid(), !app.isTerminated, ProcessStart.of(app) != nil else {
            throw Failure.unavailable
        }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, patience)
        guard let values = try read(kAXWindowsAttribute, from: application) as? [AnyObject],
              listable(values.count) else { throw Failure.unavailable }
        return try values.map { raw in
            guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw Failure.unavailable }
            let element = raw as! AXUIElement
            var actual: pid_t = 0
            guard AXUIElementGetPid(element, &actual) == .success, actual == pid else { throw Failure.unavailable }
            AXUIElementSetMessagingTimeout(element, 0.3)
            return element
        }
    }

    /// The most entries an app's window list may hold. A longer list is taken as an app that does not answer. The
    /// list holds the windows on the Spaces in view and the minimized ones, and every entry costs a read or more on
    /// the main thread, so the limit is also what one app can cost a look that has no budget of its own. The earlier
    /// limit of 64 made an app with many documents or terminals open count as silent.
    nonisolated static let windowLimit = 256

    nonisolated static func listable(_ count: Int) -> Bool { count <= windowLimit }

    nonisolated static func documentMatches(_ raw: String, _ file: URL) -> Bool {
        guard raw.utf8.count <= 4096, file.isFileURL,
              let candidate = URL(string: raw, encodingInvalidCharacters: false),
              candidate.isFileURL, candidate.host?.isEmpty != false, candidate.query == nil,
              candidate.fragment == nil, candidate.user == nil, candidate.password == nil,
              candidate.port == nil, !candidate.hasDirectoryPath, candidate.path == file.path,
              !candidate.path.utf8.contains(0) else { return false }
        return true
    }

    package func represents(document: URL) -> Bool {
        guard alive, let raw = try? Self.read(kAXDocumentAttribute, from: element) as? String else { return false }
        return Self.documentMatches(raw, document) && sameProcess
    }

    /// The caller must obtain consent and verify this exact signed process first.
    /// WordDocument must still pin the file and confirm a unique match to this handle.
    func linkedWordAddress(stillCurrent: @MainActor () -> Bool) throws -> URL {
        try Self.readWordAddress(verify: {
            try verifyWordWindow()
            guard stillCurrent() else { throw Failure.unavailable }
        }, read: { try Self.read($0, from: element) })
    }

    private func verifyWordWindow() throws {
        guard isWordCandidate, fixture == nil else { throw Failure.unsupported }
        try verifyWindowOwner()
        guard !Self.conceals(app), try !applicationConcealed() else { throw Failure.unavailable }
        try DragFocus.requireVisible(
            verify: verifyWindowOwner, copy: copyVisibility,
            legacy: { try Self.read($0, from: element) }, observe: { _ in }
        )
    }

    static func readWordAddress(
        verify: () throws -> Void, read: (String) throws -> CFTypeRef
    ) throws -> URL {
        try Task.checkCancellation()
        try verify()
        try Task.checkCancellation()
        let reply = Result { try read(kAXDocumentAttribute) }
        try verify()
        try Task.checkCancellation()
        guard let value = try? reply.get(), CFGetTypeID(value) == CFStringGetTypeID(),
              let raw = value as? String, let address = parseWordAddress(raw) else { throw Failure.unsupported }
        return address
    }

    /// Keep the spelling Word reported until both spellings can be checked against the file.
    nonisolated static func parseWordAddress(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4_096, raw.hasPrefix("file:///"),
              let path = raw.dropFirst("file://".count).removingPercentEncoding,
              path.rangeOfCharacter(from: CharacterSet(charactersIn: "%?#:\\").union(.controlCharacters)) == nil,
              !path.unicodeScalars.contains(where: {
                  $0.properties.isDefaultIgnorableCodePoint || $0 == "\u{FFFD}"
              }) else { return nil }
        guard let root = LocalPath.components(path)?.first,
              ![".file", ".vol", "net", "network"].contains(root.lowercased()) else { return nil }
        guard isCanonicalFileURL(raw, path: path),
              let reported = URL(string: raw, encodingInvalidCharacters: false),
              reported.absoluteString.utf8.elementsEqual(raw.utf8) else { return nil }
        let storage = URL(fileURLWithPath: path, isDirectory: false)
        guard documentMatches(raw, storage),
              (try? ProjectResources(tabs: [], chat: nil, document: storage)) != nil else { return nil }
        return reported
    }

    /// Snapshot all handles, including windows that do not yet expose a document URL.
    /// A later label on one of those windows cannot identify a newly created document.
    static func newDocumentFilter(in app: NSRunningApplication) throws -> (ManagedWindow) -> Bool {
        let baseline = try elements(in: app)
        return { candidate in
            candidate.belongs(to: app) && !baseline.contains { CFEqual($0, candidate.element) }
        }
    }

    package static func verifiedDocument(in app: NSRunningApplication, file: URL,
                                         linked: ManagedWindow? = nil) throws -> ManagedWindow? {
        guard let launched = ProcessStart.of(app) else { throw Failure.unavailable }
        if let linked {
            guard linked.belongs(to: app) else { throw Failure.unavailable }
            let live = try elements(in: app)
            let documents: [String?] = try live.map { try read(kAXDocumentAttribute, from: $0) as? String }
            guard let index = recoverableIndex(documents, file: file, sameFile: WordDocument.sameRecoveryFile),
                  let original = documents[index] else { throw Failure.unavailable }
            let windows = live.map {
                ManagedWindow(app: app, pid: app.processIdentifier, launched: launched, element: $0, fixture: nil)
            }
            let candidate = windows[index]
            guard let subrole = try read(kAXSubroleAttribute, from: candidate.element) as? String,
                  try WordDocument.acceptsLinked(candidate, original: linked, same: { $0.same(as: $1) },
                                                 subrole: subrole, minimized: candidate.minimized(),
                                                 fullScreen: candidate.boolean("AXFullScreen"))
            else { throw Failure.unavailable }
            try candidate.requireExactWindows(windows)
            let current: [String?] = try live.map { try read(kAXDocumentAttribute, from: $0) as? String }
            guard current == documents, let final = current[index], final.utf8.elementsEqual(original.utf8),
                  candidate.alive else { throw Failure.unavailable }
            return linked
        }
        var matches: [AXUIElement] = []
        for element in try elements(in: app) {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, kAXDocumentAttribute as CFString, &raw)
            if status == .noValue || status == .attributeUnsupported { continue }
            guard status == .success, let text = raw as? String else { throw Failure.unavailable }
            if documentMatches(text, file) { matches.append(element) }
        }
        guard let only = matches.first else { return nil }
        guard matches.count == 1 else { throw Failure.unavailable }
        let window = ManagedWindow(app: app, pid: app.processIdentifier, launched: launched,
                                   element: only, fixture: nil)
        try window.requireStandardWindow()
        guard window.represents(document: file), try !window.minimized() else { throw Failure.unavailable }
        return window
    }

    /// Ask this one window to close. The application owns any save sheet or cancellation.
    package func requestClose() throws {
        try requireStandardWindow()
        guard stillFocused(), try !minimized(),
              let raw = try? Self.read(kAXCloseButtonAttribute, from: element),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw Failure.unsupported }
        let button = raw as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(button, &owner) == .success, owner == pid,
              try Self.read(kAXSubroleAttribute, from: button) as? String == kAXCloseButtonSubrole,
              let parent = try? Self.read(kAXWindowAttribute, from: button),
              CFEqual(parent, element), stillFocused(),
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw Failure.unconfirmed
        }
    }

    package func focus() throws {
        try raise()
        guard sameProcess else { throw Failure.unconfirmed }
        try performActivate()
    }

    /// The switch has already committed. Never activate a different window after an interruption.
    package func focusForSwitch(_ input: PlacementInput) throws -> SwitchAttempt {
        try SwitchActivation.perform(
            verify: verifyWindowOwner, unchanged: { input.unchanged },
            candidate: { try SwitchActivation.candidate(copy: copyAttributes) },
            legacyMinimized: minimizedForSwitch, observe: { dock.observe(minimized: $0) },
            sample: readVisibilitySample,
            raise: performRaise, activate: performActivate)
    }

    /// The activation return value alone cannot identify which window accepted focus.
    /// Ask only the original app, without enumerating other windows or reading titles.
    package func switchFocusConfirmed() -> Bool { switchFocusReading() == .confirmed }

    /// One read. `pending` means that the app answered but is not frontmost with this window yet, which is the
    /// ordinary state just after an activation has been sent. The caller decides whether to read again.
    package func switchFocusReading() -> SwitchReading {
        do {
            try verifyWindowOwner()
            let application = try verifiedApplication()
            var fields: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(
                application, SwitchActivation.attributes as CFArray,
                AXCopyMultipleAttributeOptions(rawValue: 0), &fields)
            try verifyWindowOwner()
            return SwitchActivation.reading(status: status, values: fields) { focused in
                CFGetTypeID(focused) == AXUIElementGetTypeID() && CFEqual(focused, element)
            }
        } catch { return .unavailable }
    }

    /// Effect only. The caller must validate the window immediately before.
    private func performRaise() throws {
        guard AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success else {
            throw Failure.unsupported
        }
    }

    /// Effect only. The caller must validate the process immediately before.
    private func performActivate() throws {
        guard app.activate(options: []) else { throw Failure.unconfirmed }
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
        DragFocus.check(
            frontmost: { appIsFrontmost },
            verify: verifyWindowOwner,
            copy: copyVisibility,
            legacy: { try Self.read($0, from: element) },
            observe: { dock.observe(minimized: $0) },
            focus: {
                let focused = try Self.focusedElement(pid)
                var owner: pid_t = 0
                return AXUIElementGetPid(focused, &owner) == .success && owner == pid && CFEqual(element, focused)
            }
        )
    }

    private var sameProcess: Bool {
        guard !app.isTerminated, app.processIdentifier == pid,
              let current = NSRunningApplication(processIdentifier: pid) else { return false }
        guard current.isEqual(app) else { return false }
        let child = fixture.map { $0.isRunning && $0.processIdentifier == pid }
        // The number was matched to this very application just above.
        return Self.lifetimeMatches(launched, current: ProcessStart.of(pid: pid), childStillRunning: child)
    }

    // Only a retained child Process in the diagnostic harness can carry its own
    // lifetime proof. A normal window always requires the same known start, as `ProcessStart` gives it.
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

    func hasBundleIdentifier(_ identifier: String) -> Bool {
        app.bundleIdentifier == identifier
    }

    func processIdentifier(for identifier: String) -> pid_t? {
        hasBundleIdentifier(identifier) && sameProcess ? pid : nil
    }

    package func belongs(to candidate: NSRunningApplication) -> Bool {
        candidate.isEqual(app) && candidate.processIdentifier == pid && ProcessStart.of(candidate) == launched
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
        guard let frame = try readFrame() else { throw Failure.unavailable }
        return frame
    }

    /// One fresh batch for drag, placement and switch surface checks.
    /// Verify the original owner on both sides of the read.
    func dragFrame() throws -> CGRect? {
        try DragFrameRead.read(
            verify: verifyWindowOwner,
            copy: {
                var values: CFArray?
                let status = AXUIElementCopyMultipleAttributeValues(
                    element, DragFrameSample.attributes as CFArray,
                    AXCopyMultipleAttributeOptions(rawValue: 0), &values
                )
                return (status, values)
            },
            legacy: { key in
                var raw: CFTypeRef?
                let result = AXUIElementCopyAttributeValue(element, key as CFString, &raw)
                return (result, raw)
            },
            primaryTop: primaryTop
        )
    }

    /// Ordinary window inspection uses individual reads.
    private func readFrame() throws -> CGRect? {
        guard alive else { throw Failure.unavailable }
        let position: AXValue
        let size: AXValue
        do {
            position = try value(kAXPositionAttribute, .cgPoint)
            size = try value(kAXSizeAttribute, .cgSize)
        } catch Failure.unavailable {
            return nil
        }
        var frame = CGRect.zero
        guard AXValueGetValue(position, .cgPoint, &frame.origin),
              AXValueGetValue(size, .cgSize, &frame.size), Self.valid(frame) else {
            throw Failure.unavailable
        }
        return try Self.flipped(frame, primaryTop: primaryTop())
    }

    /// Return the verified frame, including any rounding the application applied.
    @discardableResult
    public func place(_ frame: CGRect) throws -> CGRect {
        guard let actual = try place(frame, ifUnchanged: nil) else { throw Failure.unconfirmed }
        return actual
    }

    /// A nil result means the reviewed frame changed and no write was attempted.
    /// A new left press, even one already released, stops all further writes and confirmation.
    package func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect? {
        let input = PlacementInput.capture()
        guard DragRelease.valid(frame), NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) })
        else { throw Failure.invalidFrame }
        try requireStandardWindow()
        guard try !minimized() else { throw Failure.unsupported }
        let original = try self.frame()
        // Decide this before checking for input, so an unwritten change stays nil and not an error.
        if let expected, original != expected { return nil }
        let top = try primaryTop()
        var target = Self.flipped(frame, primaryTop: top)
        let resize = target.size != original.size
        let move = target.origin != Self.flipped(original, primaryTop: top).origin
        if resize { try requireWritable(kAXSizeAttribute) }
        if move { try requireWritable(kAXPositionAttribute) }
        let resizeOnly = resize && !move
            ? FrameConfirmation.ResizeCorrection(from: original, to: frame, focused: stillFocused)
            : nil

        func requireUndisturbed() throws {
            guard try self.primaryTop() == top, input.unchanged else { throw Failure.unconfirmed }
        }
        func setOrigin() throws {
            guard let point = AXValueCreate(.cgPoint, &target.origin) else { throw Failure.invalidFrame }
            try apply(kAXPositionAttribute, point) {
                if let resizeOnly {
                    try requireUndisturbed()
                    try resizeOnly.verify(writable: { try self.requireWritable(kAXPositionAttribute) },
                                          focused: self.stillFocused, read: self.dragFrame)
                    try self.verifyWindowOwner()
                }
                try requireUndisturbed()
            }
        }

        try requireUndisturbed()
        // Move before expanding to avoid clamping a large target to the smaller source display.
        if move { try setOrigin() }
        if resize {
            guard let size = AXValueCreate(.cgSize, &target.size) else { throw Failure.invalidFrame }
            try apply(kAXSizeAttribute, size, immediatelyBefore: requireUndisturbed)
        }
        let correct: (() throws -> Void)? = (move && resize) || resizeOnly != nil ? { try setOrigin() } : nil
        let confirmed = try FrameConfirmation.settle(target: frame, read: {
            try requireUndisturbed()
            // Nil is a transient gap in a verified window. Invalid geometry or a lost owner throws.
            let current = try self.dragFrame()
            try requireUndisturbed()
            return current
        }, reposition: correct, resizeOnly: resizeOnly, focused: stillFocused)
        guard try !minimized() else { throw Failure.unconfirmed }
        // The minimized read can block, so the owner and input must still hold afterwards.
        try verifyWindowOwner()
        try requireUndisturbed()
        return confirmed
    }

    public func minimized() throws -> Bool {
        guard alive else { throw Failure.unavailable }
        let hidden = try boolean(kAXMinimizedAttribute)
        dock.observe(minimized: hidden)
        return hidden
    }

    private lazy var dock = WindowDock(element: element, pid: pid)

    /// Group reads before a switch write, after confirmation and during rollback.
    /// WindowDock verifies the retained element's PID around each attribute request.
    package func minimizedForSwitch() throws -> Bool {
        try dock.observeForSwitch {
            guard Self.trusted else { throw Failure.permission }
            guard sameProcess else { throw Failure.unavailable }
        }
    }

    public func setMinimized(_ value: Bool) throws {
        try dock.setMinimized(value, verifyOwner: {
            guard Self.trusted else { throw Failure.permission }
            guard sameProcess else { throw Failure.unavailable }
        })
    }

    public func raise() throws {
        try requireStandardWindow()
        guard try !minimized() else { throw Failure.unsupported }
        try performRaise()
    }

    // AX and AppKit both use points. AX starts at the top left of the menu bar display.
    static func flipped(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    static func valid(_ frame: CGRect) -> Bool {
        frame.size.width > 0 && frame.size.height > 0
            && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }

    package static func matches(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) <= 2 && abs(actual.minY - target.minY) <= 2
            && abs(actual.width - target.width) <= 2 && abs(actual.height - target.height) <= 2
    }

    /// Terminals take whole rows and columns only, and Accessibility does not say how large a step is. The limit covers
    /// one character cell at about 36 points, where a cell is some 22 points wide and 43 high. A larger difference is a
    /// size that the app refuses.
    package static let largestStep = CGSize(width: 24, height: 48)

    /// The top left corner is where it should be and the size is at most one step off.
    package static func fitsInSteps(_ actual: CGRect, _ target: CGRect) -> Bool {
        abs(actual.minX - target.minX) <= 2 && abs(actual.maxY - target.maxY) <= 2
            && abs(actual.width - target.width) <= largestStep.width
            && abs(actual.height - target.height) <= largestStep.height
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

    /// Writes at most once. `immediatelyBefore` runs after the last blocking preflight read.
    private func apply(_ key: String, _ value: CFTypeRef,
                       immediatelyBefore check: () throws -> Void) throws {
        try requireStandardWindow()
        if try boolean(kAXMinimizedAttribute) { throw Failure.unsupported }
        try verifyWindowOwner()
        try check()
        guard AXUIElementSetAttributeValue(element, key as CFString, value) == .success else {
            throw Failure.unconfirmed
        }
    }
}

extension ManagedWindow {
    package func beginMinimized(_ value: Bool) throws -> (@MainActor () throws -> Void)? {
        try dock.beginMinimized(value) { [self] in
            guard Self.trusted else { throw Failure.permission }
            guard sameProcess else { throw Failure.unavailable }
        }
    }

    package var applicationEnded: Bool { app.isTerminated }
    package var application: NSRunningApplication { app }
}

// MARK: - Open windows

extension ManagedWindow {
    /// Standard windows on the Spaces shown now, front to back, except Reprise's own. Skips full screen, minimized
    /// and hidden windows and those that cannot be minimized. Only the window server says what is hidden.
    /// `silent` lists apps that timed out. `complete` is false if there was no time to ask them all.
    /// Titles are never read. `only` limits the scan to these processes.
    package static func openWindows(only: Set<pid_t>? = nil) -> (found: [ManagedWindow], silent: [NSRunningApplication], complete: Bool) {
        guard trusted else { return ([], [], true) }
        let surfaces = DragSurface.onscreen()
        var seen: Set<pid_t> = [getpid()]
        var found: [ManagedWindow] = []
        let apps = surfaces.map(\.pid).filter { only?.contains($0) != false && seen.insert($0).inserted }.compactMap { pid in
            NSRunningApplication(processIdentifier: pid).flatMap {
                $0.activationPolicy == .regular && ProcessStart.of($0) != nil ? $0 : nil
            }
        }
        let scan = WindowScan()
        let silent = scan.each(apps) { app in
            // The sample refuses what is no window, with the same read and within the scan's budget.
            guard let launched = ProcessStart.of(app), let live = scan.ask({ try listed(in: app) }) else { return }
            let pid = app.processIdentifier
            for element in live {
                let window = ManagedWindow(app: app, pid: pid, launched: launched, element: element, fixture: nil)
                guard let sample = scan.ask({ try window.readVisibilitySample() }), sample.standard,
                      !sample.fullScreen, !sample.minimized,
                      scan.ask({ try window.requireWritable(kAXMinimizedAttribute) }) != nil,
                      let frame = scan.ask({ try window.dragFrame() }) ?? nil,
                      surfaces.contains(where: { $0.pid == pid && matches($0.frame, frame) }) else { continue }
                found.append(window)
            }
        }
        return (found, silent, scan.complete)
    }

    /// Usable windows of an app that has just started, main window first. Empty while it is still starting.
    package static func launchedWindows(in app: NSRunningApplication) -> [ManagedWindow] {
        guard trusted, app.isFinishedLaunching, !app.isTerminated, !conceals(app),
              let launched = ProcessStart.of(app) else { return [] }
        let pid = app.processIdentifier
        let surfaces = DragSurface.onscreen().filter { $0.pid == pid }
        guard !surfaces.isEmpty else { return [] }
        var windows: [ManagedWindow] = []
        let scan = WindowScan()
        let silent = scan.each([app]) { app in
            // As in `openWindows`, the sample refuses what is no window.
            guard let live = scan.ask({ try listed(in: app) }) else { return }
            for element in live {
                let window = ManagedWindow(app: app, pid: pid, launched: launched, element: element, fixture: nil)
                guard let sample = scan.ask({ try window.readVisibilitySample() }), sample.standard,
                      !sample.fullScreen, !sample.minimized,
                      scan.ask({ try window.requireWritable(kAXMinimizedAttribute) }) != nil,
                      let frame = scan.ask({ try window.dragFrame() }) ?? nil,
                      surfaces.contains(where: { matches($0.frame, frame) }), !window.isModal else { continue }
                windows.append(window)
            }
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.4)
            if let main = scan.ask({ try read(kAXMainWindowAttribute, from: application) }),
               let index = windows.firstIndex(where: { CFEqual($0.element, main) }) {
                windows.insert(windows.remove(at: index), at: 0)
            }
        }
        // A partial answer could name the wrong main window.
        return silent.isEmpty && scan.complete ? windows : []
    }

    /// The app's ordinary windows, minimized and hidden ones included, main window first. Nil if the app did not
    /// answer or has windows that Accessibility does not list, such as those on another Space.
    package static func ordinaryWindows(in app: NSRunningApplication) -> [ManagedWindow]? {
        guard trusted, app.isFinishedLaunching, !app.isTerminated, let launched = ProcessStart.of(app)
        else { return nil }
        let pid = app.processIdentifier
        guard let live = try? elements(in: app) else { return nil }
        guard !live.isEmpty else {
            // Closed windows can leave surfaces behind, but none that is ordered in on any Space.
            guard let ordered = orderedWindows() else { return nil }
            return DragSurface.all().contains { $0.pid == pid && ordered.contains(Int($0.number)) } ? nil : []
        }
        var windows: [ManagedWindow] = []
        for element in live {
            let window = ManagedWindow(app: app, pid: pid, launched: launched, element: element, fixture: nil)
            guard let sample = try? window.readVisibilitySample() else { return nil }
            if sample.standard, !sample.fullScreen, !window.isModal { windows.append(window) }
        }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.4)
        if let main = try? read(kAXMainWindowAttribute, from: application),
           let index = windows.firstIndex(where: { CFEqual($0.element, main) }) {
            windows.insert(windows.remove(at: index), at: 0)
        }
        return windows
    }

    /// Processes with an ordinary window that is neither minimized, hidden nor closed, on any Space. Asks only the
    /// window server. Nil if it did not answer.
    package static func processesWithOpenWindows() -> Set<pid_t>? {
        orderedWindows().map { ordered in
            Set(DragSurface.all().filter { ordered.contains(Int($0.number)) }.map(\.pid))
        }
    }

    /// Some dialogs are ordinary windows that block the rest of their app. False if the app does not say.
    package var isModal: Bool { (try? Self.read(kAXModalAttribute, from: element)) as? Bool == true }

    /// The application's only window, including minimized ones. False if the application does not answer. Finder's
    /// desktop is no window.
    package var soleInApplication: Bool {
        guard sameProcess, let live = try? Self.elements(in: app), live.count == 1 else { return false }
        return CFEqual(live[0], element)
    }

    /// True only if the app has a window and every window is confirmed minimized. Reads no titles and changes
    /// nothing. A failed read is not proof. Finder's desktop is no window, so it does not stand in the way.
    package static func everyWindowMinimized(in app: NSRunningApplication) -> Bool {
        guard let live = try? elements(in: app, patience: 0.3), !live.isEmpty else { return false }
        return live.allSatisfy { element in
            var minimized: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimized) == .success
                && (minimized as? Bool) == true
        }
    }
}

// MARK: - Application visibility

/// Hides or reveals a whole application without the Dock animation. Hiding is allowed only
/// when every window of the application is in the caller's allowlist. The caller supplies live,
/// linked, unpinned windows from one workspace and owns the restoration state.
extension ManagedWindow {
    /// Local identity only. A temporary AX timeout must not split one application into two.
    package func sameApplication(as other: ManagedWindow) -> Bool {
        pid == other.pid && launched == other.launched && app.isEqual(other.app)
            && fixture === other.fixture
    }

    /// Reads AX directly. NSRunningApplication.isHidden can be stale until the run loop turns.
    package func applicationHidden() throws -> Bool {
        let raw = try Self.read(kAXHiddenAttribute, from: verifiedApplication())
        guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let flag = raw as? Bool else {
            throw Failure.unsupported
        }
        return flag
    }

    /// Some apps keep saying that they are hidden after a window has come back. The window server decides.
    package func applicationConcealed() throws -> Bool { try applicationHidden() && !Self.shows(app) }

    /// True if the app has an ordinary window in view.
    private static func shows(_ app: NSRunningApplication) -> Bool {
        DragSurface.onscreen().contains { $0.pid == app.processIdentifier }
    }

    /// Hidden, with nothing in view.
    package static func conceals(_ app: NSRunningApplication) -> Bool { app.isHidden && !shows(app) }

    /// A thrown error does not prove that nothing changed: a late hide may still land.
    /// The caller must keep its restoration obligation until a reveal succeeds.
    ///
    /// `members` is the allowlist for hiding. It is deliberately ignored when revealing, since
    /// windows may have opened or closed meanwhile and must not leave the application hidden.
    package func setApplicationHidden(_ hidden: Bool, members: [ManagedWindow]) throws {
        // AX has no transaction. A window can still open between final validation and the write.
        let application = try VisibilityPreflight.application(
            hiding: hidden,
            candidate: { try hideCandidate(members) },
            surfaces: {
                do { try requireKnownSurfaces(members); return true }
                catch Failure.unsupported { return false }
            },
            recheck: {
                try requireVisibleMembers(members)
                try requireExactWindows(members)
                guard try !applicationHidden() else { throw Failure.unavailable }
            },
            verified: { try verifiedApplication() }
        )

        // Reveal always writes, even if the application reads as visible. This also
        // supersedes an earlier hide that timed out and has not been applied yet.
        let status = AXUIElementSetAttributeValue(
            application, kAXHiddenAttribute as CFString,
            hidden ? kCFBooleanTrue : kCFBooleanFalse)
        guard status == .success || status == .cannotComplete else { throw Failure.unconfirmed }

        let deadline = ContinuousClock.now + .milliseconds(120)
        while true {
            // Lost permission or a replaced process ends the attempt immediately.
            _ = try verifiedApplication()
            if let current = try? applicationHidden(), current == hidden { return }
            guard ContinuousClock.now < deadline else { throw Failure.unconfirmed }
            Thread.sleep(forTimeInterval: 0.004)
        }
    }

    private func verifiedApplication() throws -> AXUIElement {
        guard Self.trusted else { throw Failure.permission }
        guard sameProcess else { throw Failure.unavailable }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.4)
        return application
    }

    /// Finder and other shell processes live in /System/Library and are never hidden. A hidden Finder would show
    /// all its windows again whenever the user clicks the desktop, so its windows are put away one by one.
    private var isOrdinaryApplication: Bool {
        guard app.activationPolicy == .regular else { return false }
        // A directly spawned test child has no bundle of its own.
        if fixture != nil { return true }
        guard launched != nil, app.bundleIdentifier != nil,
              let path = app.bundleURL?.standardizedFileURL.path else { return false }
        guard let parts = LocalPath.components(path) else { return false }
        return !parts.prefix(2).map { $0.lowercased() }.elementsEqual(["system", "library"])
    }

    /// Whether the window's app is one that Reprise puts away as a whole. False for Finder and other shell
    /// processes, whose windows are put away one by one. Asks the app nothing, so it does not say whether the app
    /// accepts being hidden right now.
    package var applicationCanBeHidden: Bool { isOrdinaryApplication }

    /// False is a known reason to use individual windows. A lost identity, an externally hidden app or an
    /// inconclusive read sends nothing and leaves the app as it is (`notAttempted`).
    private func hideCandidate(_ members: [ManagedWindow]) throws -> Bool {
        let application = try verifiedApplication()
        guard members.contains(where: { $0.same(as: self) }),
              members.allSatisfy({ sameApplication(as: $0) }) else { throw Failure.unavailable }
        guard try !applicationHidden() else { throw Failure.unavailable }
        guard isOrdinaryApplication else { return false }
        var writable = DarwinBoolean(false)
        let status = AXUIElementIsAttributeSettable(application, kAXHiddenAttribute as CFString, &writable)
        guard status == .success || status == .attributeUnsupported else { throw Failure.unavailable }
        guard status == .success, writable.boolValue else {
            guard try !applicationHidden() else { throw Failure.unavailable }
            return false
        }
        do {
            try requireExactWindows(members)
            try requireVisibleMembers(members)
        } catch Failure.unsupported {
            guard try !applicationHidden() else { throw Failure.unavailable }
            return false
        }
        return true
    }

    private func requireVisibleMembers(_ members: [ManagedWindow]) throws {
        let eligible = try VisibilityBatch.eligible(
            members,
            verify: { member in try member.verifyWindowOwner() },
            read: { member in try member.readVisibilitySample() },
            observe: { member, minimized in member.dock.observe(minimized: minimized) }
        )
        guard eligible else { throw Failure.unsupported }
    }

    private func verifyWindowOwner() throws {
        guard Self.trusted else { throw Failure.permission }
        guard sameProcess else { throw Failure.unavailable }
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else {
            throw Failure.unavailable
        }
    }

    private func copyVisibility() -> (AXError, CFArray?) {
        copyAttributes(VisibilitySample.attributes)
    }

    private func copyAttributes(_ attributes: [String]) -> (AXError, CFArray?) {
        var values: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(
            element,
            attributes as CFArray,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &values
        )
        return (status, values)
    }

    private func readVisibilitySample() throws -> VisibilitySample {
        let (status, values) = copyVisibility()
        return try VisibilitySample.decode(status: status, values: values)
    }

    /// Requires a one-to-one match between the allowlist and the application's AX windows.
    private func requireExactWindows(_ members: [ManagedWindow]) throws {
        let application = try verifiedApplication()
        guard let listed = try Self.read(kAXWindowsAttribute, from: application) as? [AnyObject],
              !listed.isEmpty, Self.listable(listed.count) else { throw Failure.unsupported }
        let live = try listed.map { raw in
            guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { throw Failure.unavailable }
            let element = raw as! AXUIElement
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { throw Failure.unavailable }
            // For the question about what it is, which only an entry outside the allowlist gets.
            AXUIElementSetMessagingTimeout(element, 0.3)
            return element
        }
        guard try Self.exactWindows(live, members: members, holds: { CFEqual($1, $0.element) },
                                    same: { $0.same(as: $1) }, role: Self.role(of:)) else { throw Failure.unsupported }
    }

    /// True if the allowlist and the windows in an app's list match one to one. Only an entry that the allowlist does
    /// not hold is asked what it is, so an app whose list holds nothing but its known windows costs no further read.
    /// Such an entry that is no window, like Finder's desktop, does not count. Throws if the app stops answering.
    nonisolated static func exactWindows<Entry, Member>(
        _ listed: [Entry], members: [Member], holds: (Member, Entry) -> Bool, same: (Member, Member) -> Bool,
        role: (Entry) -> (status: AXError, value: CFTypeRef?)
    ) throws -> Bool {
        guard !members.isEmpty else { return false }
        for (index, member) in members.enumerated() {
            guard !members[..<index].contains(where: { same($0, member) }),
                  listed.filter({ holds(member, $0) }).count == 1 else { return false }
        }
        let others = listed.filter { entry in !members.contains { holds($0, entry) } }
        return try windowsOnly(others, role: role).isEmpty
    }

    /// AX can omit panels and windows on other Spaces, so compare with the window server too.
    /// Only owner, level, opacity and bounds are read, never titles. An unexplained off-screen
    /// surface may be a window on another Space and therefore blocks the fast path.
    private func requireKnownSurfaces(_ members: [ManagedWindow]) throws {
        let frames = try Self.surfaceFrames(members) { try $0.dragFrame() }
        try Self.verifySurfaces(pid: pid, frames: frames, primaryTop: primaryTop())
    }

    /// Missing geometry makes the whole scan inconclusive. Never omit a member.
    static func surfaceFrames<Member>(
        _ members: [Member], read: (Member) throws -> CGRect?
    ) throws -> [CGRect] {
        try members.map { member in
            guard let frame = try read(member) else { throw Failure.unavailable }
            return frame
        }
    }

    package static func verifySurfaces(pid: pid_t, frames expected: [CGRect], primaryTop top: CGFloat) throws {
        guard let surfaces = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else {
            throw Failure.unavailable
        }
        try verifySurfaces(pid: pid, frames: expected, primaryTop: top, surfaces: surfaces)
    }

    private static func verifySurfaces(pid: pid_t, frames: [CGRect], primaryTop top: CGFloat,
                                       surfaces: [[String: Any]]) throws {
        // AppKit maintains several off-screen backing surfaces for each menu bar.
        // Match their actual screen geometry, never an approximate "small window" rule.
        let menuBars = NSScreen.screens.compactMap { screen in
            menuBarBacking(frame: screen.frame, visible: screen.visibleFrame,
                           safeTop: screen.safeAreaInsets.top, primaryTop: top)
        }
        try verifySurfaces(pid: pid, frames: frames, primaryTop: top, surfaces: surfaces,
                           menuBars: menuBars, statusLevel: Int(CGWindowLevelForKey(.statusWindow)),
                           ordered: orderedWindows)
    }

    /// Windows that are ordered in on any Space, including Spaces not shown now. Public API that needs
    /// no screen recording access. Minimized and ordered-out windows are absent.
    private static func orderedWindows() -> Set<Int>? {
        NSWindow.windowNumbers(options: [.allApplications, .allSpaces]).map { Set($0.map(\.intValue)) }
    }

    /// The tallest hidden menu bar surface expected on a screen, in top-left coordinates. The visible
    /// frame normally ends below the separator. Beside a camera housing it can end at the safe area,
    /// one point above the separator that the surface includes.
    static func menuBarBacking(frame: CGRect, visible: CGRect, safeTop: CGFloat, primaryTop top: CGFloat) -> CGRect? {
        let inset = frame.maxY - visible.maxY
        guard inset > 0 else { return nil }
        let height = safeTop > 0 ? max(inset, safeTop + 1) : inset
        guard height <= 64 else { return nil }
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: height)
    }

    /// `ordered` is read only after the surfaces, and only if the text input surface is present.
    static func verifySurfaces(pid: pid_t, frames expected: [CGRect], primaryTop top: CGFloat,
                               surfaces: [[String: Any]], menuBars: [CGRect], statusLevel: Int,
                               ordered: () -> Set<Int>? = { nil }) throws {
        // AppKit keeps one hidden surface here after text input starts. A real window on another Space
        // can have the same metadata, so the window must also be ordered out on every Space.
        let input = CGRect(x: 0, y: top - 500, width: 500, height: 500)
        var inputSeen = false
        var frames = expected
        for surface in surfaces {
            guard (surface[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid else { continue }
            guard let layer = surface[kCGWindowLayer as String] as? Int,
                  let alpha = surface[kCGWindowAlpha as String] as? Double,
                  let raw = surface[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else {
                throw Failure.unavailable
            }
            if surface[kCGWindowIsOnscreen as String] as? Bool == true {
                // Menu bar items stay visible when their application is hidden.
                if layer == statusLevel, bounds.height <= 64 { continue }
                let frame = Self.flipped(bounds, primaryTop: top)
                guard layer == 0, let index = frames.firstIndex(where: { Self.matches(frame, $0) }) else {
                    throw Failure.unsupported
                }
                frames.remove(at: index)
            } else if alpha > 0, layer == 0, !bounds.isEmpty, !menuBars.contains(where: {
                // The separator can consume one additional point of the visible frame.
                $0.origin == bounds.origin && $0.width == bounds.width &&
                    (0...1).contains($0.height - bounds.height)
            }) {
                guard bounds == input, !inputSeen, let number = surface[kCGWindowNumber as String] as? Int,
                      let ordered = ordered(), !ordered.contains(number) else { throw Failure.unsupported }
                inputSeen = true
            }
        }
        guard frames.isEmpty else { throw Failure.unsupported }
    }
}

/// One look at a newly started application's windows.
package enum SoleWindow<Handle> {
    /// Nothing usable yet, or a read was inconclusive. The caller may look again within its limit.
    case waiting
    /// More than one window. The caller must not choose between them, even if one closes later.
    case ambiguous
    case ready(Handle)
}

extension ManagedWindow {
    /// macOS answers no questions about windows while the screen is locked.
    package static var screenLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    /// What can be read about the user's absence right now. Each is false when the system gives no answer.
    package struct Screen: Equatable, Sendable {
        /// The lock screen is up.
        package var locked = false
        /// Another user has the screen.
        package var elsewhere = false
        /// The main display is asleep.
        package var asleep = false
    }

    package static var screen: Screen {
        screen(session: CGSessionCopyCurrentDictionary() as? [String: Any],
               displayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
    }

    nonisolated static func screen(session: [String: Any]?, displayAsleep: Bool) -> Screen {
        Screen(locked: session?["CGSSessionScreenIsLocked"] as? Bool == true,
               elsewhere: session?[kCGSessionOnConsoleKey as String] as? Bool == false, asleep: displayAsleep)
    }

    /// Read-only. The caller must verify this exact process first. No titles are read, and the
    /// window server must agree that no other window is open on any Space. Panels, dialogs and surfaces of closed
    /// windows do not count.
    package static func soleWindow(in app: NSRunningApplication) -> SoleWindow<ManagedWindow> {
        guard trusted, app.isFinishedLaunching, !app.isTerminated, !conceals(app),
              let launched = ProcessStart.of(app), let live = try? elements(in: app),
              !live.isEmpty,
              let surfaces = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        else { return .waiting }
        let pid = app.processIdentifier
        let windows = live.map { ManagedWindow(app: app, pid: pid, launched: launched, element: $0, fixture: nil) }
        var ordinary: [ManagedWindow] = [], panels: [CGRect] = []
        do {
            for window in windows {
                // Some overlays answer no more than that they are not ordinary windows.
                if let kind = try? read(kAXSubroleAttribute, from: window.element) as? String,
                   kind != kAXStandardWindowSubrole {
                    if let frame = try? window.frame() { panels.append(frame) }
                    continue
                }
                let sample = try window.readVisibilitySample()
                let frame = sample.minimized ? nil : try window.frame()
                let floats = try frame.map {
                    try floating(pid: pid, frame: $0, primaryTop: window.primaryTop(), surfaces: surfaces)
                } ?? false
                if !floats, !window.isModal { ordinary.append(window) }
                else if let frame { panels.append(frame) }
                // Two are enough to know. An app with hundreds of windows is not read to the end.
                if ordinary.count > 1 { return .ambiguous }
            }
        } catch { return .waiting }
        guard let window = ordinary.first else { return .waiting }
        guard ordinary.count == 1 else { return .ambiguous }
        do {
            guard window.sameProcess, try window.positionFrame(besides: panels) != nil else { return .waiting }
            // A second enumeration rejects a window that opened during the checks.
            try window.requireExactWindows(windows)
        } catch { return .waiting }
        return .ready(window)
    }

    /// For explicit checkpoints and recovery. A hidden or minimized window is excluded.
    /// An ambiguous surface (including a different Space) stops the review.
    /// With `panels`, no other window may be open on any Space.
    package func positionFrame(requireSoleSurface: Bool = false, besides panels: [CGRect]? = nil) throws -> CGRect? {
        guard alive else { throw Failure.unavailable }
        if try minimized() || applicationConcealed() { return nil }
        try requireStandardWindow()
        let current = try frame()
        let top = try primaryTop()
        guard let surfaces = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
              panels.map({
                  Self.onlyOpen(pid: pid, frame: current, besides: $0, primaryTop: top, surfaces: surfaces,
                                ordered: Self.orderedWindows)
              }) ?? Self.uniquelyVisible(pid: pid, frame: current, primaryTop: top, surfaces: surfaces)
        else { throw Failure.unavailable }
        if requireSoleSurface {
            try Self.verifySurfaces(pid: pid, frames: [current], primaryTop: top, surfaces: surfaces)
        }
        guard try !minimized(), try !applicationConcealed(), try frame() == current
        else { throw Failure.unavailable }
        return current
    }

    /// Strict read-only lookup for recovery. Any doubt about any window refuses the whole lookup.
    package static func recoverableDocument(in app: NSRunningApplication, file: URL) throws -> ManagedWindow {
        guard let launched = ProcessStart.of(app), !conceals(app) else { throw Failure.unavailable }
        let live = try elements(in: app)
        // A missing or unreadable document attribute throws here instead of being skipped.
        let documents: [String?] = try live.map { try read(kAXDocumentAttribute, from: $0) as? String }
        guard let index = recoverableIndex(documents, file: file, sameFile: WordDocument.sameRecoveryFile)
        else { throw Failure.unavailable }
        let windows = live.map {
            ManagedWindow(app: app, pid: app.processIdentifier, launched: launched, element: $0, fixture: nil)
        }
        let window = windows[index]
        try window.requireStandardWindow()
        guard try !window.applicationConcealed(), try !window.minimized() else { throw Failure.unavailable }
        let frame = try window.frame()
        guard NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }),
              let surfaces = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
              try uniquelyVisible(pid: window.pid, frame: frame, primaryTop: window.primaryTop(), surfaces: surfaces)
        else { throw Failure.unavailable }
        // A second enumeration rejects duplicate handles and windows added or lost during inspection.
        try window.requireExactWindows(windows)
        let current = try live.map { try read(kAXDocumentAttribute, from: $0) as? String }
        try window.requireStandardWindow()
        // A new spelling on the final read would require a new identity check.
        guard documents == current, try window.frame() == frame, try !window.minimized(),
              try !window.applicationConcealed(), !conceals(app), window.alive,
              let original = documents[index],
              let final = try read(kAXDocumentAttribute, from: window.element) as? String,
              original.utf8.elementsEqual(final.utf8), window.sameProcess
        else { throw Failure.unavailable }
        return window
    }

    /// Returns the only match, or nil if any location is missing, malformed or possibly an alias.
    nonisolated static func recoverableIndex(
        _ documents: [String?], file: URL, sameFile: (URL, URL) -> Bool = { _, _ in false }
    ) -> Int? {
        guard file.baseURL == nil, LocalPath.components(file.path) != nil,
              isCanonicalFileURL(file.absoluteString, path: file.path) else { return nil }
        var match: (index: Int, location: URL)?
        for (index, document) in documents.enumerated() {
            // A remote URL might refer to the cloud copy of this same file.
            guard let raw = document, raw.utf8.count <= 4096,
                  let location = URL(string: raw, encodingInvalidCharacters: false),
                  documentMatches(raw, location), LocalPath.components(location.path) != nil,
                  isCanonicalFileURL(raw, path: location.path),
                  location.path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                  !location.path.contains("\\"),
                  !location.path.contains(/%[0-9a-fA-F]{2}/) else { return nil }
            if documentMatches(raw, file) {
                guard match == nil else { return nil }
                match = (index, location)
            } else if location.lastPathComponent.lowercased() == file.lastPathComponent.lowercased() {
                // The same name elsewhere may be a case variant, symlink or firmlink alias.
                return nil
            }
        }
        // Swift considers composed and decomposed names equal. Only probe a byte-different
        // spelling after the entire window list establishes one unambiguous candidate.
        guard let match, match.location.path.utf8.elementsEqual(file.path.utf8)
                || sameFile(match.location, file) else { return nil }
        return match.index
    }

    private nonisolated static func isCanonicalFileURL(_ raw: String, path: String) -> Bool {
        // URL(fileURLWithPath:) may decompose the name before percent encoding it on macOS.
        var components = URLComponents()
        components.scheme = "file"
        components.host = ""
        components.path = path
        return components.string?.utf8.elementsEqual(raw.utf8) == true
    }

    /// True if `frame` is the process's only open window. Apps keep surfaces of closed windows and background tabs,
    /// which are ordered out on every Space. Accessibility leaves out windows on other Spaces, so one that is ordered
    /// in there counts. `panels` are windows that Accessibility calls something else.
    static func onlyOpen(pid: pid_t, frame: CGRect, besides panels: [CGRect], primaryTop top: CGFloat,
                         surfaces: [[String: Any]], ordered: () -> Set<Int>?) -> Bool {
        guard pid > 0, top.isFinite, valid(frame) else { return false }
        var found = false, panels = panels, known: Set<Int>?
        for surface in surfaces {
            guard let owner = surface[kCGWindowOwnerPID as String] as? NSNumber else { return false }
            guard owner.int32Value == pid else { continue }
            guard let layer = surface[kCGWindowLayer as String] as? Int,
                  let alpha = surface[kCGWindowAlpha as String] as? Double,
                  let raw = surface[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
            guard layer == 0, alpha > 0, !bounds.isEmpty else { continue }
            guard surface[kCGWindowIsOnscreen as String] as? Bool == true else {
                known = known ?? ordered()
                guard let known, let number = surface[kCGWindowNumber as String] as? Int, !known.contains(number)
                else { return false }
                continue
            }
            let place = flipped(bounds, primaryTop: top)
            if !found, matches(place, frame) { found = true }
            else if let index = panels.firstIndex(where: { matches(place, $0) }) { panels.remove(at: index) }
            else { return false }
        }
        return found
    }

    /// True if the window is only on a level above ordinary windows, like a palette or an overlay.
    static func floating(pid: pid_t, frame: CGRect, primaryTop top: CGFloat, surfaces: [[String: Any]]) -> Bool {
        let layers = surfaces.compactMap { surface -> Int? in
            guard (surface[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  surface[kCGWindowIsOnscreen as String] as? Bool == true,
                  let raw = surface[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  matches(flipped(bounds, primaryTop: top), frame) else { return nil }
            return surface[kCGWindowLayer as String] as? Int
        }
        return !layers.isEmpty && layers.allSatisfy { $0 > 0 }
    }

    /// Off-screen surfaces count as duplicates, since they may be windows on another Space.
    static func uniquelyVisible(pid: pid_t, frame: CGRect, primaryTop top: CGFloat,
                                surfaces: [[String: Any]]) -> Bool {
        guard pid > 0, top.isFinite, valid(frame) else { return false }
        var found = false
        for surface in surfaces {
            guard let owner = surface[kCGWindowOwnerPID as String] as? NSNumber else { return false }
            guard owner.int32Value == pid else { continue }
            guard let layer = surface[kCGWindowLayer as String] as? Int,
                  let alpha = surface[kCGWindowAlpha as String] as? Double,
                  let raw = surface[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return false }
            guard layer == 0 else { continue }
            guard valid(bounds) else { return false }
            guard matches(flipped(bounds, primaryTop: top), frame) else { continue }
            guard !found, alpha > 0, alpha <= 1, surface[kCGWindowIsOnscreen as String] as? Bool == true
            else { return false }
            found = true
        }
        return found
    }
}
