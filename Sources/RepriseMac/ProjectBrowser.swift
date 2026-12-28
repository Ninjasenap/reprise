import AppKit
import ApplicationServices
import Darwin
import RepriseCore
import Security

/// Explicit, local Edge sessions. Never adopt a running browser after a handoff or restart.
@MainActor
public final class ProjectBrowser {
    private struct Session {
        let app: NSRunningApplication
        let launched: Date
        let profile: Profile
        var window: ManagedWindow?
        let delivery: BrowserDelivery
    }

    enum Failure: String, LocalizedError {
        case changed = "Arbetsytan ändrades. Kontrollera Edge."
        case permission = "Reprise saknar åtkomst till fönsterstyrning."
        case identity = "Reprise kunde inte verifiera Microsoft Edge i mappen Program."
        case policy = "macOS eller en Edge-policy hindrar Reprise från att välja en separat profil."
        case profile = "Reprise kunde inte bekräfta att projektets profilmapp är privat."
        case locked = "Projektets Edge-profil är låst. Kontrollera om projektfönstret redan är öppet."
        case launch = "Reprise kunde inte starta Microsoft Edge."
        case uncertain = "Reprise kunde inte bekräfta projektets Edge-fönster. Kontrollera Dock innan du försöker igen."

        var errorDescription: String? { rawValue }
    }

    private nonisolated static let bundleID = "com.microsoft.edgemac"
    private static let bundle = URL(fileURLWithPath: "/Applications/Microsoft Edge.app", isDirectory: true)
    private static let executable = bundle.appendingPathComponent("Contents/MacOS/Microsoft Edge")
    private var sessions: [UUID: Session] = [:]
    private var pending = Set<UUID>()

    public init() {}

    /// Keep all windows of a known dedicated browser instance with that project's profile.
    package func sessionOwner(of window: ManagedWindow) -> UUID? {
        sessions.first { window.belongs(to: $0.value.app) }?.key
    }

    public func open(
        project: UUID,
        stillCurrent: @MainActor () -> Bool
    ) async throws -> ManagedWindow {
        try Self.requireCurrent(stillCurrent)
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard pending.insert(project).inserted else { throw Failure.locked }
        defer { pending.remove(project) }

        let session = try await Self.reserve(
            stillCurrent: stillCurrent,
            cached: { () -> Session? in
                guard let known = self.sessions[project], !known.app.isTerminated else { return nil }
                return known
            },
            verify: {
                self.sessions[project] = nil
                // LaunchServices ignores command arguments from a sandboxed caller.
                guard let task = SecTaskCreateFromSelf(nil),
                      SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) == nil,
                      ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
                      !CFPreferencesAppValueIsForced("UserDataDir" as CFString, Self.bundleID as CFString)
                else { throw Failure.policy }
                try await Self.verifyInstallation(Self.bundle, Self.executable)
            },
            prepare: { () throws -> Profile in
                guard ManagedWindow.trusted else { throw Failure.permission }
                let profile = try Profile(root: .applicationSupportDirectory, project: project)
                let fd = profile.fd
                // Serialize launches across Reprise instances. Never follow or remove a stale Edge lock.
                var metadata = stat()
                guard flock(fd, LOCK_EX | LOCK_NB) == 0,
                      fstatat(fd, "SingletonLock", &metadata, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT
                else { throw Failure.locked }
                return profile
            },
            handoff: { profile in
                // LaunchServices provides the launch date required for a stable ManagedWindow identity.
                let config = NSWorkspace.OpenConfiguration()
                config.createsNewApplicationInstance = true
                config.allowsRunningApplicationSubstitution = false
                config.addsToRecentItems = false
                config.promptsUserIfNeeded = false
                config.activates = false
                config.arguments = [
                    "--user-data-dir=" + profile.url.path, "--no-first-run", "--no-default-browser-check",
                    "--disable-background-mode", "--new-window", "about:blank"
                ]
                let existing = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
                try profile.validate()
                guard ManagedWindow.trusted else { throw Failure.permission }
                try Self.requireCurrent(stillCurrent)
                let started = Date()
                let app: NSRunningApplication
                do { app = try await NSWorkspace.shared.openApplication(at: Self.bundle, configuration: config) }
                catch {
                    try Self.requireCurrent(stillCurrent)
                    throw Failure.launch
                }
                guard !app.isTerminated, app.processIdentifier > 0,
                      !existing.contains(where: { $0.isEqual(app) || $0.processIdentifier == app.processIdentifier }),
                      app.bundleIdentifier == Self.bundleID, app.bundleURL?.path == Self.bundle.path,
                      app.executableURL?.path == Self.executable.path, let launched = app.launchDate,
                      launched >= started.addingTimeInterval(-1) else { throw Failure.uncertain }
                return Session(app: app, launched: launched, profile: profile,
                               delivery: BrowserDelivery(transport: .live(launched: launched)))
            },
            retain: { self.sessions[project] = $0 }
        )
        return try await resolve(session, project: project, stillCurrent: stillCurrent)
    }

    private static func requireCurrent(_ stillCurrent: @MainActor () -> Bool) throws {
        try Task.checkCancellation()
        guard stillCurrent() else { throw Failure.changed }
    }

