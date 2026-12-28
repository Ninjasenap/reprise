import Darwin
import Foundation
@testable import RepriseMac
import Security
import Testing

@MainActor
struct WordDocumentTests {
    private typealias LocalFile = WordDocument.LocalFile
    private enum Fault: Error { case changed, uncertain, launch }

    private func fixture(_ test: (URL, URL) throws -> Void) throws {
        let manager = FileManager.default
        // The conventional /var alias is a symlink. Exercise the physical directory.
        let path = manager.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let url = root.appendingPathComponent("Synthetic.docx", isDirectory: false)
        try Data("fixture".utf8).write(to: url)
        try test(root, url)
    }

    @Test func requirementPinsWordAndBothDistributionChannels() throws {
        let requirement = try WordDocument.wordRequirement()
        var text: CFString?
        #expect(SecRequirementCopyString(requirement, [], &text) == errSecSuccess)
        let rule = try #require(text as String?)
        for part in ["anchor apple generic", "com.microsoft.Word", "UBF8T346G9",
                     "1.2.840.113635.100.6.1.9", "1.2.840.113635.100.6.2.6", "1.2.840.113635.100.6.1.13"] {
            #expect(rule.contains(part))
        }
        #expect(throws: (any Error).self) { try WordDocument.verifyRunning(getpid()) }
        #expect(throws: (any Error).self) { try WordDocument.verifyRunning(0) }
    }

    @Test func refusesNetworkOrDatalessMetadata() {
        var info = stat()
        info.st_mode = S_IFREG | 0o600
        info.st_nlink = 1
        let local = UInt32(MNT_LOCAL)
        #expect(LocalFile.permitted(info, volume: local))
        #expect(!LocalFile.permitted(info, volume: 0))
        #expect(!LocalFile.permitted(info, volume: local | UInt32(MNT_AUTOMOUNTED)))
        info.st_flags = UInt32(SF_DATALESS)
        #expect(!LocalFile.permitted(info, volume: local))
    }

    @Test func rejectsSymlinksHardLinksAndSpecialFiles() throws {
        try fixture { root, url in
            let manager = FileManager.default
            let valid = try LocalFile(url)
            try valid.validate()
            let leaf = root.appendingPathComponent("Leaf.docx", isDirectory: false)
            try manager.createSymbolicLink(at: leaf, withDestinationURL: url)
            #expect(throws: (any Error).self) { try LocalFile(leaf) }
            let parent = root.appendingPathComponent("Folder", isDirectory: true)
            try manager.createSymbolicLink(at: parent, withDestinationURL: root)
            let redirected = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            #expect(throws: (any Error).self) { try LocalFile(redirected) }
            let fifo = root.appendingPathComponent("Queue.docx", isDirectory: false)
            try #require(mkfifo(fifo.path, 0o600) == 0)
            #expect(throws: (any Error).self) { try LocalFile(fifo) }
            let link = root.appendingPathComponent("Copy.docx", isDirectory: false)
            try manager.linkItem(at: url, to: link)
            #expect(throws: (any Error).self) { try LocalFile(link) }
            #expect(throws: (any Error).self) { try valid.validate() }
        }
    }

    @Test func replacementAtTheSamePathInvalidatesTheReference() throws {
        try fixture { root, url in
            let original = try LocalFile(url)
            let other = root.appendingPathComponent("Moved.docx", isDirectory: false)
            try FileManager.default.moveItem(at: url, to: other)
            #expect(throws: (any Error).self) { try original.validate() }
            try Data("replacement".utf8).write(to: url)
            #expect(throws: (any Error).self) { try original.validate() }
            let replacement = try LocalFile(url)
            #expect(original.identity != replacement.identity)
            let wrongType = root.appendingPathComponent("Other.docm", isDirectory: false)
            try Data().write(to: wrongType)
            #expect(throws: (any Error).self) { try LocalFile(wrongType) }
        }
    }

    @Test func existingDocumentIsReusedWithoutOpening() async throws {
        let handle = try await WordDocument.resolve(validate: {}, lookup: { 7 },
                                                    request: { Issue.record("Unexpected open") })
        #expect(handle == 7)
    }

    @Test func changedIdentityDuringLookupNeverReturnsAHandle() async throws {
        var current = true
        do {
            let _: Int = try await WordDocument.resolve(validate: {
                guard current else { throw Fault.changed }
            }, lookup: {
                current = false
                return 1
            }, request: { Issue.record("Unexpected open") })
            Issue.record("Accepted a stale document")
        } catch Fault.changed {}
    }

    @Test func onlyOneRequestAndReadOnlyPolling() async throws {
        var reads = 0, requests = 0
        // The main actor is shared with the whole suite, so a pause can outlast the normal limit.
        let handle = try await WordDocument.resolve(limit: .seconds(600), validate: {}, lookup: { () -> Int? in
            reads += 1
            return reads == 3 ? 9 : nil
        }, request: { requests += 1 })
        #expect(requests == 1 && reads == 3 && handle == 9)
    }

