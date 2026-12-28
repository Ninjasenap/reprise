import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct WordRecoveryTests {
    /// Drives the production control logic with synthetic state and private temp files.
    @MainActor
    private final class Probe {
        typealias Observation = WordDocument.Observation<Int>

        let root: URL
        let document: URL
        let executable: URL
        let file: WordDocument.LocalFile
        let approved: WordDocument.ProcessState
        var process: WordDocument.ProcessState
        var current = true
        var trusted = true
        var window = 1
        var verifications = 0
        var lookups = 0
        var onVerify: () throws -> Void = {}
        var onLookup: () throws -> Void = {}

        init() throws {
            let manager = FileManager.default
            // The conventional /var alias is a symlink. Use the physical directory.
            let path = manager.temporaryDirectory.path
            let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
            root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            document = root.appendingPathComponent("Synthetic.docx", isDirectory: false)
            executable = root.appendingPathComponent("Synthetic", isDirectory: false)
            try Data("fixture".utf8).write(to: document)
            try Data("binary".utf8).write(to: executable)
            file = try WordDocument.LocalFile(document)
            approved = WordDocument.ProcessState(
                pid: 4242, launched: Date(timeIntervalSince1970: 1_000), bundleID: "com.microsoft.Word",
                bundlePath: "/Applications/Microsoft Word.app",
                binaryPath: "/Applications/Microsoft Word.app/Contents/MacOS/Microsoft Word", isReady: true)
            process = approved
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func inspect(after previous: Observation? = nil) async throws -> Observation {
            try await WordDocument.inspect(
                after: previous,
                stillCurrent: { self.current },
                trusted: { self.trusted },
                validate: {
                    try self.process.require(self.approved)
                    try self.file.validate()
                },
                stamp: { try WordDocument.ExecutableStamp(self.executable) },
                verify: {
                    self.verifications += 1
                    await Task.yield()
                    try self.onVerify()
                },
                lookup: {
                    self.lookups += 1
                    try self.onLookup()
                    return self.window
                },
                same: { $0 == $1 })
        }

        func rejection(after previous: Observation? = nil) async -> WordDocument.Failure? {
            do {
                _ = try await inspect(after: previous)
                return nil
            } catch {
                return error as? WordDocument.Failure
            }
        }

        /// Installs a different file with identical contents at the same path.
        func replace(_ url: URL) throws {
            try Data(contentsOf: url).write(to: url, options: .atomic)
        }
    }

    @Test func reconfirmsUnchangedReview() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        let confirmed = try await probe.inspect(after: review)
        #expect(confirmed.handle == review.handle)
        #expect(confirmed.executable == review.executable)
        #expect(probe.verifications == 2)
        #expect(probe.lookups == 2)
    }

    @Test func twoSpellingsNeedOneLiveLocalFileAndRejectSymlinks() throws {
        let probe = try Probe()
        let prefix = probe.document.deletingLastPathComponent().absoluteString
        let nfc = try #require(URL(string: prefix + "%C3%85rsm%C3%B6te.docx"))
        let nfd = try #require(URL(string: prefix + "A%CC%8Arsmo%CC%88te.docx"))
        #expect(nfc.path == nfd.path)
        #expect(nfc.absoluteString != nfd.absoluteString)
        #expect(!WordDocument.sameRecoveryFile(nfc, nfd))
        try Data().write(to: nfd, options: .withoutOverwriting)
        #expect(WordDocument.sameRecoveryFile(nfd, nfd))
        if FileManager.default.fileExists(atPath: nfc.path) {
            #expect(WordDocument.sameRecoveryFile(nfc, nfd))
            #expect(WordDocument.sameRecoveryFile(nfd, nfc))
        }
        #expect(!WordDocument.sameRecoveryFile(nfd, probe.document))
        try FileManager.default.removeItem(at: nfd)
        try FileManager.default.createSymbolicLink(at: nfd, withDestinationURL: probe.document)
        #expect(!WordDocument.sameRecoveryFile(nfc, nfd))
        #expect(!WordDocument.sameRecoveryFile(nfd, nfd))
    }

    @Test func rejectsExecutableReplacedDuringApproval() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        try probe.replace(probe.executable)
        #expect(await probe.rejection(after: review) == .identity)
        #expect(probe.verifications == 1)
        #expect(probe.lookups == 1)
    }

    @Test func rejectsExecutableReplacedDuringVerification() async throws {
        let probe = try Probe()
        probe.onVerify = { [unowned probe] in try probe.replace(probe.executable) }
        #expect(await probe.rejection() == .identity)
        #expect(probe.lookups == 0)
    }

    @Test func rejectsDocumentReplacedDuringApproval() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        try probe.replace(probe.document)
        #expect(await probe.rejection(after: review) == .changed)
        #expect(probe.lookups == 1)
    }

    @Test func rejectsDocumentReplacedDuringConfirmationLookup() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.onLookup = { [unowned probe] in try probe.replace(probe.document) }
        #expect(await probe.rejection(after: review) == .changed)
        #expect(probe.lookups == 2)
    }

    @Test func failedSignatureCheckPreventsLookup() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.onVerify = { throw WordDocument.Failure.identity }
        #expect(await probe.rejection(after: review) == .identity)
        #expect(probe.verifications == 2)
        #expect(probe.lookups == 1)
    }

    @Test func failedLookupNeverFallsBackToReviewedHandle() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.onLookup = { throw WordDocument.Failure.uncertain }
        #expect(await probe.rejection(after: review) == .uncertain)
        #expect(probe.lookups == 2)
    }

    @Test func rejectsChangedProcess() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        var variants = Array(repeating: probe.approved, count: 6)
        variants[0].pid += 1
        variants[1].launched = Date(timeIntervalSince1970: 2_000)
        variants[2].bundleID = "example.other"
        variants[3].bundlePath = "/Applications/Other.app"
        variants[4].binaryPath = nil
        variants[5].isReady = false
        for variant in variants {
            probe.process = variant
            #expect(await probe.rejection(after: review) == .identity)
        }
        #expect(probe.lookups == 1)
    }

    @Test func rejectsUnexpectedProcessEvenWhenUnchanged() throws {
        let probe = try Probe()
        try probe.approved.require(probe.approved)
        var variants = Array(repeating: probe.approved, count: 4)
        variants[0].pid = 0
        variants[1].launched = nil
        variants[2].isReady = false
        variants[3].bundlePath = "/Applications/Other.app"
        for variant in variants {
            #expect(throws: (any Error).self) { try variant.require(variant) }
        }
    }

    @Test func rejectsProcessChangedDuringLookup() async throws {
        let probe = try Probe()
        probe.onLookup = { [unowned probe] in probe.process.pid += 1 }
        #expect(await probe.rejection() == .identity)
        #expect(probe.lookups == 1)
    }

    @Test func rejectsChangedHandle() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.window = 2
        #expect(await probe.rejection(after: review) == .uncertain)
    }

    @Test func rejectsStaleScopeAtEachStage() async throws {
        let before = try Probe()
        before.current = false
        #expect(await before.rejection() == .changed)
        #expect(before.verifications == 0)

        let during = try Probe()
        during.onVerify = { [unowned during] in during.current = false }
        #expect(await during.rejection() == .changed)
        #expect(during.lookups == 0)

        let after = try Probe()
        after.onLookup = { [unowned after] in after.current = false }
        #expect(await after.rejection() == .changed)
        #expect(after.lookups == 1)
    }

    @Test func rejectsStaleScopeOnConfirmation() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.current = false
        #expect(await probe.rejection(after: review) == .changed)
        #expect(probe.verifications == 1)
    }

    @Test func rejectsLostAuthority() async throws {
        let probe = try Probe()
        probe.onVerify = { [unowned probe] in probe.trusted = false }
        #expect(await probe.rejection() == .permission)
        #expect(probe.lookups == 0)
    }

    @Test func rejectsCancellationBeforeStart() async throws {
        let probe = try Probe()
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await probe.rejection()
        }
        #expect(await task.value == .changed)
        #expect(probe.verifications == 0)
    }

    @Test func rejectsCancellationDuringVerification() async throws {
        let probe = try Probe()
        let review = try await probe.inspect()
        probe.onVerify = { withUnsafeCurrentTask { $0?.cancel() } }
        let task = Task { @MainActor in await probe.rejection(after: review) }
        #expect(await task.value == .changed)
        #expect(probe.verifications == 2)
        #expect(probe.lookups == 1)
    }
}
