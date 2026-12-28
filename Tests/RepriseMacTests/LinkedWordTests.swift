import ApplicationServices
import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct LinkedWordTests {
    @Test func onlyTheOriginalHandleCanBeReusedIncludingWhenMinimized() {
        func allowed(_ candidate: Int, _ role: String, minimized: Bool, full: Bool = false) -> Bool {
            WordDocument.acceptsLinked(candidate, original: 7, same: { $0 == $1 },
                                       subrole: role, minimized: minimized, fullScreen: full)
        }
        for hidden in [true, false] {
            #expect(allowed(7, kAXStandardWindowSubrole, minimized: hidden))
            #expect(!allowed(8, kAXStandardWindowSubrole, minimized: hidden))
            #expect(!allowed(7, kAXStandardWindowSubrole, minimized: hidden, full: true))
            #expect(!allowed(7, kAXFloatingWindowSubrole, minimized: hidden))
            #expect(allowed(7, kAXDialogSubrole, minimized: hidden) == hidden)
            #expect(!allowed(8, kAXDialogSubrole, minimized: hidden))
        }
    }

    enum Change: CaseIterable {
        case none, otherEditor, ended, ambiguous, restarted, signature, file, handle, duplicate, scope
    }

    @Test(arguments: Change.allCases)
    func signedLookupFailsClosed(change: Change) async throws {
        let manager = FileManager.default
        let path = manager.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let document = root.appendingPathComponent("Synthetic.docx", isDirectory: false)
        let executable = root.appendingPathComponent("Synthetic", isDirectory: false)
        try Data().write(to: document)
        try Data().write(to: executable)
        let file = try WordDocument.LocalFile(document)
        let approved = WordDocument.ProcessState(
            pid: 123, launched: Date(timeIntervalSince1970: 123), bundleID: "com.microsoft.Word",
            bundlePath: "/Applications/Microsoft Word.app",
            binaryPath: "/Applications/Microsoft Word.app/Contents/MacOS/Microsoft Word", isReady: true)
        var running = [approved]
        if change == .otherEditor { running[0].bundleID = "example.synthetic.Editor" }
        var current = true
        var checks = 0, lookups = 0
        do {
            let result = try await WordDocument.inspect(
                after: nil, stillCurrent: { current }, trusted: { true },
                validate: {
                    guard let sole = try WordDocument.soleInstance(running) else { throw WordDocument.Failure.identity }
                    try sole.require(approved)
                    try file.validate()
                },
                stamp: { try WordDocument.ExecutableStamp(executable) },
                verify: {
                    checks += 1
                    switch change {
                    case .ended: running = []
                    case .ambiguous: running.append(approved)
                    case .restarted: running[0].launched = Date(timeIntervalSince1970: 124)
                    case .signature: throw WordDocument.Failure.identity
                    case .file: try Data([1]).write(to: document, options: .atomic)
                    case .scope: current = false
                    default: break
                    }
                },
                lookup: { () throws -> Int in
                    lookups += 1
                    let urls = Array(repeating: document.absoluteString, count: change == .duplicate ? 2 : 1)
                    let handle = change == .handle ? 8 : 7
                    guard ManagedWindow.recoverableIndex(urls, file: document) == 0,
                          WordDocument.acceptsLinked(handle, original: 7, same: { $0 == $1 },
                                                     subrole: kAXStandardWindowSubrole, minimized: true,
                                                     fullScreen: false) else { throw WordDocument.Failure.notUnique }
                    return handle
                }, same: { $0 == $1 })
            #expect(change == .none && result.handle == 7)
        } catch let error as WordDocument.Failure {
            switch change {
            case .none: Issue.record("A verified link was rejected")
            case .ambiguous: #expect(error == .uncertain)
            case .file, .scope: #expect(error == .changed)
            case .handle, .duplicate: #expect(error == .notUnique)
            default: #expect(error == .identity)
            }
        }
        #expect(checks == (change == .otherEditor ? 0 : 1))
        #expect(lookups == ([Change.none, .duplicate, .handle].contains(change) ? 1 : 0))
    }
}