    @Test func anExpiredLimitIsUncertainAfterOneRequest() async throws {
        var requests = 0
        do {
            let _: Int = try await WordDocument.resolve(limit: .zero, validate: {}, lookup: { nil },
                                                        request: { requests += 1 })
            Issue.record("Accepted a missing window")
        } catch WordDocument.Failure.uncertain {}
        #expect(requests == 1)
    }

    @Test func uncertaintyNeverRequestsOrRetries() async throws {
        var requests = 0
        do {
            let _: Int = try await WordDocument.resolve(validate: {}, lookup: { throw Fault.uncertain },
                                                        request: { requests += 1 })
            Issue.record("Accepted an ambiguous match")
        } catch Fault.uncertain {}
        #expect(requests == 0)
        do {
            let _: Int = try await WordDocument.resolve(validate: {}, lookup: { nil }, request: {
                requests += 1
                throw Fault.launch
            })
            Issue.record("Ignored a failed request")
        } catch Fault.launch {}
        #expect(requests == 1)
    }

    @Test(arguments: [true, false])
    func contextChangesBlockEitherTheRequestOrTheResult(changeBeforeRequest: Bool) async throws {
        var current = true
        var requests = 0
        do {
            let _: Int = try await WordDocument.resolve(validate: {
                guard current else { throw Fault.changed }
            }, lookup: {
                if changeBeforeRequest { current = false }
                return requests == 0 ? nil : 1
            }, request: {
                requests += 1
                current = false
            })
            Issue.record("Accepted an old workspace")
        } catch Fault.changed {}
        #expect(requests == (changeBeforeRequest ? 0 : 1))
    }

