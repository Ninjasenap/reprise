import Darwin
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// The identity of an app that is signed ad hoc or with a certificate of the user's own. Synthetic identifiers only.
@MainActor
struct LocalIdentityTests {
    private let id = "test.synthetic.local"
    private let a = UUID(), b = UUID()

    private func strict(_ id: String = "test.synthetic.local") throws -> LinkApp {
        try #require(LinkApp(bundleID: id, team: "ABCDE12345",
                             requirement: "identifier \"\(id)\" and anchor apple generic"))
    }

    @Test func aLocalIdentityHasExactlyOneForm() throws {
        let local = try #require(LinkApp.local(id))
        #expect(local.isLocal && local.team.isEmpty && local.requirement == "identifier \"test.synthetic.local\"")
        #expect(LinkApp(bundleID: id, team: "", requirement: "identifier \"\(id)\"") == local)
        #expect(LinkApp.localRequirement("test.a-b_c.D1") == "identifier \"test.a-b_c.D1\"")
        _ = try ResumeSignature.local(id)
        // A Kelvin sign is equal to K as text, but is another string.
        let kelvin = "identifier \"test.synthetic.\u{212A}iosk\""
        #expect(kelvin == LinkApp.localRequirement("test.synthetic.Kiosk"))
        #expect(LinkApp(bundleID: "test.synthetic.Kiosk", team: "", requirement: kelvin) == nil)
        #expect(LinkApp.local("test.synthetic.Kiosk") != nil)
    }

    @Test(arguments: [
        "identifier \"test.synthetic.other\"", "identifier \"TEST.SYNTHETIC.LOCAL\"",
        "identifier \"test.synthetic.local\" or anchor apple", "identifier \"test.synthetic.local\" and anchor apple",
        "identifier \"test.synthetic.local\" ", " identifier \"test.synthetic.local\"",
        "identifier  \"test.synthetic.local\"", "identifier\"test.synthetic.local\"",
        "identifier test.synthetic.local", "identifier \"test.synthetic.local\"\n",
        "identifier \"test.synthetic.local\" /* any */", "!identifier \"test.synthetic.local\"",
        "anchor apple", "anchor apple generic", "cdhash H\"0000000000000000000000000000000000000000\"", "",
        String(repeating: "a", count: 2_049),
    ])
    func aNearMissIsNoIdentity(_ requirement: String) {
        #expect(LinkApp(bundleID: id, team: "", requirement: requirement) == nil)
    }

    @Test func applesIdentifiersNeverGetALocalIdentity() throws {
        let apple = "com.apple.synthetic"
        #expect(LinkApp.local(apple) == nil && LinkApp.local("COM.APPLE.synthetic") == nil)
        #expect(LinkApp(bundleID: apple, team: "", requirement: "identifier \"\(apple)\"") == nil)
        #expect(throws: ResumeFailure.identity) { try ResumeSignature.local(apple) }
        let signed = try #require(LinkApp(bundleID: apple, team: "", requirement: "identifier \"\(apple)\" and anchor apple"))
        #expect(!signed.isLocal)
        // Neither does a malformed identifier.
        #expect(LinkApp.local("plain") == nil && LinkApp.local("test.a\" or anchor apple") == nil)
        #expect(LinkApp.local(String(repeating: "a", count: 152) + ".app") == nil)
    }

    @Test func anIdentityWithATeamIsStrictWhateverItRequires() throws {
        #expect(try !strict().isLocal)
        let weak = try #require(LinkApp(bundleID: id, team: "ABCDE12345", requirement: "identifier \"\(id)\""))
        #expect(!weak.isLocal && weak != LinkApp.local(id))
    }

    // MARK: Never from strict to local

    @Test func aLocalIdentityNeverReplacesAStrictOne() throws {
        let local = try #require(LinkApp.local(id)), strict = try strict()
        #expect(!local.mayReplace(strict))
        #expect(strict.mayReplace(local) && local.mayReplace(local) && strict.mayReplace(strict))
        let apple = try #require(LinkApp(bundleID: "com.apple.synthetic", team: "", requirement: "anchor apple"))
        #expect(apple.mayReplace(apple))
    }

    private func withLinks(_ initial: [DurableLink], _ body: (AutoLink) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let links = AutoLink(store: DurableStore(directory: root))
        if !initial.isEmpty { try links.store.save(initial, replacing: []) }
        try body(links)
    }

    /// As when the user links a window of an ad hoc build of an app that was saved with its signer.
    @Test func linkingALocalBuildKeepsTheSavedSigner() throws {
        let saved = try #require(DurableLink(app: try strict(), workspaces: [a]))
        let local = try #require(LinkApp.local(id))
        try withLinks([saved]) { (links) throws in
            #expect(throws: ResumeFailure.identity) {
                try links.commit(local, live: .init(workspaces: [b], zones: [:]), removed: [], hadRule: true,
                                 known: [a, b])
            }
            #expect(try links.store.load() == [saved])
        }
    }

    /// The user's next link of a properly signed build puts its signer in place of the local identity.
    @Test func linkingASignedBuildReplacesTheLocalIdentity() throws {
        let local = try #require(LinkApp.local(id))
        try withLinks([]) { (links) throws in
            try links.commit(local, live: .init(workspaces: [a], zones: [:]), removed: [], hadRule: false,
                             known: [a, b])
            #expect(try links.rule(for: .legacy(id))?.app == local)
            // A later link of another local build changes nothing but the workspaces.
            try links.commit(local, live: .init(workspaces: [b], zones: [:]), removed: [], hadRule: true,
                             known: [a, b])
            #expect(try links.rule(for: .legacy(id)) == DurableLink(app: local, workspaces: [a, b]))
            try links.commit(try strict(), live: .init(workspaces: [b], zones: [:]), removed: [], hadRule: true,
                             known: [a, b])
            #expect(try links.rule(for: .legacy(id)) == DurableLink(app: try strict(), workspaces: [a, b]))
        }
    }
}

