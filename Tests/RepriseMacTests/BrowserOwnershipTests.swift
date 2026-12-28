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

    @Test func allowsUnrelatedAndUnlockedProfiles() throws {
        try fixture { root in
            let projects = [UUID(), UUID(), UUID()]
            try profile(root, projects[0], lock: "host-4243")
            try profile(root, projects[1], lock: "my-host.local-2147483647")
            try profile(root, projects[2])
            #expect(!Profile.mayBeDedicated(pid: pid, projects: projects, root: root))
        }
    }

    @Test func rejectsLockInAnyProjectWithoutMark() throws {
        try fixture { root in
            let owner = UUID(), other = UUID()
            let owned = try profile(root, owner, lock: "host-4242")
            try profile(root, other, lock: "host-4243")
            #expect(fgetxattr(owned.fd, "app.reprise.edge-launch.v1", nil, 0, 0, 0) == -1)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [owner, other], root: root))
            #expect(Profile.mayBeDedicated(pid: pid, projects: [other, owner], root: root))
            #expect(!Profile.mayBeDedicated(pid: pid, projects: [other], root: root))
        }
    }

    /// A project browser that is still running after Reprise has restarted, next to the ordinary Edge.
    @Test func findsProjectBrowsersFromBeforeARestart() throws {
        try fixture { root in
            let running = UUID(), closed = UUID(), damaged = UUID(), missing = UUID()
            try profile(root, running, lock: "host-4242")
            try profile(root, closed)
            try profile(root, damaged, lock: "host-0")
            #expect(Profile.dedicated(projects: [damaged, missing, closed, running], root: root) == [4242])
            #expect(Profile.dedicated(projects: [damaged, missing, closed], root: root).isEmpty)
        }
    }

    @Test func skipsMissingProfilesWithoutCreatingThem() throws {
        try fixture { root in
            let projects = (0..<ProjectBook.maximumProjects).map { _ in UUID() }
            #expect(!Profile.mayBeDedicated(pid: pid, projects: projects, root: root))
            #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)

            let owner = UUID()
            try profile(root, owner, lock: "host-4242")
            #expect(Profile.mayBeDedicated(pid: pid, projects: [UUID(), owner], root: root))
        }
    }

    @Test func rejectsInvalidInput() throws {
        try fixture { root in
            let project = UUID()
            let excess = (0...ProjectBook.maximumProjects).map { _ in UUID() }
            #expect(Profile.mayBeDedicated(pid: 0, projects: [project], root: root))
            #expect(Profile.mayBeDedicated(pid: -1, projects: [project], root: root))
            #expect(Profile.mayBeDedicated(pid: pid, projects: [], root: root))
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project, project], root: root))
            #expect(Profile.mayBeDedicated(pid: pid, projects: excess, root: root))
            let remote = try #require(URL(string: "https://example.invalid/profile"))
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project], root: remote))
        }
    }

    @Test func rejectsRepeatedOwnerAcrossProfiles() throws {
        try fixture { root in
            let projects = [UUID(), UUID()]
            for project in projects { try profile(root, project, lock: "host-4243") }
            #expect(Profile.mayBeDedicated(pid: pid, projects: projects, root: root))
        }
    }

    @Test(arguments: [
        "host", "host-", "-4243", "host-0", "host-04243", "host-+4243", "host--4243",
        "host-2147483648", "host-99999999999", "host-4243 ", "/tmp/host-4243", " host-4243", "h\u{F6}st-4243",
    ])
    func rejectsMalformedLock(target: String) throws {
        try fixture { root in
            let project = UUID()
            try profile(root, project, lock: target)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project], root: root))
        }
    }

    @Test func rejectsRegularFileLock() throws {
        try fixture { root in
            let project = UUID()
            let profile = try profile(root, project)
            let file = openat(profile.fd, "SingletonLock", O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            try #require(file >= 0)
            close(file)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project], root: root))
        }
    }

    @Test func rejectsHardLinkedLock() throws {
        try fixture { root in
            let project = UUID()
            let profile = try profile(root, project, lock: "host-4243")
            try #require(linkat(profile.fd, "SingletonLock", profile.fd, "Other", 0) == 0)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project], root: root))
        }
    }

    @Test func rejectsWrongProfileMode() throws {
        try fixture { root in
            let project = UUID()
            let profile = try profile(root, project, lock: "host-4243")
            try #require(fchmod(profile.fd, 0o755) == 0)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [project], root: root))
        }
    }

    @Test func rejectsLinkedProfile() throws {
        try fixture { root in
            let real = UUID(), linked = UUID()
            let profile = try profile(root, real)
            let path = profile.url.deletingLastPathComponent().appendingPathComponent(linked.uuidString).path
            try #require(symlink(real.uuidString, path) == 0)
            #expect(Profile.mayBeDedicated(pid: pid, projects: [linked], root: root))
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
