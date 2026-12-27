import AppKit
import Darwin
import Security

/// Explicit, local Edge sessions. Never adopt a running browser after a handoff or restart.
@MainActor
public final class ProjectBrowser {
    private struct Session {
        let app: NSRunningApplication
        let launched: Date
        let directory: FileHandle
        var window: ManagedWindow?
    }

    private enum Failure: String, LocalizedError {
        case permission = "Ge Reprise åtkomst under Integritet och säkerhet > Hjälpmedel."
        case identity = "Reprise kunde inte verifiera Microsoft Edge i mappen Program."
        case policy = "macOS eller en Edge-policy hindrar Reprise från att välja en separat profil."
        case profile = "Reprise kunde inte bekräfta att projektets profilmapp är privat."
        case locked = "Projektets Edge-profil är låst. Kontrollera om projektfönstret redan är öppet."
        case launch = "Reprise kunde inte starta Microsoft Edge."
        case uncertain = "Reprise kunde inte bekräfta projektets Edge-fönster. Kontrollera Dock innan du försöker igen."

        var errorDescription: String? { rawValue }
    }

    private static let bundleID = "com.microsoft.edgemac"
    private static let bundle = URL(fileURLWithPath: "/Applications/Microsoft Edge.app", isDirectory: true)
    private static let executable = bundle.appendingPathComponent("Contents/MacOS/Microsoft Edge")
    private var sessions: [UUID: Session] = [:]
    private var pending = Set<UUID>()

    public init() {}

    public func open(project: UUID) async throws -> ManagedWindow {
        guard ManagedWindow.trusted else { throw Failure.permission }
        try Task.checkCancellation()
        guard pending.insert(project).inserted else { throw Failure.locked }
        defer { pending.remove(project) }
        if let known = sessions[project], !known.app.isTerminated {
            return try await resolve(known, project: project)
        }
        sessions[project] = nil
        // LaunchServices ignores command arguments from a sandboxed caller.
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) == nil,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              !CFPreferencesAppValueIsForced("UserDataDir" as CFString, Self.bundleID as CFString)
        else { throw Failure.policy }
        try await Self.verifyInstallation(Self.bundle, Self.executable, Self.bundleID)
        try Task.checkCancellation()
        guard ManagedWindow.trusted else { throw Failure.permission }

        let (profile, fd) = try Self.profile(project)
        let directory = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // Serialize launches across Reprise instances. Never follow or remove a stale Edge lock.
        var metadata = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0,
              fstatat(fd, "SingletonLock", &metadata, AT_SYMLINK_NOFOLLOW) == -1, errno == ENOENT
        else { throw Failure.locked }

        // LaunchServices provides the launch date required for a stable ManagedWindow identity.
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        config.activates = false
        config.arguments = [
            "--user-data-dir=" + profile.path, "--no-first-run", "--no-default-browser-check",
            "--disable-background-mode", "--new-window", "about:blank"
        ]
        let existing = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
        let started = Date()
        let app: NSRunningApplication
        do { app = try await NSWorkspace.shared.openApplication(at: Self.bundle, configuration: config) }
        catch { throw Failure.launch }
        guard !app.isTerminated, app.processIdentifier > 0,
              !existing.contains(where: { $0.isEqual(app) || $0.processIdentifier == app.processIdentifier }),
              app.bundleIdentifier == Self.bundleID, app.bundleURL?.path == Self.bundle.path,
              app.executableURL?.path == Self.executable.path, let launched = app.launchDate,
              launched >= started.addingTimeInterval(-1) else { throw Failure.uncertain }
        // Keep the launch reservation if the caller cancels or the window is slow to appear.
        let session = Session(app: app, launched: launched, directory: directory)
        sessions[project] = session
        return try await resolve(session, project: project)
    }

    private func resolve(_ session: Session, project: UUID) async throws -> ManagedWindow {
        let app = session.app
        let fd = session.directory.fileDescriptor
        let pid = app.processIdentifier
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard ManagedWindow.trusted else { throw Failure.permission }
            guard !app.isTerminated, app.launchDate == session.launched else { throw Failure.uncertain }
            let ownsProfile = Self.ownsLock(fd, pid: pid)
            if let window = session.window {
                guard ownsProfile, window.alive else { throw Failure.uncertain }
                return window
            }
            if ownsProfile, app.isFinishedLaunching,
               let window = try? ManagedWindow.focused(in: app), window.alive,
               Self.ownsLock(fd, pid: pid) {
                sessions[project]?.window = window
                return window
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw Failure.uncertain
    }

    // Validate the fixed installation off the UI thread before running any code.
    private nonisolated static func verifyInstallation(_ url: URL, _ binary: URL, _ identifier: String) async throws {
        let rule = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"UBF8T346G9\""
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard binary.resolvingSymlinksInPath().path == binary.path,
              let installation = Bundle(url: url), installation.bundleIdentifier == identifier,
              installation.executableURL?.path == binary.path,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, .noNetworkAccess, requirement) == errSecSuccess
        else { throw Failure.identity }
    }

    private static func profile(_ project: UUID) throws -> (URL, Int32) {
        var url = URL.applicationSupportDirectory
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
        var fd = Darwin.open(url.path, flags)
        guard fd >= 0 else { throw Failure.profile }
        do {
            for name in ["Reprise", "Browser", project.uuidString] {
                guard mkdirat(fd, name, 0o700) == 0 || errno == EEXIST else { throw Failure.profile }
                let next = openat(fd, name, flags)
                guard next >= 0 else { throw Failure.profile }
                close(fd)
                fd = next
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0,
                      name == "Reprise" || info.st_mode & 0o777 == 0o700 else { throw Failure.profile }
                url.appendPathComponent(name, isDirectory: true)
            }
            return (url, fd)
        } catch {
            close(fd)
            throw error
        }
    }

    private static func ownsLock(_ fd: Int32, pid: pid_t) -> Bool {
        var bytes = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = readlinkat(fd, "SingletonLock", &bytes, bytes.count)
        guard count > 0, count < bytes.count else { return false }
        let suffix = "-\(pid)".utf8
        return count > suffix.count && bytes.prefix(count).suffix(suffix.count).elementsEqual(suffix)
    }
}
