import Darwin
import Foundation
@testable import RepriseMac
import Testing

struct BrowserLaunchMarkTests {
    private typealias Profile = ProjectBrowser.Profile
    private let files = FileManager.default
    private let key = "app.reprise.edge-launch.v1"
    private let pid: pid_t = 4242

    private func fixture(_ test: (URL, UUID) throws -> Void) throws {
        // Use the physical fixture path for O_NOFOLLOW_ANY.
        let temp = files.temporaryDirectory.path
        let base = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
        let root = base.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(root, UUID())
    }

    private func link(_ profile: Profile, _ target: String = "host-4242") throws {
        try #require(symlinkat(target, profile.fd, "SingletonLock") == 0)
    }

    private func unlink(_ profile: Profile) throws {
        try #require(unlinkat(profile.fd, "SingletonLock", 0) == 0)
    }

    private func setMark(_ profile: Profile, _ bytes: [UInt8]) throws {
        try #require(fsetxattr(profile.fd, key, bytes, bytes.count, 0, 0) == 0)
    }

    private func mark(_ profile: Profile) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = fgetxattr(profile.fd, key, &bytes, bytes.count, 0, 0)
        try #require(count == 32)
        return Array(bytes.prefix(count))
    }

    private func expectRejected(_ profile: Profile, _ launched: Date) {
        #expect(throws: ProjectBrowser.Failure.self) {
            try profile.recordLaunch(pid: pid, launched: launched)
        }
        #expect(!profile.matchesLaunch(pid: pid, launched: launched))
    }

    @Test func markPersistsForOnlyTheSameLaunch() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            do {
                let profile = try Profile(root: root, project: project)
                try link(profile)
                #expect(!profile.matchesLaunch(pid: pid, launched: launched))
                try profile.recordLaunch(pid: pid, launched: launched)
            }
            let reopened = try Profile(root: root, project: project, create: false)
            #expect(reopened.matchesLaunch(pid: pid, launched: launched))
            #expect(!reopened.matchesLaunch(pid: pid + 1, launched: launched))
            let next = Date(timeIntervalSinceReferenceDate: launched.timeIntervalSinceReferenceDate.nextUp)
            #expect(!reopened.matchesLaunch(pid: pid, launched: next))
        }
    }

    /// A browser that an earlier build opened is marked with its launch date. The same process is still running
    /// when the next build looks, which knows it by the kernel's time.
    @Test func aMarkWithTheLaunchDateOfTheSameProcessStillCounts() throws {
        try fixture { root, project in
            let kernel = Date().addingTimeInterval(-2), launchDate = kernel.addingTimeInterval(0.009)
            let profile = try Profile(root: root, project: project)
            try link(profile)
            try profile.recordLaunch(pid: pid, launched: launchDate)
            #expect(!profile.matchesLaunch(pid: pid, launched: kernel))
            #expect(profile.matchesLaunch(pid: pid, launched: kernel, earlier: launchDate))
            #expect(!profile.matchesLaunch(pid: pid, launched: kernel, earlier: nil))
            #expect(!profile.matchesLaunch(pid: pid, launched: kernel, earlier: kernel))
            #expect(!profile.matchesLaunch(pid: pid, launched: kernel, earlier: launchDate.addingTimeInterval(1)))
            #expect(!profile.matchesLaunch(pid: pid + 1, launched: kernel, earlier: launchDate))
            // A mark from this build holds the kernel's time.
            try profile.recordLaunch(pid: pid, launched: kernel)
            #expect(profile.matchesLaunch(pid: pid, launched: kernel, earlier: launchDate))
            #expect(profile.matchesLaunch(pid: pid, launched: kernel, earlier: nil))
        }
    }

    @Test func replacedLockWithSameTargetIsRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            try link(profile)
            try profile.recordLaunch(pid: pid, launched: launched)
            try unlink(profile)
            #expect(!profile.matchesLaunch(pid: pid, launched: launched))
            try link(profile)
            #expect(!profile.matchesLaunch(pid: pid, launched: launched))
        }
    }

    @Test func changedTimestampOnSameLinkInvalidatesMarkEvenWhenFresh() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-90)
            let profile = try Profile(root: root, project: project)
            try link(profile, "fixture-2.local-4242")
            try profile.recordLaunch(pid: pid, launched: launched)
            let original = try mark(profile)
            let changed = timespec(tv_sec: Int(launched.timeIntervalSince1970) + 10, tv_nsec: 123)
            try #require(utimensat(profile.fd, "SingletonLock", [changed, changed], AT_SYMLINK_NOFOLLOW) == 0)
            #expect(!profile.matchesLaunch(pid: pid, launched: launched))
            try profile.recordLaunch(pid: pid, launched: launched)
            #expect(try mark(profile) != original)
        }
    }

    @Test func requiresPositivePIDAndActualSymlink() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            for value: pid_t in [0, -1] {
                try link(profile, "fixture-\(value)")
                #expect(throws: ProjectBrowser.Failure.self) {
                    try profile.recordLaunch(pid: value, launched: launched)
                }
                #expect(!profile.matchesLaunch(pid: value, launched: launched))
                try unlink(profile)
            }
            try Data("fixture-4242".utf8).write(to: profile.url.appendingPathComponent("SingletonLock"))
            expectRejected(profile, launched)
            #expect(fgetxattr(profile.fd, key, nil, 0, 0, 0) == -1)
        }
    }

    @Test func invalidTargetsAreRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            for target in ["4242", "-4242", "..-4242", "host-4243", "host-04242", "host-+4242",
                           "host-4242x", "/tmp/host-4242", "ho st-4242", "host--4242",
                           "dir\\host-4242", "dir:host-4242", "host\u{200B}name-4242"] {
                try link(profile, target)
                expectRejected(profile, launched)
                try unlink(profile)
            }
        }
    }

    @Test func invalidLaunchTimesAndStaleLocksAreRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            try link(profile)
            for date in [Date(timeIntervalSince1970: 0), .distantFuture,
                         Date(timeIntervalSinceReferenceDate: .nan),
                         Date(timeIntervalSinceReferenceDate: .infinity)] {
                expectRejected(profile, date)
            }
            let old = timespec(tv_sec: Int(launched.timeIntervalSince1970) - 60, tv_nsec: 0)
            try #require(utimensat(profile.fd, "SingletonLock", [old, old], AT_SYMLINK_NOFOLLOW) == 0)
            expectRejected(profile, launched)
        }
    }

    @Test func malformedMarksAreRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            try link(profile)
            try profile.recordLaunch(pid: pid, launched: launched)
            let valid = try mark(profile)
            for bytes in [Array(valid.dropLast()), valid + [0], [UInt8](repeating: 0, count: 32)] {
                try setMark(profile, bytes)
                #expect(!profile.matchesLaunch(pid: pid, launched: launched))
            }
            try setMark(profile, valid)
            #expect(profile.matchesLaunch(pid: pid, launched: launched))
        }
    }

    @Test func missingStateIsNeverCreated() throws {
        try fixture { root, project in
            #expect(throws: ProjectBrowser.Failure.self) {
                _ = try Profile(root: root, project: project, create: false)
            }
            #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)

            let profile = try Profile(root: root, project: project)
            expectRejected(profile, Date().addingTimeInterval(-1))
            #expect(try files.contentsOfDirectory(atPath: profile.url.path).isEmpty)
            #expect(fgetxattr(profile.fd, key, nil, 0, 0, 0) == -1)
        }
    }

    @Test func changedPermissionsAreRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let profile = try Profile(root: root, project: project)
            try link(profile)
            try profile.recordLaunch(pid: pid, launched: launched)
            try #require(fchmod(profile.fd, 0o755) == 0)
            expectRejected(profile, launched)
            try #require(fchmod(profile.fd, 0o700) == 0)
            #expect(profile.matchesLaunch(pid: pid, launched: launched))
        }
    }

    @Test func copiedMarkIsRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let original = try Profile(root: root, project: project)
            let other = try Profile(root: root, project: UUID())
            try link(original)
            try link(other)
            try original.recordLaunch(pid: pid, launched: launched)
            try setMark(other, mark(original))
            #expect(original.matchesLaunch(pid: pid, launched: launched))
            #expect(!other.matchesLaunch(pid: pid, launched: launched))
        }
    }

    @Test func sameDirectoryUnderAnotherProjectIsRejected() throws {
        try fixture { root, project in
            let launched = Date().addingTimeInterval(-1)
            let original = try Profile(root: root, project: project)
            try link(original)
            try original.recordLaunch(pid: pid, launched: launched)

            let otherProject = UUID()
            let moved = original.url.deletingLastPathComponent().appendingPathComponent(otherProject.uuidString)
            try #require(rename(original.url.path, moved.path) == 0)
            let other = try Profile(root: root, project: otherProject, create: false)
            var before = stat(), after = stat()
            try #require(fstat(original.fd, &before) == 0 && fstat(other.fd, &after) == 0)
            #expect(before.st_dev == after.st_dev && before.st_ino == after.st_ino)
            #expect(!other.matchesLaunch(pid: pid, launched: launched))
            #expect(!original.matchesLaunch(pid: pid, launched: launched))
        }
    }
}
