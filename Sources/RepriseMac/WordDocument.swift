import AppKit
import Darwin
import RepriseCore
import Security

@MainActor
package enum WordDocument {
    private enum Failure: String, LocalizedError {
        case permission = "Reprise saknar åtkomst till fönsterstyrning."
        case file = "Välj en lokal Word-fil i formatet .docx. Filen måste finnas på datorn och får inte vara en länk."
        case identity = "Reprise kunde inte verifiera Microsoft Word i mappen Program."
        case uncertain = "Reprise kunde inte identifiera ett enda Word-fönster för dokumentet. Kontrollera Word."
        case changed = "Arbetsytan eller dokumentet har ändrats. Försök igen."
        case pending = "Reprise väntar redan på dokumentet i Word."
        case launch = "Reprise kunde inte bekräfta att Word öppnade dokumentet. Kontrollera Word."

        var errorDescription: String? { rawValue }
    }

    private nonisolated static let bundleID = "com.microsoft.Word"
    private nonisolated static let team = "UBF8T346G9"
    private nonisolated static let bundle = URL(fileURLWithPath: "/Applications/Microsoft Word.app", isDirectory: true)
    private nonisolated static let binary = bundle.appendingPathComponent("Contents/MacOS/Microsoft Word", isDirectory: false)
    private static var pending = Set<LocalFile.Identity>()

    package static func open(_ document: URL, stillCurrent: @MainActor () -> Bool) async throws -> ManagedWindow {
        func checkScope() throws {
            guard !Task.isCancelled, stillCurrent() else { throw Failure.changed }
            guard ManagedWindow.trusted else { throw Failure.permission }
        }

        try checkScope()
        let file = try LocalFile(document)
        guard pending.insert(file.identity).inserted else { throw Failure.pending }
        defer { pending.remove(file.identity) }
        try await Task.detached(priority: .userInitiated) { try verifyInstallation() }.value
        try checkScope()
        try file.validate()

        // Establish one signed process before giving it the document URL.
        let app: NSRunningApplication
        if let running = try soleApplication() {
            app = running
        } else {
            do { app = try await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration()) }
            catch { throw Failure.launch }
        }
        try checkScope()
        let pid = app.processIdentifier
        guard pid > 0, let launched = app.launchDate else { throw Failure.identity }
        try await Task.detached(priority: .userInitiated) { try verifyRunning(pid) }.value

        func validate() throws {
            try checkScope()
            guard !app.isTerminated, app.processIdentifier == pid, app.launchDate == launched,
                  app.bundleIdentifier == bundleID, app.bundleURL?.path == bundle.path,
                  app.executableURL?.path == binary.path, try soleApplication()?.isEqual(app) == true
            else { throw Failure.identity }
            try file.validate()
        }

        let deadline = ContinuousClock.now + .seconds(15)
        while !app.isFinishedLaunching {
            try validate()
            guard ContinuousClock.now < deadline else { throw Failure.launch }
            try await pause()
        }

        return try await resolve(validate: validate, lookup: {
            do {
                guard let window = try ManagedWindow.verifiedDocument(in: app, file: document) else { return nil }
                guard window.belongs(to: app), window.represents(document: document) else { throw Failure.uncertain }
                return window
            } catch { throw Failure.uncertain }
        }, request: {
            let opened: NSRunningApplication
            do {
                opened = try await NSWorkspace.shared.open([document], withApplicationAt: bundle,
                                                          configuration: configuration())
            } catch { throw Failure.launch }
            guard opened.isEqual(app), opened.processIdentifier == pid, opened.launchDate == launched
            else { throw Failure.uncertain }
        })
    }

    private static func configuration() -> NSWorkspace.OpenConfiguration {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        config.promptsUserIfNeeded = false
        config.allowsRunningApplicationSubstitution = false
        config.createsNewApplicationInstance = false
        return config
    }

    private static func soleApplication() throws -> NSRunningApplication? {
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard instances.count <= 1 else { throw Failure.uncertain }
        return instances.first
    }

    /// An uncertain lookup aborts. Only a confirmed absence permits one open request.
    static func resolve<Handle>(validate: () throws -> Void, lookup: () throws -> Handle?,
                                request: () async throws -> Void) async throws -> Handle {
        try validate()
        if let existing = try lookup() {
            try validate()
            return existing
        }
        try validate()
        try await request()
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            try validate()
            if let window = try lookup() {
                try validate()
                return window
            }
            try await pause()
        }
        throw Failure.uncertain
    }

    private static func pause() async throws {
        do { try await Task.sleep(for: .milliseconds(150)) }
        catch { throw Failure.changed }
    }

    // Apple TN3127 describes both distribution channels. Verify the signed team
    // separately because Mac App Store apps have an Apple leaf certificate.
    nonisolated static func wordRequirement() throws -> SecRequirement {
        let rule = """
        anchor apple generic and identifier "\(bundleID)" and (
            certificate leaf[field.1.2.840.113635.100.6.1.9] or (
                certificate 1[field.1.2.840.113635.100.6.2.6]
                and certificate leaf[field.1.2.840.113635.100.6.1.13]
                and certificate leaf[subject.OU] = "\(team)"
            )
        )
        """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw Failure.identity }
        return requirement
    }

    private nonisolated static func verifyTeam(_ code: SecStaticCode) throws {
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String == team
        else { throw Failure.identity }
    }

    private nonisolated static func verifyInstallation() throws {
        var code: SecStaticCode?
        guard binary.resolvingSymlinksInPath().path == binary.path,
              let installation = Bundle(url: bundle), installation.bundleIdentifier == bundleID,
              installation.executableURL?.path == binary.path,
              SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, .noNetworkAccess, try wordRequirement()) == errSecSuccess
        else { throw Failure.identity }
        try verifyTeam(code)
    }

    nonisolated static func verifyRunning(_ pid: pid_t) throws {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        var signed: SecStaticCode?
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, .noNetworkAccess, try wordRequirement()) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed else { throw Failure.identity }
        try verifyTeam(signed)
    }

    private enum CreationFailure: String, LocalizedError {
        case location = "Välj en egen lokal mapp där bara du får skriva och ett filnamn som slutar på .docx. Undvik länkar i sökvägen."
        case exists = "Det finns redan ett objekt med det namnet. Välj ett annat namn. Inget har skrivits över."
        case write = "Reprise kunde inte skapa Word-dokumentet. Inget har skrivits över."
        case uncertain = "Word-dokumentet skapades, men Reprise kunde inte bekräfta platsen. Kontrollera mappen."

        var errorDescription: String? { rawValue }
    }

    /// Creates a blank document at exactly the path selected by the caller. Never replaces an existing item.
    package static func createBlank(at file: URL) throws {
        guard (try? ProjectResources(tabs: [], chat: nil, document: file)) != nil else {
            throw CreationFailure.location
        }
        let folder = file.deletingLastPathComponent().path
        let name = file.lastPathComponent
        guard LocalFile.localPath(file.path) else { throw CreationFailure.location }
        let (directory, parent) = try openFolder(folder)
        defer { _ = Darwin.close(directory) }

        // Early check for a clear error. The exclusive rename below is the actual guarantee.
        var existing = stat()
        if fstatat(directory, name, &existing, AT_SYMLINK_NOFOLLOW) == 0 { throw CreationFailure.exists }
        guard errno == ENOENT else { throw CreationFailure.write }

        let stage = ".reprise-\(UUID().uuidString).tmp"
        let descriptor = Darwin.openat(
            directory, stage, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600)
        )
        guard descriptor >= 0 else { throw CreationFailure.write }
        defer { _ = Darwin.close(descriptor) }

        var created = stat()
        guard fstat(descriptor, &created) == 0 else { throw CreationFailure.write }
        let identity = LocalFile.Identity(device: created.st_dev, inode: created.st_ino)
        var published = false
        defer {
            // Remove the stage only while its name still refers to the file created here.
            if !published, entry(stage, in: directory, matches: identity) {
                _ = unlinkat(directory, stage, 0)
            }
        }

        let contents = BlankWordPackage.data()
        guard write(contents, to: descriptor), fsync(descriptor) == 0 else { throw CreationFailure.write }

        var info = stat()
        var volume = statfs()
        guard fstat(descriptor, &info) == 0, fstatfs(descriptor, &volume) == 0,
              LocalFile.permitted(info, volume: volume.f_flags),
              info.st_uid == geteuid(), info.st_mode & 0o7777 == 0o600,
              info.st_size == off_t(contents.count),
              entry(stage, in: directory, matches: identity) else {
            throw CreationFailure.write
        }

        // The selected path must still lead to the pinned folder.
        let (currentDirectory, currentParent) = try openFolder(folder)
        _ = Darwin.close(currentDirectory)
        guard currentParent == parent, entry(stage, in: directory, matches: identity) else {
            throw CreationFailure.location
        }

        guard renameatx_np(directory, stage, directory, name, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 else {
            let code = errno
            throw code == EEXIST ? CreationFailure.exists : CreationFailure.write
        }
        published = true

        // Never delete after publication. Report an unverifiable result instead.
        guard (fsync(directory) == 0 || errno == EINVAL || errno == ENOTSUP),
              entry(name, in: directory, matches: identity),
              let result = try? LocalFile(file), result.identity == identity else {
            throw CreationFailure.uncertain
        }
    }

    private static func openFolder(_ path: String) throws -> (Int32, LocalFile.Identity) {
        func permitted(_ info: stat) -> Bool {
            info.st_mode & S_IFMT == S_IFDIR && info.st_uid == geteuid()
                && info.st_mode & (S_IWGRP | S_IWOTH) == 0
                && info.st_flags & UInt32(SF_DATALESS) == 0
        }

        var info = stat()
        // Do not stat the path first. A symlink in an ancestor could lead off the local volume.
        guard LocalFile.localPath(path) else { throw CreationFailure.location }
        let descriptor = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { throw CreationFailure.location }
        var volume = statfs()
        guard fstat(descriptor, &info) == 0, fstatfs(descriptor, &volume) == 0,
              permitted(info), LocalFile.local(volume.f_flags) else {
            _ = Darwin.close(descriptor)
            throw CreationFailure.location
        }
        return (descriptor, LocalFile.Identity(device: info.st_dev, inode: info.st_ino))
    }

    private static func entry(_ name: String, in directory: Int32, matches identity: LocalFile.Identity) -> Bool {
        var info = stat()
        return fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0
            && info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1
            && LocalFile.Identity(device: info.st_dev, inode: info.st_ino) == identity
    }

    private static func write(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base + offset, bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }

    /// Pin the inode until AX confirms the document. Never read document contents.
    final class LocalFile {
        struct Identity: Hashable {
            let device: dev_t
            let inode: ino_t
        }

        private let url: URL
        private let descriptor: Int32
        let identity: Identity

        init(_ url: URL) throws {
            guard (try? ProjectResources(tabs: [], chat: nil, document: url)) != nil else { throw Failure.file }
            let (fd, id) = try Self.inspect(url)
            self.url = url
            descriptor = fd
            identity = id
        }

        deinit { close(descriptor) }

        func validate() throws {
            let (fd, current) = try Self.inspect(url)
            defer { close(fd) }
            guard current == identity else { throw Failure.changed }
        }

        static func permitted(_ info: stat, volume: UInt32) -> Bool {
            info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1
                && info.st_flags & UInt32(SF_DATALESS) == 0
                && local(volume)
        }

        fileprivate static func local(_ flags: UInt32) -> Bool {
            flags & UInt32(MNT_LOCAL | MNT_AUTOMOUNTED) == UInt32(MNT_LOCAL)
        }

        // Consult the cached mount table before even opening a metadata descriptor.
        // Recheck the actual descriptor below in case the mount table changed.
        fileprivate static func localPath(_ path: String) -> Bool {
            let capacity = getfsstat(nil, 0, MNT_NOWAIT)
            guard capacity > 0, capacity < 4096 else { return false }
            var mounts = Array(repeating: statfs(), count: Int(capacity) + 1)
            let size = Int32(mounts.count * MemoryLayout<statfs>.stride)
            let count = getfsstat(&mounts, size, MNT_NOWAIT)
            guard count > 0, count <= capacity else { return false }
            let candidate = path.lowercased()
            for mount in mounts.prefix(Int(count)) where !local(mount.f_flags) {
                let root = withUnsafeBytes(of: mount.f_mntonname) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self).lowercased()
                }
                if root.isEmpty || root == "/" || candidate == root || candidate.hasPrefix(root + "/") {
                    return false
                }
            }
            return true
        }

        private static func inspect(_ url: URL) throws -> (Int32, Identity) {
            guard localPath(url.path) else { throw Failure.file }
            let fd = Darwin.open(url.path, O_EVTONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw Failure.file }
            var info = stat()
            var volume = statfs()
            let fresh = URL(fileURLWithPath: url.path, isDirectory: false)
            guard fstat(fd, &info) == 0, fstatfs(fd, &volume) == 0, permitted(info, volume: volume.f_flags),
                  (try? fresh.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == false else {
                close(fd)
                throw Failure.file
            }
            return (fd, Identity(device: info.st_dev, inode: info.st_ino))
        }
    }
}