    @Test func createBlankPublishesOnlyTheSelectedFile() throws {
        try fixture { root, _ in
            let target = root.appendingPathComponent("Nytt dokument åäö.docx", isDirectory: false)
            try WordDocument.createBlank(at: target)

            #expect(try Data(contentsOf: target) == BlankWordPackage.data())
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == 2)
            var info = stat()
            #expect(lstat(target.path, &info) == 0)
            #expect(info.st_mode & S_IFMT == S_IFREG)
            #expect(info.st_mode & 0o777 == 0o600)
            #expect(info.st_nlink == 1)
            try LocalFile(target).validate()
        }
    }

    @Test func createBlankNeverReplacesAnExistingItem() throws {
        try fixture { root, url in
            let manager = FileManager.default
            let original = try Data(contentsOf: url)
            let folder = root.appendingPathComponent("Folder.docx", isDirectory: false)
            let link = root.appendingPathComponent("Link.docx", isDirectory: false)
            let dangling = root.appendingPathComponent("Dangling.docx", isDirectory: false)
            let hardlink = root.appendingPathComponent("Hardlink.docx", isDirectory: false)
            let missing = root.appendingPathComponent("Missing.docx", isDirectory: false)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try manager.createSymbolicLink(atPath: link.path, withDestinationPath: url.path)
            try manager.createSymbolicLink(atPath: dangling.path, withDestinationPath: missing.path)
            try manager.linkItem(at: url, to: hardlink)
            let before = try manager.contentsOfDirectory(atPath: root.path).sorted()

            for target in [url, folder, link, dangling, hardlink] {
                #expect(throws: (any Error).self) { try WordDocument.createBlank(at: target) }
            }

            #expect(try Data(contentsOf: url) == original)
            #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == url.path)
            #expect(try manager.destinationOfSymbolicLink(atPath: dangling.path) == missing.path)
            #expect(try manager.contentsOfDirectory(atPath: root.path).sorted() == before)
        }
    }

    @Test func createBlankCannotReplaceItsOwnResult() throws {
        try fixture { root, _ in
            let target = root.appendingPathComponent("Once.docx", isDirectory: false)
            try WordDocument.createBlank(at: target)
            let identity = try LocalFile(target).identity
            #expect(throws: (any Error).self) { try WordDocument.createBlank(at: target) }
            #expect(try LocalFile(target).identity == identity)
            #expect(try Data(contentsOf: target) == BlankWordPackage.data())
        }
    }

    @Test func createBlankRejectsMalformedLocations() throws {
        try fixture { root, _ in
            let manager = FileManager.default
            let sub = root.appendingPathComponent("sub", isDirectory: true)
            try manager.createDirectory(at: sub, withIntermediateDirectories: false)
            let base = root.absoluteString.hasSuffix("/") ? root.absoluteString : root.absoluteString + "/"
            let before = try manager.contentsOfDirectory(atPath: root.path).sorted()
            let invalid = [
                base + "sub/../New.docx",
                base + "sub/%2E%2E/New.docx",
                base + "New.docx?query=1",
                base + "New.docx#fragment",
                base + "New.doc",
                base + "New",
                base + "missing/New.docx",
                base + "Synthetic.docx/New.docx",
                "file://example.invalid" + root.path + "/New.docx",
                "https://example.invalid/New.docx",
            ]

            for string in invalid {
                let target = try #require(URL(string: string))
                #expect(throws: (any Error).self) { try WordDocument.createBlank(at: target) }
            }

            #expect(try manager.contentsOfDirectory(atPath: root.path).sorted() == before)
            #expect(try manager.contentsOfDirectory(atPath: sub.path).isEmpty)
        }
    }

    @Test func createBlankRejectsLinkedAndSharedFolders() throws {
        try fixture { root, _ in
            let manager = FileManager.default
            let real = root.appendingPathComponent("real", isDirectory: true)
            let nested = real.appendingPathComponent("nested", isDirectory: true)
            let alias = root.appendingPathComponent("alias", isDirectory: true)
            let shared = root.appendingPathComponent("shared", isDirectory: true)
            try manager.createDirectory(at: nested, withIntermediateDirectories: true)
            try manager.createSymbolicLink(atPath: alias.path, withDestinationPath: real.path)
            try manager.createDirectory(at: shared, withIntermediateDirectories: false)
            #expect(chmod(shared.path, 0o777) == 0)

            let targets = [
                alias.appendingPathComponent("New.docx", isDirectory: false),
                alias.appendingPathComponent("nested/New.docx", isDirectory: false),
                shared.appendingPathComponent("New.docx", isDirectory: false),
            ]
            for target in targets {
                #expect(throws: (any Error).self) { try WordDocument.createBlank(at: target) }
            }

            #expect(try manager.contentsOfDirectory(atPath: real.path) == ["nested"])
            #expect(try manager.contentsOfDirectory(atPath: nested.path).isEmpty)
            #expect(try manager.contentsOfDirectory(atPath: shared.path).isEmpty)
        }
    }

    @Test func blankPackageIsDeterministicAndWellFormed() throws {
        #expect(BlankWordPackage.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
        let bytes = [UInt8](BlankWordPackage.data())
        #expect(bytes == [UInt8](BlankWordPackage.data()))

        func number(_ offset: Int, _ size: Int) throws -> Int {
            try #require(offset >= 0 && offset + size <= bytes.count)
            return (0..<size).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }

        let end = bytes.count - 22
        #expect(try number(end, 4) == 0x0605_4B50)
        #expect(try number(end + 8, 2) == 3)
        #expect(try number(end + 10, 2) == 3)
        let start = try number(end + 16, 4)
        #expect(try start + number(end + 12, 4) == end)

        var central = start
        var expectedLocal = 0
        var names: [String] = []
        for _ in 0..<3 {
            #expect(try number(central, 4) == 0x0201_4B50)
            let local = try number(central + 42, 4)
            #expect(local == expectedLocal)
            #expect(try number(local, 4) == 0x0403_4B50)
            #expect(try number(local + 8, 2) == 0)

            let size = try number(local + 18, 4)
            let length = try number(local + 26, 2)
            #expect(try number(local + 22, 4) == size)
            #expect(try number(central + 20, 4) == size)
            #expect(try number(central + 28, 2) == length)
            let body = local + 30 + length
            try #require(body + size <= start && start <= end && central + 46 + length <= end)
            let name = String(decoding: bytes[(local + 30)..<body], as: UTF8.self)
            #expect(String(decoding: bytes[(central + 46)..<(central + 46 + length)], as: UTF8.self) == name)

            let xml = Data(bytes[body..<(body + size)])
            #expect(try number(local + 14, 4) == Int(BlankWordPackage.crc32(xml)))
            #expect(try number(central + 16, 4) == Int(BlankWordPackage.crc32(xml)))
            let root = try #require(try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever).rootElement())
            switch name {
            case "[Content_Types].xml":
                let part = try #require(root.elements(forName: "Override").first)
                #expect(part.attribute(forName: "PartName")?.stringValue == "/word/document.xml")
                #expect(part.attribute(forName: "ContentType")?.stringValue ==
                        "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml")
            case "_rels/.rels":
                let links = root.elements(forName: "Relationship")
                #expect(links.count == 1)
                let link = try #require(links.first)
                #expect(link.attribute(forName: "Target")?.stringValue == "word/document.xml")
                #expect(link.attribute(forName: "TargetMode") == nil)
                #expect(link.attribute(forName: "Type")?.stringValue ==
                        "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument")
            case "word/document.xml":
                #expect(root.uri == "http://schemas.openxmlformats.org/wordprocessingml/2006/main")
                #expect(root.localName == "document")
                let body = try #require(root.elements(forName: "w:body").first)
                #expect(body.elements(forName: "w:p").count == 1)
                #expect(root.stringValue?.isEmpty == true)
            default:
                Issue.record("Unexpected part in blank document")
            }

            names.append(name)
            expectedLocal = body + size
            central += 46 + length
        }
        #expect(names == ["[Content_Types].xml", "_rels/.rels", "word/document.xml"])
        #expect(expectedLocal == start)
        #expect(central == end)
    }
}
