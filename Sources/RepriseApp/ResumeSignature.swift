import Darwin
import Foundation
import os
import RepriseCore
import Security

enum ResumeFailure: String, LocalizedError {
    case location = "Appen måste ligga i en av mappar för program: Program, dina egna program eller systemets program."
    case identity = "Appens signatur kunde inte bekräftas."
    case launch = "Appen kunde inte öppnas eller bekräftas."
    var errorDescription: String? { rawValue }
}

enum ResumePolicy {
    /// The restricted alphabet also makes the identifier safe inside a requirement string.
    static func isWellFormed(_ bundleID: String) -> Bool {
        (3...155).contains(bundleID.utf8.count) && bundleID.contains(".") && bundleID.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    /// Third-party apps that a suggestion may name. Saved links have their own, wider policy.
    static func allows(_ bundleID: String) -> Bool {
        guard isWellFormed(bundleID) else { return false }
        // LaunchServices compares identifiers without regard to case.
        let folded = bundleID.lowercased()
        return !folded.hasPrefix("com.apple.") && folded != Bundle.main.bundleIdentifier?.lowercased()
    }

    /// Only a bundle directly inside /Applications, never a subfolder or another volume.
    static func isStandardLocation(_ url: URL) -> Bool {
        guard url.isFileURL, let parts = LocalPath.components(url.path), parts.count == 2 else { return false }
        return parts[0] == "Applications" && parts[1].hasSuffix(".app") && parts[1] != ".app"
    }

    /// Never shows a window.
    static func isBackground(_ info: [String: Any]) -> Bool { flag("LSBackgroundOnly", in: info) }

    /// Starts in the menu bar. Such an app can still show ordinary windows, and is then a regular app meanwhile.
    static func isMenuBar(_ info: [String: Any]) -> Bool { flag("LSUIElement", in: info) }

    /// Property lists in the wild use booleans, numbers and strings for these keys.
    private static func flag(_ key: String, in info: [String: Any]) -> Bool {
        if let number = info[key] as? NSNumber { return number.boolValue }
        if let text = info[key] as? String { return !["", "0", "no", "false"].contains(text.lowercased()) }
        return info[key] != nil
    }
}

/// A verified bundle. The stamp detects replacement between verification and launch.
struct ResumeTarget: Equatable, Sendable {
    struct Stamp: Equatable, Sendable {
        let bundleDevice: Int32, bundleInode: UInt64
        let device: Int32, inode: UInt64, size: Int64
        let seconds: Int, nanoseconds: Int
    }

