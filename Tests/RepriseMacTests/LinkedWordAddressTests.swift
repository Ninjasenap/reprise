import ApplicationServices
import Foundation
import RepriseCore
import Testing
@testable import RepriseMac

@MainActor
struct LinkedWordAddressTests {
    private let valid = "file:///Fixture/Draft.docx"

    @Test func acceptsOnlyAStringFromTheOneGuardedDocumentRead() throws {
        var events: [String] = []
        let address = try ManagedWindow.readWordAddress(
            verify: { events.append("verify") },
            read: { key in
                events.append(key)
                return valid as CFString
            }
        )
        #expect(events == ["verify", kAXDocumentAttribute, "verify"])
        #expect(address.absoluteString == valid)
        for value in [kCFBooleanTrue as CFTypeRef, kCFNull as CFTypeRef, address as CFURL] {
            #expect(throws: (any Error).self) {
                try ManagedWindow.readWordAddress(verify: {}, read: { _ in value })
            }
        }
    }

    @Test func failureBeforeOrAfterReadNeverReturnsAnAddress() {
        for failAt in [1, 2] {
            var checks = 0
            var reads = 0
            #expect(throws: (any Error).self) {
                try ManagedWindow.readWordAddress(
                    verify: {
                        checks += 1
                        if checks == failAt { throw CancellationError() }
                    },
                    read: { _ in
                        reads += 1
                        return valid as CFString
                    }
                )
            }
            #expect(checks == failAt)
            #expect(reads == failAt - 1)
        }
    }

    @Test func readFailureStillRechecksAndNeverFallsBack() {
        var events: [String] = []
        #expect(throws: (any Error).self) {
            try ManagedWindow.readWordAddress(
                verify: { events.append("verify") },
                read: { key in
                    events.append(key)
                    throw CancellationError()
                }
            )
        }
        #expect(events == ["verify", kAXDocumentAttribute, "verify"])
    }

    @Test func acceptsExactLocalReferencesCompatibleWithStorage() throws {
        for path in ["/Fixture/Draft.docx", "/Fixture/Årsplan 1.DOCX"] {
            let raw = URL(fileURLWithPath: path, isDirectory: false).absoluteString
            let address = try #require(ManagedWindow.parseWordAddress(raw))
            let stored = try ProjectResources(tabs: [], chat: nil, document: address)
            #expect(stored.document?.absoluteString == raw)
        }
    }

    @Test func composedAndDecomposedLettersFollowStorageWithoutRewriting() throws {
        for spelling in ["%C3%85", "A%CC%8A"] {
            let raw = "file:///Fixture/" + spelling + "rsplan%201.DOCX"
            let parsed = try #require(ManagedWindow.parseWordAddress(raw))
            #expect(parsed.absoluteString.utf8.elementsEqual(raw.utf8))
            let storage = URL(fileURLWithPath: parsed.path, isDirectory: false)
            let stored = try ProjectResources(tabs: [], chat: nil, document: storage)
            #expect(stored.document == storage)
        }
    }

    @Test func rejectsInvalidLocalReferencesAndMisleadingSpellings() {
        for raw in [
            "", "Draft.docx", "/Fixture/Draft.docx", "https://example.invalid/Draft.docx",
            "FILE:///Fixture/Draft.docx", "file:/Fixture/Draft.docx", "file:////remote/Draft.docx",
            "file://localhost/Fixture/Draft.docx", "file://user:pass@remote.invalid/Draft.docx",
            "file:///Network/Fixture/Draft.docx", "file:///net/Fixture/Draft.docx",
            "file:///.file/id=1.2/Draft.docx", "file:///.vol/1/2/Draft.docx",
            valid + "?", valid + "?p=1", valid + "#fragment", valid + "/", valid + ".app",
            "file:///Fixture/" + String(repeating: "a", count: 4_096) + ".docx"
        ] {
            #expect(ManagedWindow.parseWordAddress(raw) == nil)
        }
        for suffix in [
            "/Draft.docx", "./Draft.docx", "../Draft.docx", "%2E%2E/Draft.docx", "%252e%252e/Draft.docx",
            "../%CC%81Draft.docx", "./%CC%81Draft.docx", "/%CC%81Draft.docx",
            "a%2Fb.docx", "a%5Cb.docx", "a%3Fb.docx", "a%23b.docx", "a%25.docx", "a:b.docx",
            "%44raft.docx", "%c3%a5.docx", "a%2520b.docx", "a%ZZ.docx", "a%FF.docx",
            "a%00b.docx", "a%0Ab.docx", "a%E2%80%AEb.docx", "a%E2%80%8Bb.docx",
            "a%EF%B8%8Fb.docx", "a%EF%BF%BDb.docx", "a b.docx", "Å.docx", ".docx", "Draft.docm"
        ] {
            #expect(ManagedWindow.parseWordAddress("file:///Fixture/" + suffix) == nil)
        }
    }
}
