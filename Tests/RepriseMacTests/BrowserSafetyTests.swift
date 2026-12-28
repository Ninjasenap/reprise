import Darwin
import Foundation
@testable import RepriseMac
import Security
import Testing

struct BrowserSafetyTests {
    private typealias Profile = ProjectBrowser.Profile
    private let files = FileManager.default

    private func fixture(_ test: (URL, UUID) throws -> Void) throws {
        // Foundation maps /private/var to /var. Use the physical fixture path for O_NOFOLLOW_ANY.
        let temp = files.temporaryDirectory.path
        let base = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
        let root = base.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(root, UUID())
    }

    @Test func requirementPinsEdgeAndRejectsTheTestRunner() throws {
        let requirement = try ProjectBrowser.edgeRequirement()
        var text: CFString?
        #expect(SecRequirementCopyString(requirement, [], &text) == errSecSuccess)
        let rule = try #require(text as String?)
        for part in ["anchor apple generic", "com.microsoft.edgemac", "UBF8T346G9",
                     "1.2.840.113635.100.6.2.6", "1.2.840.113635.100.6.1.13"] {
            #expect(rule.contains(part))
        }
        #expect(throws: (any Error).self) { try ProjectBrowser.verifyRunning(getpid()) }
        #expect(throws: (any Error).self) { try ProjectBrowser.verifyRunning(0) }
    }

    @Test func onlyOneWindowOfTheExpectedProcessCanBeSelected() throws {
        func select(_ owners: [pid_t?]) throws -> Int? {
            try ProjectBrowser.soleWindow(in: Array(owners.indices), pid: 321) { owners[$0] }
        }
        #expect(try select([]) == nil)
        #expect(try select([321]) == 0)
        #expect(throws: (any Error).self) { try select([321, 321]) }
        #expect(throws: (any Error).self) { try select([nil]) }
        #expect(throws: (any Error).self) { try select([123]) }
    }

    @Test func privateDirectoriesRemainLockedAcrossValidation() throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            #expect(flock(profile.fd, LOCK_EX | LOCK_NB) == 0)
            try profile.validate()
            let other = try Profile(root: root, project: project)
            #expect(flock(other.fd, LOCK_EX | LOCK_NB) != 0)
            #expect(try Profile(root: root, project: UUID()).url != profile.url)
        }
    }

    @Test(arguments: [0, 1, 2])
    func rejectChangedModesAtEveryPrivateLevel(_ depth: Int) throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            let path = (0..<depth).reduce(profile.url) { value, _ in value.deletingLastPathComponent() }
            #expect(chmod(path.path, 0o755) == 0)
            #expect(throws: (any Error).self) { try profile.validate() }
            #expect(throws: (any Error).self) { try Profile(root: root, project: project) }
        }
    }

    @Test func privateModeRequiresExactOwnerAndNoSpecialBits() {
        var info = stat()
        info.st_uid = geteuid()
        info.st_mode = 0o700
        #expect(Profile.privateMode(info))
        info.st_mode = 0o1700
        #expect(!Profile.privateMode(info))
        info.st_mode = 0o700
        info.st_uid = geteuid() &+ 1
        #expect(!Profile.privateMode(info))
    }

    @Test func detectPrivateReplacementAndDoNotRecreateMissingPaths() throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            try files.moveItem(at: profile.url, to: root.appendingPathComponent("moved"))
            #expect(throws: (any Error).self) { try profile.validate() }
            #expect(!files.fileExists(atPath: profile.url.path))
            let replacement = try Profile(root: root, project: project)
            try replacement.validate()
            #expect(throws: (any Error).self) { try profile.validate() }
        }
    }

    @Test func detectParentReplacementEvenWhenLeafSurvives() throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            let parent = profile.url.deletingLastPathComponent()
            let saved = root.appendingPathComponent("saved")
            try files.moveItem(at: parent, to: saved)
            try files.createDirectory(at: parent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try files.moveItem(at: saved.appendingPathComponent(project.uuidString), to: profile.url)
            #expect(throws: (any Error).self) { try profile.validate() }
        }
    }

    @Test func rejectLinksAndUnsafeRoot() throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            let saved = root.appendingPathComponent("saved")
            try files.moveItem(at: profile.url, to: saved)
            try files.createSymbolicLink(at: profile.url, withDestinationURL: saved)
            #expect(throws: (any Error).self) { try profile.validate() }
            #expect(throws: (any Error).self) { try Profile(root: root, project: project) }
            #expect(chmod(root.path, 0o770) == 0)
            #expect(throws: (any Error).self) { try Profile(root: root, project: UUID()) }
        }
    }

    @Test func lockMustBeALinkWithTheExactProcessSuffix() throws {
        try fixture { root, project in
            let profile = try Profile(root: root, project: project)
            let lock = profile.url.appendingPathComponent("SingletonLock")
            #expect(!profile.ownsLock(pid: 42))
            for (target, valid) in [("fixture-42", true), ("fixture-142", false), ("-42", false),
                                    ("dir/a-42", false), ("..-42", false), ("-x-42", false),
                                    ("host--42", false), ("fixture-042", false)] {
                try files.createSymbolicLink(atPath: lock.path, withDestinationPath: target)
                #expect(profile.ownsLock(pid: 42) == valid)
                try files.removeItem(at: lock)
            }
            try Data("fixture-42".utf8).write(to: lock)
            #expect(!profile.ownsLock(pid: 42))
        }
    }
}
