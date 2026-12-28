import AppKit
import ApplicationServices
import Darwin
import RepriseCore
import Security

@MainActor
package enum WordDocument {
    package enum Failure: String, LocalizedError {
        case permission = "Reprise saknar åtkomst till fönsterstyrning."
        case file = "Välj en lokal Word-fil i formatet .docx. Filen måste finnas på datorn och får inte vara en länk."
        case identity = "Reprise kunde inte verifiera Microsoft Word i mappen Program."
        case uncertain = "Reprise kunde inte identifiera ett enda Word-fönster för dokumentet. Kontrollera Word."
        case notVisible = "Visa Word och dokumentet på det här skrivbordet. Ett minimerat eller dolt fönster kan inte återkopplas."
        case notUnique = "Visa dokumentet i ett eget Word-fönster. Flera kopior eller ett annat fönster utan en tydlig dokumentadress kan hindra återkopplingen."
        case changed = "Arbetsytan eller dokumentet har ändrats. Försök igen."
        case pending = "Reprise väntar redan på dokumentet i Word."
        case launch = "Reprise kunde inte bekräfta att Word öppnade dokumentet. Kontrollera Word."

        package var errorDescription: String? { rawValue }
    }

    private nonisolated static let bundleID = "com.microsoft.Word"
    private nonisolated static let team = "UBF8T346G9"
    private nonisolated static let bundle = URL(fileURLWithPath: "/Applications/Microsoft Word.app", isDirectory: true)
    private nonisolated static let binary = bundle.appendingPathComponent("Contents/MacOS/Microsoft Word", isDirectory: false)
    private static var pending = Set<LocalFile.Identity>()

    /// Metadata that changes when the file at a verified path is replaced or modified.
    struct ExecutableStamp: Equatable, Sendable {
        private let device: dev_t
        private let inode: ino_t
        private let size: off_t
        private let modified: [Int]
        private let changed: [Int]

        init(_ url: URL) throws {
            guard LocalFile.localPath(url.path) else { throw Failure.identity }
            let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { throw Failure.identity }
            defer { close(fd) }
            var info = stat()
            var volume = statfs()
            guard fstat(fd, &info) == 0, fstatfs(fd, &volume) == 0,
                  LocalFile.local(volume.f_flags), info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & UInt32(SF_DATALESS) == 0 else { throw Failure.identity }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
            changed = [info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec]
        }
    }

    struct ProcessState: Equatable {
        var pid: pid_t
        var launched: Date?
        var bundleID: String?
        var bundlePath: String?
        var binaryPath: String?
        /// Fully launched, not terminated and not hidden.
        var isReady: Bool

        func require(_ original: ProcessState) throws {
            guard self == original, pid > 0, launched != nil, isReady,
                  bundleID == WordDocument.bundleID, bundlePath == WordDocument.bundle.path,
                  binaryPath == WordDocument.binary.path
            else { throw Failure.identity }
        }
    }

    struct Observation<Handle> {
        let executable: ExecutableStamp
        let handle: Handle
    }

    /// Opaque evidence retained while a person reviews the recovery.
    @MainActor
    package struct Review {
        fileprivate let file: LocalFile
        fileprivate let app: NSRunningApplication
        fileprivate let process: ProcessState
        fileprivate let observation: Observation<ManagedWindow>

        /// Recheck the retained inode immediately before the local save.
        package func validateFile() throws { try file.validate() }
    }

    /// Finds an already open document. Never launches Word or opens the file.
    package static func reviewOpen(_ document: URL, stillCurrent: @MainActor () -> Bool) async throws -> Review {
        try requireScope(stillCurrent: stillCurrent, trusted: { ManagedWindow.trusted })
        let file = try LocalFile(document)
        guard let app = try soleApplication(), !app.isHidden else { throw Failure.notVisible }
        let process = processState(of: app)
        let observation = try await recover(file: file, app: app, process: process,
                                            after: nil, stillCurrent: stillCurrent)
        return Review(file: file, app: app, process: process, observation: observation)
    }

    /// Call only after explicit permission. The link is read once the original window's
    /// process is verified, and recovery must then find that same window and executable.
    package static func reviewLinked(_ window: ManagedWindow,
                                     stillCurrent: @MainActor () -> Bool) async throws -> (file: URL, review: Review) {
        try requireScope(stillCurrent: stillCurrent, trusted: { ManagedWindow.trusted })
        guard let app = try soleApplication(), window.belongs(to: app) else { throw Failure.identity }
        guard !app.isHidden else { throw Failure.notVisible }
        let process = processState(of: app)
        let (file, original) = try await inspectLinked(window, stillCurrent: stillCurrent,
                                                       trusted: { ManagedWindow.trusted }, validate: {
            try requireProcess(process, of: app)
            guard window.belongs(to: app) else { throw Failure.identity }
        }, stamp: {
            try ExecutableStamp(binary)
        }, verify: {
            try await verifySignature(process.pid)
        }, address: { try window.linkedWordAddress(stillCurrent: stillCurrent) })
        let observation = try await recover(file: file, app: app, process: process,
                                            after: original, stillCurrent: stillCurrent)
        return (file.url, Review(file: file, app: app, process: process, observation: observation))
    }

    /// Pin the file only after revalidating the signed address lookup. Pass the original
    /// handle and executable stamp to the independent visible-window lookup.
    static func inspectLinked<Handle>(_ window: Handle, stillCurrent: @MainActor () -> Bool,
                                      trusted: @MainActor () -> Bool, validate: () throws -> Void,
                                      stamp: () throws -> ExecutableStamp, verify: () async throws -> Void,
                                      address: () throws -> URL) async throws -> (LocalFile, Observation<Handle>) {
        let link: Observation<URL> = try await inspect(
            after: nil, stillCurrent: stillCurrent, trusted: trusted, validate: validate,
            stamp: stamp, verify: verify, lookup: {
                try requireScope(stillCurrent: stillCurrent, trusted: trusted)
                do { return try address() } catch {
                    try requireScope(stillCurrent: stillCurrent, trusted: trusted)
                    throw Failure.notUnique
                }
            }, same: { $0 == $1 })
        try requireScope(stillCurrent: stillCurrent, trusted: trusted)
        let reported = link.handle
        guard reported.baseURL == nil, ManagedWindow.parseWordAddress(reported.absoluteString) != nil
        else { throw Failure.file }
        let storage = URL(fileURLWithPath: reported.path, isDirectory: false)
        let file = try LocalFile(storage)
        if !reported.absoluteString.utf8.elementsEqual(storage.absoluteString.utf8) {
            guard sameRecoveryFile(reported, storage) else { throw Failure.file }
            try file.validate()
        }
        try requireScope(stillCurrent: stillCurrent, trusted: trusted)
        return (file, Observation(executable: link.executable, handle: window))
    }

    /// Repeats every check and requires the file, process, executable and window that were reviewed.
    package static func confirmOpen(_ review: Review,
                                    stillCurrent: @MainActor () -> Bool) async throws -> ManagedWindow {
        try await recover(file: review.file, app: review.app, process: review.process,
                          after: review.observation, stillCurrent: stillCurrent).handle
    }

    /// Validate the retained link through the signed, read-only path. Loss of
    /// the original process or handle must never fall back to an open request.
    package static func verifyLinked(_ document: URL, window: ManagedWindow,
                                     stillCurrent: @MainActor () -> Bool) async throws {
        try requireScope(stillCurrent: stillCurrent, trusted: { ManagedWindow.trusted })
        guard let app = try soleApplication(), window.belongs(to: app) else { throw Failure.identity }
        let file = try LocalFile(document)
        _ = try await recover(file: file, app: app, process: processState(of: app),
                              after: nil, mode: .linked(window), stillCurrent: stillCurrent)
    }

    private enum Inspection { case recovery, linked(ManagedWindow) }

    /// AXDialog can be a minimized standard window. Only the original
    /// window's Dock policy can later authorize a reveal.
    static func acceptsLinked<Handle>(_ candidate: Handle, original: Handle,
                                      same: (Handle, Handle) -> Bool, subrole: String,
                                      minimized: Bool, fullScreen: Bool) -> Bool {
        !fullScreen && same(candidate, original)
            && (subrole == kAXStandardWindowSubrole || (minimized && subrole == kAXDialogSubrole))
    }

    private static func recover(file: LocalFile, app: NSRunningApplication,
                                process: ProcessState, after previous: Observation<ManagedWindow>?,
                                mode: Inspection = .recovery,
                                stillCurrent: @MainActor () -> Bool) async throws -> Observation<ManagedWindow> {
        try requireScope(stillCurrent: stillCurrent, trusted: { ManagedWindow.trusted })
        // Held per call only, so an abandoned review never blocks the document.
        guard pending.insert(file.identity).inserted else { throw Failure.pending }
        defer { pending.remove(file.identity) }
        let pid = process.pid

        return try await inspect(after: previous, stillCurrent: stillCurrent, trusted: { ManagedWindow.trusted },
                                 validate: {
            try requireProcess(process, of: app)
            try file.validate()
        }, stamp: {
            try ExecutableStamp(binary)
        }, verify: {
            try await verifySignature(pid)
        }, lookup: {
            do {
                let window: ManagedWindow?
                switch mode {
                case .recovery: window = try ManagedWindow.recoverableDocument(in: app, file: file.url)
                case .linked(let retained):
                    window = try ManagedWindow.verifiedDocument(in: app, file: file.url, linked: retained)
                }
                guard let window, window.belongs(to: app), window.represents(document: file.url)
                else { throw Failure.notUnique }
                return window
            } catch { throw Failure.notUnique }
        }, same: { $0.same(as: $1) })
    }

    private static func requireProcess(_ process: ProcessState, of app: NSRunningApplication) throws {
        try processState(of: app).require(process)
        guard try soleApplication()?.isEqual(app) == true,
              let running = NSRunningApplication(processIdentifier: process.pid),
              running.isEqual(app) else { throw Failure.identity }
        try processState(of: running).require(process)
    }

    private static func verifySignature(_ pid: pid_t) async throws {
        try await Task.detached(priority: .userInitiated) {
            try verifyInstallation()
            try verifyRunning(pid)
        }.value
    }

    private static func processState(of app: NSRunningApplication) -> ProcessState {
        ProcessState(pid: app.processIdentifier, launched: app.launchDate, bundleID: app.bundleIdentifier,
                     bundlePath: app.bundleURL?.path, binaryPath: app.executableURL?.path,
                     isReady: app.isFinishedLaunching && !app.isTerminated && !app.isHidden)
    }

    private static func requireScope(stillCurrent: @MainActor () -> Bool, trusted: @MainActor () -> Bool) throws {
        guard !Task.isCancelled, stillCurrent() else { throw Failure.changed }
        guard trusted() else { throw Failure.permission }
    }

    /// Shared by review and confirmation. The stamp predates signature verification
    /// and must still match afterwards, or match the reviewed stamp on confirmation.
    static func inspect<Handle>(after previous: Observation<Handle>?,
                                stillCurrent: @MainActor () -> Bool, trusted: @MainActor () -> Bool,
                                validate: () throws -> Void, stamp: () throws -> ExecutableStamp,
                                verify: () async throws -> Void, lookup: () throws -> Handle,
                                same: (Handle, Handle) -> Bool) async throws -> Observation<Handle> {
        try requireScope(stillCurrent: stillCurrent, trusted: trusted)
        let executable = try previous?.executable ?? stamp()

        func checkpoint() throws {
            try requireScope(stillCurrent: stillCurrent, trusted: trusted)
            try validate()
            guard try stamp() == executable else { throw Failure.identity }
        }

        try checkpoint()
        try await verify()
        try checkpoint()
        let handle = try lookup()
        if let previous, !same(previous.handle, handle) { throw Failure.uncertain }
        try checkpoint()
        return Observation(executable: executable, handle: handle)
    }

    package static func open(_ document: URL, stillCurrent: @MainActor () -> Bool) async throws -> ManagedWindow {
        try await open(acquiring: { try LocalFile(document) }, created: false, stillCurrent: stillCurrent)
    }

    /// Use the original pin from creation, even if a different file now has the selected name.
    package static func open(_ created: Created, stillCurrent: @MainActor () -> Bool) async throws -> ManagedWindow {
        try await open(acquiring: created.validatedFile, created: true, stillCurrent: stillCurrent)
    }

    private static func open(acquiring acquire: @MainActor () throws -> LocalFile, created: Bool,
                             stillCurrent: @MainActor () -> Bool) async throws -> ManagedWindow {
        func checkScope() throws {
            guard !Task.isCancelled, stillCurrent() else { throw Failure.changed }
            guard ManagedWindow.trusted else { throw Failure.permission }
        }

        try checkScope()
        let file = try acquire()
        let document = file.url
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

        try validate()
        let fresh = created ? try ManagedWindow.newDocumentFilter(in: app) : nil
        return try await resolve(fresh: fresh, validate: validate, lookup: {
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
        try soleInstance(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID))
    }

    static func soleInstance<Application>(_ instances: [Application]) throws -> Application? {
        guard instances.count <= 1 else { throw Failure.uncertain }
        return instances.first
    }

    /// An uncertain lookup aborts. Only a confirmed absence permits one open request.
    /// Created files require absence before the request and a previously unseen handle afterwards.
    static func resolve<Handle>(fresh: ((Handle) -> Bool)? = nil,
                                validate: () throws -> Void, lookup: () throws -> Handle?,
                                request: () async throws -> Void) async throws -> Handle {
        try validate()
        if let existing = try lookup() {
            try validate()
            guard fresh == nil else { throw Failure.uncertain }
            return existing
        }
        try validate()
        try await request()
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            try validate()
            if let window = try lookup() {
                if let fresh, !fresh(window) { throw Failure.uncertain }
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

    /// Retain this token through binding. The closure keeps the original descriptor alive
    /// and keeps its URL out of diagnostic descriptions and reflection.
    @MainActor
    package final class Created {
        fileprivate let validatedFile: @MainActor () throws -> LocalFile

        fileprivate init(_ file: LocalFile) {
            validatedFile = {
                try file.validate()
                return file
            }
        }

        package func validate() throws { _ = try validatedFile() }
    }

    /// Creates a blank document at exactly the path selected by the caller. Never replaces an existing item.
    @discardableResult
    package static func createBlank(at file: URL) throws -> Created {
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
        return Created(result)
    }

    private nonisolated static func openFolder(_ path: String) throws -> (Int32, LocalFile.Identity) {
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

    /// AX and the file picker can encode the same Swedish name differently.
    /// Require canonically equal paths and a live match of both metadata descriptors.
    nonisolated static func sameRecoveryFile(_ lhs: URL, _ rhs: URL) -> Bool {
        guard lhs.isFileURL, rhs.isFileURL, lhs.path == rhs.path,
              ManagedWindow.documentMatches(lhs.absoluteString, rhs),
              ManagedWindow.documentMatches(rhs.absoluteString, lhs),
              (try? ProjectResources(tabs: [], chat: nil,
                                    document: URL(fileURLWithPath: lhs.path, isDirectory: false))) != nil,
              let (first, original) = try? LocalFile.inspect(lhs) else { return false }
        defer { close(first) }
        guard let (second, other) = try? LocalFile.inspect(rhs) else { return false }
        defer { close(second) }
        return original == other
    }

    package enum Availability: Equatable, Sendable {
        case ready, missing, uncertain
    }

    /// Check only a user-approved reference. Readiness is a metadata snapshot.
    /// Opening still needs Word's normal checks and a fresh file pin.
    package nonisolated static func availability(of file: URL) -> Availability {
        guard (try? ProjectResources(tabs: [], chat: nil, document: file)) != nil else { return .uncertain }
        if let (descriptor, _) = try? LocalFile.inspect(file) {
            close(descriptor)
            return .ready
        }

        // Only a missing leaf in a verified folder is evidence of absence.
        guard LocalFile.localPath(file.path),
              let (directory, _) = try? openFolder(file.deletingLastPathComponent().path) else { return .uncertain }
        defer { close(directory) }
        var info = stat()
        guard fstatat(directory, file.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == -1 else { return .uncertain }
        return errno == ENOENT ? .missing : .uncertain
    }

    /// Pin the inode until AX confirms the document. Never read document contents.
    final class LocalFile {
        struct Identity: Hashable {
            let device: dev_t
            let inode: ino_t
        }

        fileprivate let url: URL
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

        fileprivate static func inspect(_ url: URL) throws -> (Int32, Identity) {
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