    /// Reuse a live reservation or launch once. A completed launch is always validated and
    /// retained before the scope is rechecked, so a stale caller cannot cause a duplicate launch.
    static func reserve<Prepared, Reserved>(
        stillCurrent: @MainActor () -> Bool,
        cached: @MainActor () -> Reserved?,
        verify: @MainActor () async throws -> Void,
        prepare: @MainActor () throws -> Prepared,
        handoff: @MainActor (Prepared) async throws -> Reserved,
        retain: @MainActor (Reserved) -> Void
    ) async throws -> Reserved {
        try requireCurrent(stillCurrent)
        if let known = cached() { return known }
        try await verify()
        try requireCurrent(stillCurrent)
        let prepared = try prepare()
        try requireCurrent(stillCurrent)
        let reserved = try await handoff(prepared)
        retain(reserved)
        try requireCurrent(stillCurrent)
        return reserved
    }

    /// Verify the process, then poll for its window. Only a current caller may adopt it.
    static func awaitWindow<Window>(
        stillCurrent: @MainActor () -> Bool,
        verify: @MainActor () async throws -> Void,
        poll: @MainActor () throws -> Window?,
        wait: @MainActor () async throws -> Void,
        adopt: @MainActor (Window) -> Void
    ) async throws -> Window {
        try requireCurrent(stillCurrent)
        try await verify()
        try requireCurrent(stillCurrent)
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            if let window = try poll() {
                try requireCurrent(stillCurrent)
                adopt(window)
                return window
            }
            try requireCurrent(stillCurrent)
            try await wait()
            try requireCurrent(stillCurrent)
        }
        throw Failure.uncertain
    }

    private func resolve(
        _ session: Session,
        project: UUID,
        stillCurrent: @MainActor () -> Bool
    ) async throws -> ManagedWindow {
        let app = session.app
        let pid = app.processIdentifier
        return try await Self.awaitWindow(
            stillCurrent: stillCurrent,
            verify: {
                try session.profile.validate()
                try await Task.detached(priority: .userInitiated) { try Self.verifyRunning(pid) }.value
            },
            poll: { () throws -> ManagedWindow? in
                guard ManagedWindow.trusted else { throw Failure.permission }
                guard !app.isTerminated, app.processIdentifier == pid, app.launchDate == session.launched,
                      NSRunningApplication(processIdentifier: pid)?.isEqual(app) == true
                else { throw Failure.uncertain }
                try session.profile.validate()
                if app.isFinishedLaunching, session.profile.ownsLock(pid: pid),
                   let window = try Self.uniqueWindow(in: app, cached: session.window) {
                    guard ManagedWindow.trusted else { throw Failure.permission }
                    try session.profile.validate()
                    guard session.profile.ownsLock(pid: pid) else { throw Failure.uncertain }
                    return window
                }
                if session.window != nil { throw Failure.uncertain }
                return nil
            },
            wait: { try await Task.sleep(for: .milliseconds(150)) },
            adopt: { self.sessions[project]?.window = $0 }
        )
    }

    /// Hand off links at most once per dedicated window. A successful reply
    /// confirms event delivery only. The browser controls tab placement and loading.
    package func deliver(
        _ resources: ProjectResources,
        project: UUID,
        to window: ManagedWindow,
        stillCurrent: @MainActor () -> Bool
    ) async throws -> Bool {
        guard !resources.tabs.isEmpty || resources.chat != nil else { return false }
        // Shared with open(project:stillCurrent:), so the session cannot be replaced during delivery.
        guard pending.insert(project).inserted else { throw BrowserDelivery.Failure.busy }
        defer { pending.remove(project) }
        guard stillCurrent(), let session = sessions[project], session.window?.same(as: window) == true
        else { throw Failure.uncertain }
        let delivery = session.delivery
        let pid = session.app.processIdentifier
        return try await delivery.deliver(resources, to: pid) {
            guard stillCurrent() else { throw Failure.uncertain }
            try self.checkDelivery(delivery, project: project, window: window, pid: pid)
        }
    }

    private func checkDelivery(
        _ delivery: BrowserDelivery, project: UUID, window: ManagedWindow, pid: pid_t
    ) throws {
        guard !Task.isCancelled else { throw Failure.uncertain }
        guard ManagedWindow.trusted else { throw Failure.permission }
        guard let session = sessions[project], session.delivery === delivery else { throw Failure.uncertain }
        let app = session.app
        guard pid > 0, !app.isTerminated, app.isFinishedLaunching,
              app.processIdentifier == pid, app.launchDate == session.launched,
              app.bundleIdentifier == Self.bundleID, app.bundleURL?.path == Self.bundle.path,
              app.executableURL?.path == Self.executable.path,
              NSRunningApplication(processIdentifier: pid)?.isEqual(app) == true,
              let cached = session.window, cached.same(as: window),
              window.belongs(to: app), try !window.minimized() else { throw Failure.uncertain }
        guard let sole = try Self.uniqueWindow(in: app, cached: cached), sole.same(as: window)
        else { throw Failure.uncertain }
        try session.profile.validate()
        guard session.profile.ownsLock(pid: pid), !app.isTerminated, !Task.isCancelled else { throw Failure.uncertain }
    }

    // The same Apple-issued Developer ID Application requirement applies to disk and process.
    nonisolated static func edgeRequirement() throws -> SecRequirement {
        let rule = """
        anchor apple generic and identifier "\(bundleID)"
        and certificate 1[field.1.2.840.113635.100.6.2.6]
        and certificate leaf[field.1.2.840.113635.100.6.1.13]
        and certificate leaf[subject.OU] = "UBF8T346G9"
        """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw Failure.identity }
        return requirement
    }

    private nonisolated static func verifyInstallation(_ url: URL, _ binary: URL) async throws {
        var code: SecStaticCode?
        guard binary.resolvingSymlinksInPath().path == binary.path,
              let installation = Bundle(url: url), installation.bundleIdentifier == bundleID,
              installation.executableURL?.path == binary.path,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, .noNetworkAccess, try edgeRequirement()) == errSecSuccess
        else { throw Failure.identity }
    }

    nonisolated static func verifyRunning(_ pid: pid_t) throws {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, .noNetworkAccess, try edgeRequirement()) == errSecSuccess
        else { throw Failure.identity }
    }

    // Only the dedicated process is queried. Ambiguity must never select a different document.
    private static func uniqueWindow(in app: NSRunningApplication, cached: ManagedWindow?) throws -> ManagedWindow? {
        let pid = app.processIdentifier
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.5)
        func read(_ key: String, _ element: AXUIElement) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
        }
        guard let windows = read(kAXWindowsAttribute, application) as? [AnyObject] else { return nil }
        let raw = try soleWindow(in: windows, pid: pid) { value -> pid_t? in
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            var owner: pid_t = 0
            return AXUIElementGetPid(value as! AXUIElement, &owner) == .success ? owner : nil
        }
        guard let raw else { return nil }
        let element = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.5)
        guard read(kAXRoleAttribute, element) as? String == kAXWindowRole,
              read(kAXSubroleAttribute, element) as? String == kAXStandardWindowSubrole,
              let window = cached ?? (try? ManagedWindow.focused(in: app)) else { return nil }
        guard window.matches(element, owner: pid) else { throw Failure.uncertain }
        return window
    }

    nonisolated static func soleWindow<T>(in windows: [T], pid: pid_t, owner: (T) -> pid_t?) throws -> T? {
        guard let only = windows.first else { return nil }
        guard windows.count == 1, pid > 0, owner(only) == pid else { throw Failure.uncertain }
        return only
    }

    /// Pin each directory while the session lives. Reopen without creating before trusting a path again.
    struct Profile {
        private let root: URL
        private let project: UUID
        private let directories: [FileHandle]
        let url: URL
        var fd: Int32 { directories[directories.count - 1].fileDescriptor }

        init(root: URL, project: UUID, create: Bool = true) throws {
            self.root = root
            self.project = project
            let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
            var fd = Darwin.open(root.path, flags)
            guard fd >= 0 else { throw Failure.profile }
            var handles = [FileHandle(fileDescriptor: fd, closeOnDealloc: true)]
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0
            else { throw Failure.profile }
            var path = root
            for name in ["Reprise", "Browser", project.uuidString] {
                if create, mkdirat(fd, name, 0o700) != 0, errno != EEXIST { throw Failure.profile }
                fd = openat(fd, name, flags)
                guard fd >= 0 else { throw Failure.profile }
                handles.append(FileHandle(fileDescriptor: fd, closeOnDealloc: true))
                guard fstat(fd, &info) == 0, Self.privateMode(info) else { throw Failure.profile }
                if let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) {
                    acl_free(UnsafeMutableRawPointer(acl))
                    throw Failure.profile
                }
                guard errno == ENOENT else { throw Failure.profile }
                path.appendPathComponent(name, isDirectory: true)
            }
            directories = handles
            url = path
        }

        static func privateMode(_ info: stat) -> Bool {
            info.st_uid == geteuid() && info.st_mode & 0o7777 == 0o700
        }

        func validate() throws {
            let current = try Profile(root: root, project: project, create: false)
            for (pinned, reopened) in zip(directories, current.directories) {
                var old = stat(), new = stat()
                guard fstat(pinned.fileDescriptor, &old) == 0, fstat(reopened.fileDescriptor, &new) == 0,
                      old.st_dev == new.st_dev, old.st_ino == new.st_ino else { throw Failure.profile }
            }
        }

        func ownsLock(pid: pid_t) -> Bool {
            var info = stat()
            guard pid > 0, fstatat(fd, "SingletonLock", &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFLNK else { return false }
            var bytes = [UInt8](repeating: 0, count: Int(PATH_MAX))
            let count = readlinkat(fd, "SingletonLock", &bytes, bytes.count)
            let suffix = "-\(pid)".utf8
            return count > suffix.count && count < bytes.count && !bytes.prefix(count).contains(UInt8(ascii: "/"))
                && bytes.prefix(count).suffix(suffix.count).elementsEqual(suffix)
        }
    }
}
