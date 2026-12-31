import AppKit
import Security
import Testing
@testable import RepriseApp

struct AppKeyIdentityTests {
    private let id = "test.synthetic.appkey"

    @Test func locationsRoundTripWithoutStoringTheHomeDirectory() throws {
        let home = "/Users/synthetic"
        for (path, stored) in [
            (home + "/Applications/Web Apps/One.app", "~/Applications/Web Apps/One.app"),
            ("/Applications/One.app", "/Applications/One.app"),
            ("/System/Applications/Utilities/One.app", "/System/Applications/Utilities/One.app"),
            (LinkPolicy.finder, LinkPolicy.finder),
        ] {
            let url = URL(fileURLWithPath: path + "/", isDirectory: true)
            #expect(LinkPolicy.canonicalLocation(of: url, home: home) == stored)
            #expect(LinkPolicy.isValidLocationString(stored))
            #expect(LinkPolicy.expandLocation(stored, home: home)?.path == path)
            #expect(LinkApp.local(id, location: stored)?.appKey == AppKey.forBundle(bundleID: id, url: url, home: home))
        }
        let outside = URL(fileURLWithPath: "/Downloads/One.app")
        #expect(LinkPolicy.canonicalLocation(of: outside, home: home) == nil)
        #expect(AppKey.forBundle(bundleID: id, url: outside).location == outside.standardizedFileURL.path)
        #expect(LinkPolicy.expandLocation("~/Applications/One.app", home: "/Users/../test") == nil)
        let legacy = try #require(LinkApp.local(id))
        #expect(legacy.isLegacy && legacy.appKey == .legacy(id))
    }

    @Test func safariUsesItsCryptexLocation() {
        let url = URL(fileURLWithPath: "/Applications/Safari.app")
        let real = LinkPolicy.cryptexApplications + "/Safari.app"
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil,
              FileManager.default.fileExists(atPath: real) else { return }
        #expect(LinkPolicy.canonicalLocation(of: url) == real)
        #expect(LinkPolicy.expandLocation(real)?.path == real)
    }

    @Test func invalidLocationsCannotBeExpandedOrSaved() {
        #expect(!LinkPolicy.isValidLocationString("") && LinkPolicy.expandLocation("") == nil)
        let limit = "/Applications/" + String(repeating: "å", count: 503) + ".app"
        #expect(limit.utf8.count == 1_024 && LinkPolicy.isValidLocationString(limit))
        for path in [
            "Applications/One.app", "/Users/someone/Applications/One.app", "/__nonexistent__/Applications/One.app",
            "~/Downloads/One.app", "~/Applications/../One.app", "/Applications/./One.app",
            "~/Applications//One.app", "/Applications/One.app/", "/Applications/One.app/Two.app",
            "~/Applications/One.APP/Two.app", "/Applications/A\0B.app", "~/Applications/A\tB.app",
            "/Applications/A\nB.app", "/Applications/A\u{2028}B.app", limit.replacingOccurrences(of: "å", with: "界"),
        ] {
            #expect(!LinkPolicy.isValidLocationString(path))
            #expect(LinkPolicy.expandLocation(path) == nil)
            #expect(LinkApp.local(id, location: path) == nil)
            #expect(LinkApp(bundleID: id, location: path, team: "ABCDE12345", requirement: "anchor apple") == nil)
        }
    }

    @Test func keysFoldBothFieldsAndOrderByIdentifierFirst() {
        let one = AppKey(bundleID: id, location: "~/Applications/One.app")
        let same = AppKey(bundleID: id.uppercased(), location: "~/Applications/ONE.app")
        let two = AppKey(bundleID: id.uppercased(), location: "~/Applications/Two.app")
        let legacy = AppKey.legacy(id.uppercased())
        let last = AppKey.legacy("test.z")
        #expect(one == same && !(same < one) && !(one < same))
        #expect(Set([one, same, two, legacy]).count == 3)
        #expect([last, two, one, legacy].sorted() == [legacy, one, two, last])
        #expect(legacy.isLegacy && legacy.dialKey == id)
        #expect(!same.isLegacy && same.dialKey == id + "|~/applications/one.app")
    }

    @Test func copiesWithTheSameIdentifierAreDistinctOnDiskAndWhileRunning() throws {
        let root = try #require(realpath(NSTemporaryDirectory(), nil))
        defer { free(root) }
        let home = URL(fileURLWithPath: String(cString: root), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        let one = home.appendingPathComponent("Applications/One.app", isDirectory: true)
        let two = home.appendingPathComponent("Applications/Two.app", isDirectory: true)
        try makeBundle(one, home: home)
        // Copy the signed bundle intact so even the code signature is identical.
        try FileManager.default.copyItem(at: one, to: two)
        let first = try ResumeSignature.identify(bundleID: id, at: one, home: home.path)
        let second = try ResumeSignature.identify(bundleID: id, at: two, home: home.path)
        #expect(first.location == "~/Applications/One.app" && second.location == "~/Applications/Two.app")
        #expect(first.isLocal && second.isLocal && first.appKey != second.appKey)
        for (app, sibling, url, other) in [(first, second, one, two), (second, first, two, one)] {
            let target = try ResumeSignature.verify(app, at: url, home: home.path)
            #expect(target.url.path == url.path)
            #expect(throws: ResumeFailure.location) { try ResumeSignature.verify(app, at: other, home: home.path) }
            let process = Process()
            process.executableURL = target.executable
            try process.run()
            defer { process.terminate(); process.waitUntilExit() }
            let pid = process.processIdentifier
            try ResumeSignature.verifyRunning(app, pid: pid, home: home.path)
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.verifyRunning(sibling, pid: pid, home: home.path)
            }

            // Ad hoc code cannot pass the distribution check. Exercise the strict path check independently.
            var guest: SecCode?
            let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
            try #require(SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess)
            let code = try #require(guest)
            func strict(_ link: LinkApp) throws -> LinkApp {
                try #require(LinkApp(bundleID: id, location: link.location, team: "ABCDE12345",
                                     requirement: link.requirement))
            }
            let own = try strict(app), wrong = try strict(sibling)
            try ResumeSignature.verifyRunningLocation(own, code: code, at: url, home: home.path)
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.verifyRunningLocation(wrong, code: code, at: nil, home: home.path)
            }
            #expect(throws: ResumeFailure.identity) {
                try ResumeSignature.verifyRunningLocation(own, code: code, at: other, home: home.path)
            }
        }
    }

    private func makeBundle(_ bundle: URL, home: URL) throws {
        let source = home.appendingPathComponent("main.c")
        let binary = bundle.appendingPathComponent("Contents/MacOS/Synthetic")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n".utf8).write(to: source)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "Synthetic", "CFBundlePackageType": "APPL",
                    "CFBundleName": "Synthetic", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        for (tool, arguments) in [("/usr/bin/xcrun", ["clang", "-o", binary.path, source.path]),
                                  ("/usr/bin/codesign", ["--force", "--sign", "-", bundle.path])] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
    }
}
