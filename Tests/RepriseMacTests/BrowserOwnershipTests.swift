import Darwin
import Foundation
import RepriseCore
@testable import RepriseMac
import Testing

struct BrowserOwnershipTests {
    private typealias Profile = ProjectBrowser.Profile
    private let files = FileManager.default
    private let pid: pid_t = 4242

    private func fixture(_ test: (URL) throws -> Void) throws {
        // Use the physical fixture path for O_NOFOLLOW_ANY.
        let temp = files.temporaryDirectory.path
        let base = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
        let root = base.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(root)
    }

    @discardableResult
    private func profile(_ root: URL, _ project: UUID, lock target: String? = nil) throws -> Profile {
        let profile = try Profile(root: root, project: project)
        if let target {
            try #require(symlinkat(target, profile.fd, "SingletonLock") == 0)
        }
        return profile
    }

    /// The process started long ago, so every lock made here is newer.
    private func holders(_ projects: [UUID], _ root: URL, launched: Date? = .distantPast) -> [pid_t: UUID] {
        Profile.holders(projects: projects, root: root) { _ in launched }
    }

    /// A project browser that is still running after Reprise has restarted, next to the ordinary Edge.
    @Test func findsTheProjectOfEveryRunningProjectBrowser() throws {
        try fixture { root in
            let first = UUID(), second = UUID(), closed = UUID(), damaged = UUID(), missing = UUID()
            let owned = try profile(root, first, lock: "host-4242")
            try profile(root, second, lock: "my-host.local-2147483647")
            try profile(root, closed)
            try profile(root, damaged, lock: "host-0")
            #expect(fgetxattr(owned.fd, "app.reprise.edge-launch.v1", nil, 0, 0, 0) == -1)
            #expect(holders([damaged, missing, closed, first, second], root) == [4242: first, .max: second])
            #expect(holders([damaged, missing, closed], root).isEmpty)
        }
    }

    @Test func skipsMissingProfilesWithoutCreatingThem() throws {
        try fixture { root in
            let projects = (0..<ProjectBook.maximumProjects).map { _ in UUID() }
            #expect(holders(projects, root).isEmpty)
            let created = try files.contentsOfDirectory(atPath: root.path)
            #expect(created.isEmpty)
        }
    }

    /// Edge leaves its lock behind if it crashes, and macOS can give the number to another process.
    @Test func aLockOlderThanItsProcessSaysNothing() throws {
        try fixture { root in
            let project = UUID()
            try profile(root, project, lock: "host-4242")
            #expect(holders([project], root, launched: Date()) == [4242: project])
            #expect(holders([project], root, launched: Date().addingTimeInterval(60)).isEmpty)
            #expect(holders([project], root, launched: nil).isEmpty)
        }
    }

    /// The ordinary Edge must not be refused because of a lock that cannot be read.
    @Test(arguments: [
        "host", "host-", "-4242", "host-0", "host-04242", "host-+4242", "host--4242",
        "host-2147483648", "host-99999999999", "host-4242 ", "/tmp/host-4242", " host-4242", "h\u{F6}st-4242",
    ])
    func aMalformedLockSaysNothing(target: String) throws {
        try fixture { root in
            let project = UUID()
            try profile(root, project, lock: target)
            #expect(holders([project], root).isEmpty)
        }
    }

    @Test func aDoubtfulLockOrProfileSaysNothing() throws {
        try fixture { root in
            let regular = UUID(), hard = UUID(), open = UUID(), linked = UUID()
            let plain = try profile(root, regular)
            let file = openat(plain.fd, "SingletonLock", O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            try #require(file >= 0)
            close(file)
            let doubled = try profile(root, hard, lock: "host-4242")
            try #require(linkat(doubled.fd, "SingletonLock", doubled.fd, "Other", 0) == 0)
            let readable = try profile(root, open, lock: "host-4242")
            try #require(fchmod(readable.fd, 0o755) == 0)
            let path = readable.url.deletingLastPathComponent().appendingPathComponent(linked.uuidString).path
            try #require(symlink(hard.uuidString, path) == 0)
            #expect(holders([regular, hard, open, linked], root).isEmpty)
        }
    }

    @Test func readsExactLockEvidence() throws {
        try fixture { root in
            let unlocked = try profile(root, UUID())
            #expect(try unlocked.readLock() == nil)

            let locked = try profile(root, UUID(), lock: "my-host.local-4242")
            let lock = try #require(try locked.readLock())
            #expect(lock.pid == pid)
            #expect(lock.target == Array("my-host.local-4242".utf8))
            #expect(lock.directory.count == 2)
            #expect(lock.fields.count == 8)
        }
    }

    @Test func treatsVanishedPinnedProfileAsUncertain() throws {
        try fixture { root in
            let profile = try profile(root, UUID())
            try files.moveItem(at: profile.url, to: root.appendingPathComponent("moved"))
            #expect(throws: ProjectBrowser.Failure.uncertain) {
                try profile.readLock()
            }
        }
    }
}