/// Signature checks of a synthetic app that is compiled and signed here. A temporary folder stands in for the user's
/// home, so that the app lies in an application folder. Nothing outside that folder is touched.
struct LocalSignatureTests {
    private enum Signing { case adHoc, named(String), linkerOnly, removed }

    private struct Home {
        let url: URL
        var path: String { url.path }

        /// Sleeps for half a minute and ends, so that nothing is left running if a test stops halfway.
        private static let binary = Result<Data, any Error> {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("reprise-build-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = folder.appendingPathComponent("main.c"), output = folder.appendingPathComponent("main")
            try Data("#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n".utf8).write(to: source)
            try run("/usr/bin/xcrun", ["clang", "-o", output.path, source.path])
            return try Data(contentsOf: output)
        }

        static func run(_ tool: String, _ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
        }

        func sign(_ bundle: URL, as identifier: String? = nil) throws {
            try Self.run("/usr/bin/codesign", ["--force", "--sign", "-"]
                + (identifier.map { ["--identifier", $0] } ?? []) + [bundle.path])
        }

        func write(_ info: [String: Any], to bundle: URL) throws {
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        }

        func info(_ id: String, _ extra: [String: Any] = [:]) -> [String: Any] {
            ["CFBundleIdentifier": id, "CFBundleExecutable": "Synthetic", "CFBundleName": "Synthetic",
             "CFBundlePackageType": "APPL", "CFBundleVersion": "1"].merging(extra) { $1 }
        }

        func app(_ id: String, in folder: String = "Applications", info extra: [String: Any] = [:],
                 signing: Signing = .adHoc) throws -> URL {
            let bundle = url.appendingPathComponent(folder, isDirectory: true)
                .appendingPathComponent("Synthetic.app", isDirectory: true)
            let executable = bundle.appendingPathComponent("Contents/MacOS/Synthetic")
            try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try write(info(id, extra), to: bundle)
            try Self.binary.get().write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            switch signing {
            case .adHoc: try sign(bundle)
            case .named(let identifier): try sign(bundle, as: identifier)
            case .linkerOnly: break
            case .removed: try Self.run("/usr/bin/codesign", ["--remove-signature", executable.path])
            }
            return URL(fileURLWithPath: bundle.path, isDirectory: true)
        }
    }

    private let id = "test.synthetic.local"

