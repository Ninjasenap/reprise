import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct LinkedWordReviewTests {
    private typealias Observation = WordDocument.Observation<Int>

    @MainActor
    private final class Probe {
        let root: URL
        let executable: URL
        let document: URL
        let expected = WordDocument.ProcessState(
            pid: 123, launched: Date(timeIntervalSince1970: 123), bundleID: "com.microsoft.Word",
            bundlePath: "/Applications/Microsoft Word.app",
            binaryPath: "/Applications/Microsoft Word.app/Contents/MacOS/Microsoft Word", isReady: true)
        var process: WordDocument.ProcessState
        var trusted = true, current = true
        var events: [String] = []
        var onVerify: () throws -> Void = {}
        var onRead: () throws -> Void = {}

        init() throws {
            process = expected
            let files = FileManager.default
            let path = files.temporaryDirectory.path
            let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
            root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            document = root.appendingPathComponent("Synthetic.docx", isDirectory: false)
            executable = root.appendingPathComponent("Synthetic", isDirectory: false)
            try Data().write(to: document)
            try Data().write(to: executable)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func read(_ reported: URL? = nil) async throws -> (WordDocument.LocalFile, Observation) {
            try await WordDocument.inspectLinked(
                7, stillCurrent: { current }, trusted: { trusted },
                validate: { try process.require(expected) },
                stamp: { try WordDocument.ExecutableStamp(executable) },
                verify: {
                    events.append("verify")
                    await Task.yield()
                    try onVerify()
                },
                address: {
                    events.append("address")
                    try onRead()
                    return reported ?? document
                })
        }

        func recover(_ file: WordDocument.LocalFile, after original: Observation, handle: Int) async throws {
            _ = try await WordDocument.inspect(
                after: original, stillCurrent: { current }, trusted: { trusted },
                validate: { try process.require(expected); try file.validate() },
                stamp: { try WordDocument.ExecutableStamp(executable) },
                verify: { events.append("verify") },
                lookup: { events.append("visible"); return handle },
                same: { $0 == $1 })
        }
    }

    @Test func pinsTheSameSwedishNameAcrossUnicodeSpellingsAndRejectsReplacement() async throws {
        let probe = try Probe()
        var components = URLComponents()
        components.scheme = "file"
        components.host = ""
        components.path = probe.root.path + "/Årsmöte.docx"
        let reported = try #require(components.url)
        let storage = URL(fileURLWithPath: reported.path, isDirectory: false)
        try Data().write(to: storage)
        let (file, first) = try await probe.read(reported)
        let expected = try WordDocument.LocalFile(storage)
        #expect(file.identity == expected.identity)
        try await probe.recover(file, after: first, handle: 7)
        try Data([1]).write(to: storage, options: .atomic)
        await #expect(throws: WordDocument.Failure.changed) {
            try await probe.recover(file, after: first, handle: 7)
        }
    }

    enum Change: CaseIterable { case signature, staleProcess, executable, permission, scope }

    @Test(arguments: Change.allCases)
    func invalidAuthorityPreventsAddressRead(_ change: Change) async throws {
        let probe = try Probe()
        probe.onVerify = { [unowned probe] in
            switch change {
            case .signature: throw WordDocument.Failure.identity
            case .staleProcess: probe.process.launched = Date(timeIntervalSince1970: 456)
            case .executable: try Data([1]).write(to: probe.executable, options: .atomic)
            case .permission: probe.trusted = false
            case .scope: probe.current = false
            }
        }
        let reason: WordDocument.Failure = change == .permission ? .permission : change == .scope ? .changed : .identity
        await #expect(throws: reason) { _ = try await probe.read() }
        #expect(probe.events == ["verify"])
    }

    @Test func rejectsWrongApplicationBeforeVerificationAndProcessLossDuringRead() async throws {
        let wrong = try Probe()
        wrong.process.bundleID = "synthetic.editor"
        await #expect(throws: WordDocument.Failure.identity) { _ = try await wrong.read() }
        #expect(wrong.events.isEmpty)
        let stale = try Probe()
        stale.onRead = { [unowned stale] in stale.process.isReady = false }
        await #expect(throws: WordDocument.Failure.identity) { _ = try await stale.read() }
        #expect(stale.events == ["verify", "address"])
    }

    @Test func failedAddressReadsNeverDiscloseExternalErrors() async throws {
        struct External: Error {}
        let probe = try Probe()
        probe.onRead = { throw External() }
        await #expect(throws: WordDocument.Failure.notUnique) { _ = try await probe.read() }
        probe.onRead = { [unowned probe] in probe.current = false; throw External() }
        await #expect(throws: WordDocument.Failure.changed) { _ = try await probe.read() }
    }

    @Test func onlyTheOriginalWindowPassesVisibleRecovery() async throws {
        let probe = try Probe()
        let (file, first) = try await probe.read()
        #expect(first.handle == 7)
        #expect(probe.events == ["verify", "address"])
        try await probe.recover(file, after: first, handle: 7)
        #expect(probe.events == ["verify", "address", "verify", "visible"])
        await #expect(throws: WordDocument.Failure.uncertain) {
            try await probe.recover(file, after: first, handle: 8)
        }
    }

    @Test(arguments: [false, true])
    func pinAndExecutableSurviveTheReviewBoundary(replaceFile: Bool) async throws {
        let probe = try Probe()
        let (file, first) = try await probe.read()
        try Data([1]).write(to: replaceFile ? probe.document : probe.executable, options: .atomic)
        let reason: WordDocument.Failure = replaceFile ? .changed : .identity
        await #expect(throws: reason) { try await probe.recover(file, after: first, handle: 7) }
        #expect(probe.events == ["verify", "address"])
        if replaceFile { #expect(throws: WordDocument.Failure.changed) { try file.validate() } }
    }
}
