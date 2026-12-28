import AppKit
import Darwin
import Security

/// Asks the installed Edge for a new window in a user-named existing profile.
/// Checks only that the named directory exists. Never reads profile data, sends links, or adopts the resulting process or window.
@MainActor
package struct ProfileLauncher {
    package enum Mode: Sendable {
        /// The user chose to open a window, so a running Edge is expected.
        case explicit
        /// Any running Edge, including an isolated project profile, prevents the launch.
        case onlyIfAbsent
    }

    /// One running process with Edge's bundle identifier.
    package struct Running: Hashable, Sendable {
        package let pid: pid_t
        package let launched: Date?

        package init(pid: pid_t, launched: Date?) {
            self.pid = pid
            self.launched = launched
        }
    }

    package enum Outcome: Equatable, Sendable { case requested, alreadyRunning }

    package enum Failure: String, LocalizedError {
        case stale = "Arbetsytan ändrades innan Edge öppnades."
        case identity = "Reprise kunde inte verifiera Microsoft Edge i mappen Program."
        case policy = "macOS eller en Edge-policy hindrar Reprise från att välja en Edge-profil."
        case directory = "Reprise kunde inte bekräfta att profilmappen finns på Edges vanliga plats. Edge öppnades inte. Kontrollera mappnamnet på edge://version i rätt profil."
        case blocked = "macOS hindrar Reprise från att kontrollera profilmappen, eftersom den hör till en annan app. Edge öppnades inte. Öppna profilen själv i Edge."
        case launch = "Reprise kunde inte bekräfta att Edge öppnades. Kontrollera om ett fönster har öppnats innan du försöker igen."

        package var errorDescription: String? { rawValue }
    }

    private nonisolated static let bundleID = "com.microsoft.edgemac"
    private nonisolated static let bundlePath = "/Applications/Microsoft Edge.app"
    private nonisolated static let executablePath = bundlePath + "/Contents/MacOS/Microsoft Edge"

    private let processes: @MainActor () -> Set<Running>
    private let verify: @MainActor () async throws -> Void
    private let requireDirectory: @MainActor (ProfileDirectory) throws -> Void
    private let open: @MainActor ([String]) async throws -> Void

    package init(
        processes: @escaping @MainActor () -> Set<Running>,
        verify: @escaping @MainActor () async throws -> Void,
        requireDirectory: @escaping @MainActor (ProfileDirectory) throws -> Void,
        open: @escaping @MainActor ([String]) async throws -> Void
    ) {
        self.processes = processes
        self.verify = verify
        self.requireDirectory = requireDirectory
        self.open = open
    }

    package static var live: ProfileLauncher {
        ProfileLauncher(
            processes: {
                Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .filter { !$0.isTerminated }
                    .map { Running(pid: $0.processIdentifier, launched: $0.launchDate) })
            },
            verify: {
                try requirePolicy()
                try await Task.detached(priority: .userInitiated) { try verifyInstallation() }.value
            },
            requireDirectory: {
                try requireExisting($0, in: URL.applicationSupportDirectory
                    .appendingPathComponent("Microsoft Edge", isDirectory: true))
            },
            open: { try await openEdge($0) }
        )
    }

    /// Existence only: no directory listing and no profile file is opened.
    /// `root` must be a physical path, because a symlink in any component is refused.
    nonisolated static func requireExisting(_ directory: ProfileDirectory, in root: URL) throws {
        let path = root.appendingPathComponent(directory.name, isDirectory: true).path
        let descriptor = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard descriptor >= 0 else { throw failure(for: errno) }
        defer { close(descriptor) }
        // The volume may ignore case, so compare with the name actually stored on disk.
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { throw Failure.directory }
        let stored = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        guard stored.split(separator: "/").last.map(String.init) == directory.name else { throw Failure.directory }
    }

    /// macOS app data protection answers EPERM. The directory may well exist, so do not say otherwise.
    nonisolated static func failure(for code: Int32) -> Failure { code == EPERM ? .blocked : .directory }

    /// The complete argument list. The directory type excludes every other switch and URL.
    package nonisolated static func arguments(for directory: ProfileDirectory) -> [String] {
        ["--profile-directory=" + directory.name, "--new-window"]
    }

    /// The same check as the last step before a launch. The first call can make macOS ask the user.
    package func check(_ directory: ProfileDirectory) throws { try requireDirectory(directory) }

    /// Includes isolated project browsers. Reads process identity only, never windows.
    package func running() -> Set<Running> { processes() }

    package func launch(
        _ directory: ProfileDirectory, mode: Mode, stillCurrent: @MainActor () -> Bool
    ) async throws -> Outcome {
        guard stillCurrent() else { throw Failure.stale }
        if mode == .onlyIfAbsent, !processes().isEmpty { return .alreadyRunning }
        try await verify()
        // Verification suspends. Recheck both conditions with no suspension before the handoff.
        guard stillCurrent() else { throw Failure.stale }
        if mode == .onlyIfAbsent, !processes().isEmpty { return .alreadyRunning }
        try requireDirectory(directory)
        try await open(Self.arguments(for: directory))
        return .requested
    }

    private static func requirePolicy() throws {
        // LaunchServices ignores command arguments from a sandboxed caller.
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) == nil,
              ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              !CFPreferencesAppValueIsForced("UserDataDir" as CFString, bundleID as CFString)
        else { throw Failure.policy }
    }

    private nonisolated static func verifyInstallation() throws {
        let url = URL(fileURLWithPath: bundlePath, isDirectory: true)
        let binary = URL(fileURLWithPath: executablePath)
        var code: SecStaticCode?
        guard binary.resolvingSymlinksInPath().path == binary.path,
              let installation = Bundle(url: url), installation.bundleIdentifier == bundleID,
              installation.executableURL?.path == binary.path,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, .noNetworkAccess, try ProjectBrowser.edgeRequirement()) == errSecSuccess
        else { throw Failure.identity }
    }

    private static func openEdge(_ arguments: [String]) async throws {
        let config = NSWorkspace.OpenConfiguration()
        // LaunchServices drops arguments when it reuses a process. A new process delivers them,
        // and Edge itself forwards the request if its ordinary data directory is already in use.
        config.createsNewApplicationInstance = true
        config.allowsRunningApplicationSubstitution = false
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        config.activates = true
        config.arguments = arguments
        let app: NSRunningApplication
        do {
            app = try await NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: bundlePath, isDirectory: true), configuration: config)
        } catch { throw Failure.launch }
        // A forwarding process may already have exited, which is a normal result.
        guard app.isTerminated || app.bundleURL?.path == bundlePath else { throw Failure.launch }
    }
}