    private func withHome(_ body: (Home) throws -> Void) throws {
        // The real path, since links are refused in every component and /var is one.
        let resolved = try #require(realpath(NSTemporaryDirectory(), nil))
        defer { free(resolved) }
        let home = Home(url: URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("reprise-home-" + UUID().uuidString, isDirectory: true))
        try FileManager.default.createDirectory(at: home.url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home.url) }
        try body(home)
    }

    private func strict(_ requirement: String) throws -> LinkApp {
        try #require(LinkApp(bundleID: id, team: "ABCDE12345", requirement: requirement))
    }

    @Test func aLocallySignedAppInAnApplicationFolderGetsALocalIdentity() throws {
        try withHome { (home) throws in
            let url = try home.app(id)
            let app = try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            #expect(app == LinkApp.local(id, location: "~/Applications/Synthetic.app"))
            #expect(try ResumeSignature.verify(app, at: url, home: home.path).name == "Synthetic")
            // In a subfolder too, as the web apps that a browser installs.
            let below = try home.app(id, in: "Applications/Web Apps.localized")
            #expect(try ResumeSignature.identify(bundleID: id, at: below, home: home.path)
                    == LinkApp.local(id, location: "~/Applications/Web Apps.localized/Synthetic.app"))
        }
    }

    @Test func outsideTheApplicationFoldersNothingIsAccepted() throws {
        try withHome { (home) throws in
            let url = try home.app(id), elsewhere = try home.app(id, in: "Downloads")
            let local = try #require(LinkApp.local(id))
            // The folder is an application folder only with the stand-in home.
            #expect(throws: ResumeFailure.location) { try ResumeSignature.identify(bundleID: id, at: url) }
            #expect(throws: ResumeFailure.location) { try ResumeSignature.verify(local, at: url) }
            #expect(throws: ResumeFailure.location) {
                try ResumeSignature.identify(bundleID: id, at: elsewhere, home: home.path)
            }
            #expect(throws: ResumeFailure.location) { try ResumeSignature.verify(local, at: elsewhere, home: home.path) }
        }
    }

    @Test func aStrictIdentityIsNeverSatisfiedByALocalBuild() throws {
        try withHome { (home) throws in
            let url = try home.app(id)
            for requirement in ["identifier \"\(id)\" and anchor apple generic", "identifier \"\(id)\""] {
                let saved = try strict(requirement)
                #expect(throws: ResumeFailure.identity) { try ResumeSignature.verify(saved, at: url, home: home.path) }
            }
        }
    }

    /// The weakest point of a local identity, stated in the documentation.
    @Test func anotherBuildWithTheSameIdentifierIsTheSameApp() throws {
        try withHome { (home) throws in
            let url = try home.app(id)
            let app = try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            let first = try ResumeSignature.verify(app, at: url, home: home.path)
            try home.write(home.info(id, ["CFBundleVersion": "2"]), to: url)
            try home.sign(url)
            let second = try ResumeSignature.verify(app, at: url, home: home.path)
            // The stamp is what detects a change between a check and the launch that follows.
            #expect(first.stamp != second.stamp)
        }
    }

    @Test func aBundleThatChangedAfterSigningIsRefused() throws {
        try withHome { (home) throws in
            let url = try home.app(id)
            let app = try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            try home.write(home.info(id, ["CFBundleVersion": "2"]), to: url)
            #expect(throws: ResumeFailure.identity) { try ResumeSignature.verify(app, at: url, home: home.path) }
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            }
        }
    }

    /// The strict check fails first for such an app. The local check that follows must still read every file.
    @Test func aResourceThatChangedAfterSigningIsRefused() throws {
        try withHome { (home) throws in
            let url = try home.app(id, signing: .linkerOnly)
            let resource = url.appendingPathComponent("Contents/Resources/Note.txt")
            try FileManager.default.createDirectory(at: resource.deletingLastPathComponent(),
                                                    withIntermediateDirectories: false)
            try Data("one".utf8).write(to: resource)
            try home.sign(url)
            let app = try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            #expect(app.isLocal)
            try Data("two".utf8).write(to: resource)
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            }
            #expect(throws: ResumeFailure.identity) { try ResumeSignature.verify(app, at: url, home: home.path) }
            // A file that the signature does not know is refused as well.
            try Data("one".utf8).write(to: resource)
            _ = try ResumeSignature.verify(app, at: url, home: home.path)
            try Data("new".utf8).write(to: resource.deletingLastPathComponent().appendingPathComponent("Added.txt"))
            #expect(throws: ResumeFailure.identity) { try ResumeSignature.verify(app, at: url, home: home.path) }
        }
    }

    @Test func onlyAValidSignatureThatNamesTheBundleCounts() throws {
        try withHome { (home) throws in
            let cases: [(String, String, [String: Any], Signing)] = [
                ("Other", id, [:], .named("test.synthetic.other")),
                ("Linker", id, [:], .linkerOnly),
                ("Unsigned", id, [:], .removed),
                ("Apple", "com.apple.synthetic.fixture", [:], .adHoc),
                ("Background", id, ["LSBackgroundOnly": true], .adHoc),
            ]
            for (folder, bundleID, info, signing) in cases {
                let url = try home.app(bundleID, in: "Applications/" + folder, info: info, signing: signing)
                #expect(throws: ResumeFailure.identity, "\(folder)") {
                    try ResumeSignature.identify(bundleID: bundleID, at: url, home: home.path)
                }
            }
            // The signature names another identifier than the one asked for.
            let url = try home.app(id)
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.identify(bundleID: "test.synthetic.other", at: url, home: home.path)
            }
            let other = try #require(LinkApp.local("test.synthetic.other"))
            #expect(throws: ResumeFailure.identity) { try ResumeSignature.verify(other, at: url, home: home.path) }
        }
    }

    @Test func linksAndBundlesThatAnyoneCanChangeAreRefused() throws {
        try withHome { (home) throws in
            let url = try home.app(id)
            let link = home.url.appendingPathComponent("Applications/Link.app", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            #expect(throws: ResumeFailure.location) {
                try ResumeSignature.identify(bundleID: id, at: link, home: home.path)
            }
            let app = try ResumeSignature.identify(bundleID: id, at: url, home: home.path)
            #expect(throws: ResumeFailure.location) { try ResumeSignature.verify(app, at: link, home: home.path) }
            #expect(try ResumeSignature.verify(app, at: url, home: home.path).url == url)
            try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: url.path)
            #expect(throws: ResumeFailure.location) { try ResumeSignature.verify(app, at: url, home: home.path) }
        }
    }

    @Test func theRunningProcessMustComeFromThatBundle() throws {
        try withHome { (home) throws in
            let url = try home.app(id), copy = try home.app(id, in: "Applications/Copy")
            let local = try #require(LinkApp.local(id)), other = try #require(LinkApp.local("test.synthetic.other"))
            let process = Process()
            process.executableURL = url.appendingPathComponent("Contents/MacOS/Synthetic")
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer { process.terminate() }
            let pid = process.processIdentifier

            // The new process answers within a moment.
            var captured: LinkApp?
            for _ in 0..<60 where captured == nil {
                captured = try? ResumeSignature.captureLink(bundleID: id, at: url, pid: pid, home: home.path)
                if captured == nil { usleep(50_000) }
            }
            #expect(captured == LinkApp.local(id, location: "~/Applications/Synthetic.app"))
            try ResumeSignature.verifyRunning(local, pid: pid, at: url, home: home.path)
            // Without a bundle to compare with, any application folder will do.
            try ResumeSignature.verifyRunning(local, pid: pid, home: home.path)

            func refused(_ app: LinkApp, _ pid: pid_t, at bundle: URL?, home: String) -> Bool {
                do { try ResumeSignature.verifyRunning(app, pid: pid, at: bundle, home: home) } catch { return true }
                return false
            }
            // Another copy with the same identifier, and a folder that is no application folder for the real user.
            #expect(refused(local, pid, at: copy, home: home.path))
            #expect(refused(local, pid, at: url, home: LinkPolicy.home) && refused(local, pid, at: nil, home: LinkPolicy.home))
            // Another identifier, another process, and an identity that names a signer.
            #expect(refused(other, pid, at: url, home: home.path))
            #expect(refused(local, getpid(), at: url, home: home.path) && refused(local, 0, at: url, home: home.path))
            #expect(refused(try strict("identifier \"\(id)\""), pid, at: url, home: home.path))
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.captureLink(bundleID: id, at: copy, pid: pid, home: home.path)
            }
        }
    }
}