    let url: URL
    let executable: URL
    let stamp: Stamp
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// Blocking disk and signature work. Call through `run`.
enum ResumeSignature {
    /// Security waits for work of its own on other threads. Checks that fill Swift's thread pool therefore never end,
    /// and nothing else in the app gets to run there again. Two at a time also spares the disk.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "se.ninjasenap.Reprise.signatures"
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    /// Fails after the limit, the time in line included, so that a check that hangs never looks like a saved link.
    static func run<Value: Sendable>(qos: QualityOfService = .userInitiated, limit: TimeInterval = 60,
                                     _ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let answered = OSAllocatedUnfairLock(initialState: false)
            @Sendable func answer(_ result: Result<Value, any Error>) {
                let first = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(with: result) }
            }
            let operation = BlockOperation { answer(Result(catching: work)) }
            operation.qualityOfService = qos
            queue.addOperation(operation)
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                operation.cancel()
                answer(.failure(ResumeFailure.identity))
            }
        }
    }

    /// Record the identity of an app the user linked while that exact process is running.
    static func captureLink(bundleID: String, at url: URL, pid: pid_t) throws -> LinkApp {
        let app = try identify(bundleID: bundleID, at: url)
        _ = try verify(app, at: url)
        try verifyRunning(app, pid: pid)
        return app
    }

    /// The identity of an installed app that need not be running. Its full signature is checked here, and again
    /// before Reprise opens it.
    static func identify(bundleID: String, at url: URL) throws -> LinkApp {
        let (_, code, team) = try inspect(url, bundleID: bundleID)
        var designated: SecRequirement?
        var text: CFString?
        guard SecCodeCopyDesignatedRequirement(code, [], &designated) == errSecSuccess, let designated,
              SecRequirementCopyString(designated, [], &text) == errSecSuccess, let text,
              let app = LinkApp(bundleID: bundleID, team: team, requirement: text as String)
        else { throw ResumeFailure.identity }
        return app
    }

    /// Verifies the current bundle in full. The designated requirement permits signed updates.
    static func verify(_ app: LinkApp, at url: URL) throws -> ResumeTarget {
        let (target, code, team) = try inspect(url, bundleID: app.bundleID)
        guard team == app.team,
              SecStaticCodeCheckValidity(code, staticFlags, try compile(app.requirement)) == errSecSuccess,
              try stamp(url, executable: target.executable) == target.stamp else { throw ResumeFailure.identity }
        return target
    }

    static func verifyRunning(_ app: LinkApp, pid: pid_t) throws {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, .noNetworkAccess, try distribution(app.bundleID)) == errSecSuccess,
              SecCodeCheckValidity(code, .noNetworkAccess, try compile(app.requirement)) == errSecSuccess
        else { throw ResumeFailure.identity }
    }

    /// Symlinks are refused in every component of both paths.
    static func stamp(_ url: URL, executable: URL) throws -> ResumeTarget.Stamp {
        func read(_ path: String, _ flags: Int32, type: mode_t) throws -> stat {
            let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | flags)
            guard fd >= 0 else { throw ResumeFailure.location }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == type, info.st_mode & 0o002 == 0
            else { throw ResumeFailure.location }
            return info
        }
        let bundle = try read(url.path, O_DIRECTORY, type: S_IFDIR)
        let binary = try read(executable.path, 0, type: S_IFREG)
        return .init(bundleDevice: bundle.st_dev, bundleInode: bundle.st_ino,
                     device: binary.st_dev, inode: binary.st_ino, size: binary.st_size,
                     seconds: binary.st_mtimespec.tv_sec, nanoseconds: binary.st_mtimespec.tv_nsec)
    }

    private static var staticFlags: SecCSFlags {
        [.noNetworkAccess, SecCSFlags(rawValue: kSecCSCheckAllArchitectures)]
    }

    private static func inspect(
        _ url: URL, bundleID: String
    ) throws -> (ResumeTarget, SecStaticCode, String) {
        guard LinkApp.allows(bundleID) else { throw ResumeFailure.identity }
        guard LinkApp.isStandardLocation(url) else { throw ResumeFailure.location }
        func information(_ code: SecStaticCode) throws -> [String: Any] {
            var raw: CFDictionary?
            guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw)
                    == errSecSuccess, let info = raw as? [String: Any] else { throw ResumeFailure.identity }
            return info
        }
        var created: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &created) == errSecSuccess, let code = created,
              let executable = try information(code)[kSecCodeInfoMainExecutable as String] as? URL,
              let root = LocalPath.components(url.path), let parts = LocalPath.components(executable.path),
              parts.count == root.count + 3, parts.starts(with: root + ["Contents", "MacOS"])
        else { throw ResumeFailure.identity }
        let before = try stamp(url, executable: executable)
        guard SecStaticCodeCheckValidity(code, staticFlags, try distribution(bundleID)) == errSecSuccess
        else { throw ResumeFailure.identity }
        // Use the property list covered by the signature, not a cached Bundle.
        let info = try information(code)
        guard info[kSecCodeInfoIdentifier as String] as? String == bundleID,
              let plist = info[kSecCodeInfoPList as String] as? [String: Any],
              plist["CFBundleIdentifier"] as? String == bundleID, !ResumePolicy.isBackground(plist),
              try stamp(url, executable: executable) == before else { throw ResumeFailure.identity }
        return (ResumeTarget(url: url, executable: executable, stamp: before), code,
                // Only Apple's own apps are accepted without a team.
                info[kSecCodeInfoTeamIdentifier as String] as? String ?? "")
    }

    static func distribution(_ bundleID: String) throws -> SecRequirement {
        guard LinkApp.allows(bundleID) else { throw ResumeFailure.identity }
        return try compile("identifier \"\(bundleID)\" and " + LinkApp.signer(bundleID))
    }

    private static func compile(_ text: String) throws -> SecRequirement {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw ResumeFailure.identity }
        return requirement
    }
}
