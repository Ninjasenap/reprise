import Darwin
import Foundation
import os
import RepriseCore
import Security

enum ResumeFailure: String, LocalizedError {
    case location = "Appen måste ligga i en mapp för program: Program, dina egna program eller en av systemets mappar."
    case identity = "Appens signatur kunde inte bekräftas."
    case launch = "Appen kunde inte öppnas eller bekräftas."
    /// The check did not end in time. Nothing was compared, so the app is neither confirmed nor refused.
    case timeout = "Appens signatur hann inte kontrolleras."
    var errorDescription: String? { rawValue }

    /// Whether a failed check is an answer about the app. One that ran out of time is not, and is tried again later.
    static func settles(_ error: any Error) -> Bool { error as? ResumeFailure != .timeout }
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

    /// How many checks with each key have run out of time while their work is still running.
    private static let overdue = OSAllocatedUnfairLock(initialState: [String: Int]())

    /// Fails with `ResumeFailure.timeout` after the limit, the time in line included, so that a check that hangs
    /// never looks like a saved link. That failure says nothing about the app, so the caller may try again later.
    ///
    /// The work itself cannot be stopped. With a key, a check that ran out of time is therefore not started again
    /// while its work is still running, and the call fails at once. A check that hangs for good then holds one of
    /// the two places in line, and a second try cannot take the other.
    static func run<Value: Sendable>(qos: QualityOfService = .userInitiated, limit: TimeInterval = 60,
                                     key: String? = nil,
                                     _ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        if let key, overdue.withLock({ $0[key] != nil }) { throw ResumeFailure.timeout }
        return try await withCheckedThrowingContinuation { continuation in
            // `left` is set when the limit passes while the work is running.
            let progress = OSAllocatedUnfairLock(initialState: (answered: false, expired: false, working: false,
                                                                left: false))
            @Sendable func answer(_ result: Result<Value, any Error>) {
                let first = progress.withLock { state in
                    defer { state.answered = true }
                    return !state.answered
                }
                if first { continuation.resume(with: result) }
            }
            let operation = BlockOperation {
                // Nobody waits for work that begins after the limit.
                let wanted = progress.withLock { state in
                    state.working = !state.expired
                    return state.working
                }
                guard wanted else { return }
                let result = Result(catching: work)
                progress.withLock { state in
                    state.working = false
                    guard state.left, let key else { return }
                    overdue.withLock { $0[key] = $0[key].flatMap { $0 > 1 ? $0 - 1 : nil } }
                }
                answer(result)
            }
            operation.qualityOfService = qos
            queue.addOperation(operation)
            DispatchQueue.global().asyncAfter(deadline: .now() + limit) {
                operation.cancel()
                progress.withLock { state in
                    state.expired = true
                    guard state.working, !state.left, let key else { return }
                    state.left = true
                    overdue.withLock { $0[key, default: 0] += 1 }
                }
                answer(.failure(ResumeFailure.timeout))
            }
        }
    }

    /// Record the identity of an app the user linked while that exact process is running.
    static func captureLink(bundleID: String, at url: URL, pid: pid_t,
                            home: String = LinkPolicy.home) throws -> LinkApp {
        let app = try identify(bundleID: bundleID, at: url, home: home)
        let target = try verify(app, at: url, home: home)
        try verifyRunning(app, pid: pid, at: target.url, home: home)
        return app
    }

    /// The identity of an installed app that need not be running. Its full signature is checked here, and again
    /// before Reprise opens it. A signature for distribution gives a strict identity. Any other valid signature
    /// that names the bundle identifier gives a local one.
    static func identify(bundleID: String, at url: URL, home: String = LinkPolicy.home) throws -> LinkApp {
        let found = try inspect(url, bundleID: bundleID, signer: .either, home: home)
        guard let location = LinkPolicy.canonicalLocation(of: found.target.url, home: home) else {
            throw ResumeFailure.location
        }
        guard found.distributed else {
            guard let app = LinkApp.local(bundleID, location: location) else { throw ResumeFailure.identity }
            return app
        }
        var designated: SecRequirement?
        var text: CFString?
        guard SecCodeCopyDesignatedRequirement(found.code, [], &designated) == errSecSuccess, let designated,
              SecRequirementCopyString(designated, [], &text) == errSecSuccess, let text,
              let app = LinkApp(bundleID: bundleID, location: location, team: found.team,
                                requirement: text as String), !app.isLocal
        else { throw ResumeFailure.identity }
        return app
    }

    /// Verifies the current bundle in full. The designated requirement of a strict identity permits signed updates,
    /// and nothing else. A local identity permits any validly signed build with the same identifier. The target
    /// names the bundle's real place, which differs from `url` when that is the link to Safari.
    static func verify(_ app: LinkApp, at url: URL, home: String = LinkPolicy.home) throws -> ResumeTarget {
        let found = try inspect(url, bundleID: app.bundleID, signer: app.isLocal ? .local : .distributed, home: home)
        guard app.isLegacy || LinkPolicy.canonicalLocation(of: found.target.url, home: home)?.lowercased()
                == app.location.lowercased() else { throw ResumeFailure.location }
        guard found.team == app.team,
              SecStaticCodeCheckValidity(found.code, staticFlags, try compile(app.requirement)) == errSecSuccess,
              try stamp(found.target.url, executable: found.target.executable) == found.target.stamp
        else { throw ResumeFailure.identity }
        return found.target
    }

    /// Check the saved location and, when supplied, the exact bundle verified on disk.
    /// Legacy local identities still require an application folder.
    static func verifyRunning(_ app: LinkApp, pid: pid_t, at url: URL? = nil, home: String = LinkPolicy.home) throws {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              try app.isLocal
                || SecCodeCheckValidity(code, .noNetworkAccess, distribution(app.bundleID)) == errSecSuccess,
              SecCodeCheckValidity(code, .noNetworkAccess, try compile(app.requirement)) == errSecSuccess
        else { throw ResumeFailure.identity }
        try verifyRunningLocation(app, code: code, at: url, home: home)
    }

    /// The caller must independently verify the process signature.
    static func verifyRunningLocation(_ app: LinkApp, code: SecCode, at url: URL?, home: String) throws {
        guard app.isLocal || !app.isLegacy else { return }
        var onDisk: SecStaticCode?
        var path: CFURL?
        guard SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk,
              SecCodeCopyPath(onDisk, [], &path) == errSecSuccess, let running = path as URL?,
              LinkPolicy.isStandardLocation(running, home: home), url.map({ $0.path == running.path }) ?? true,
              app.isLegacy || LinkPolicy.canonicalLocation(of: running, home: home)?.lowercased() == app.location.lowercased()
        else { throw ResumeFailure.identity }
    }

    /// Symlinks are refused in every component of both paths. `LinkPolicy.resolved` gives the path to pass.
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

    /// Which signature a bundle must have.
    private enum Signer { case distributed, local, either }

    private struct Inspected {
        let target: ResumeTarget
        let code: SecStaticCode
        /// Empty for Apple's own apps and for a local signature.
        let team: String
        let distributed: Bool
    }

    private static func inspect(_ given: URL, bundleID: String, signer: Signer, home: String) throws -> Inspected {
        guard LinkApp.allows(bundleID) else { throw ResumeFailure.identity }
        guard let url = LinkPolicy.resolved(given, home: home) else { throw ResumeFailure.location }
        let signed = try strict(bundleID, at: url)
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
        func valid(_ requirement: SecRequirement) -> Bool {
            SecStaticCodeCheckValidity(code, staticFlags, requirement) == errSecSuccess
        }
        // The strict check comes first, so that an app signed for distribution never gets a local identity.
        let distributed = signer != .local && valid(signed)
        guard try distributed || (signer != .distributed && valid(local(bundleID)))
        else { throw ResumeFailure.identity }
        // Use the property list covered by the signature, not a cached Bundle.
        let info = try information(code)
        guard info[kSecCodeInfoIdentifier as String] as? String == bundleID,
              let plist = info[kSecCodeInfoPList as String] as? [String: Any],
              plist["CFBundleIdentifier"] as? String == bundleID, !ResumePolicy.isBackground(plist),
              try stamp(url, executable: executable) == before else { throw ResumeFailure.identity }
        // Only Apple's own apps are accepted without a team. A local identity names none.
        let team = distributed ? info[kSecCodeInfoTeamIdentifier as String] as? String ?? "" : ""
        return Inspected(target: ResumeTarget(url: url, executable: executable, stamp: before), code: code,
                         team: team, distributed: distributed)
    }

    /// What a strict identity demands of the bundle at `url`. Finder lies among helpers that must never be linked
    /// or opened, so its place is accepted for Finder alone, signed by Apple itself.
    private static func strict(_ bundleID: String, at url: URL) throws -> SecRequirement {
        guard url.path == LinkPolicy.finder else { return try distribution(bundleID) }
        guard bundleID == LinkPolicy.finderID else { throw ResumeFailure.location }
        return try compile("identifier \"\(bundleID)\" and anchor apple")
    }

    static func distribution(_ bundleID: String) throws -> SecRequirement {
        guard LinkApp.allows(bundleID) else { throw ResumeFailure.identity }
        return try compile("identifier \"\(bundleID)\" and " + LinkApp.signer(bundleID))
    }

    /// Any valid signature that names the identifier. Never for Apple's identifiers.
    static func local(_ bundleID: String) throws -> SecRequirement {
        guard let app = LinkApp.local(bundleID) else { throw ResumeFailure.identity }
        return try compile(app.requirement)
    }

    private static func compile(_ text: String) throws -> SecRequirement {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw ResumeFailure.identity }
        return requirement
    }
}
