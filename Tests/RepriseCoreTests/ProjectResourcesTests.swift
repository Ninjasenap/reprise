import Foundation
import RepriseCore
import Testing

struct ProjectResourcesTests {
    private let chat = "https://chatgpt.com/c/00000000-0000-4000-8000-000000000001"
    private let document = URL(fileURLWithPath: "/Fixture/Årsplan 1.DOCX", isDirectory: false)

    private func rejectStored(_ fields: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ProjectResources.self, from: data) }
    }

    @Test func roundTripPreservesOrderAndPrivateReferences() throws {
        let tabs = ["https://z.invalid/Plan%20A", "https://a.invalid:8443/%C3%85", "https://z.invalid/Plan%20A"]
        let original = try ProjectResources(tabs: tabs, chat: chat, document: document)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ProjectResources.self, from: data)
        #expect(decoded == original && decoded.hasContent)
        #expect(decoded.tabs == tabs && decoded.document == document && decoded.chat == chat)
        let stored = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(stored.keys) == ["tabs", "chat", "document"])
        #expect(stored["document"] as? String == document.absoluteString)
    }

    @Test func emptyAndSingleReferences() throws {
        let empty = try ProjectResources(tabs: [], chat: nil, document: nil)
        #expect(empty == .empty && !empty.hasContent)
        #expect(try ProjectResources(tabs: ["https://example.invalid"], chat: nil, document: nil).hasContent)
        #expect(try ProjectResources(tabs: [], chat: chat, document: nil).hasContent)
        #expect(try ProjectResources(tabs: [], chat: nil, document: document).hasContent)
        #expect(try JSONDecoder().decode(ProjectResources.self, from: JSONEncoder().encode(empty)) == .empty)
    }

    @Test func boundsCountAndEncodedLength() throws {
        let prefix = "https://example.invalid/"
        let longest = prefix + String(repeating: "a", count: 2048 - prefix.utf8.count)
        let eight = Array(repeating: longest, count: 8)
        #expect(try ProjectResources(tabs: eight, chat: nil, document: nil).tabs == eight)
        for tabs in [eight + [prefix], [longest + "x"]] {
            #expect(throws: (any Error).self) { try ProjectResources(tabs: tabs, chat: nil, document: nil) }
            try rejectStored(["tabs": tabs])
        }
    }

    @Test func rejectsUnsafeAddressesBeforeUseAndOnDecode() throws {
        let invalid = [
            "", "/relative", "http://example.invalid", "file:///Fixture", "https:///empty",
            "https://bad..invalid", "https://example.invalid:", "https://example.invalid:65536/",
            "https://u:p@example.invalid", "https://@example.invalid", "https://example.invalid/?",
            "https://example.invalid/?signature=fixture", "https://example.invalid/#fragment",
            "https://example.invalid/signed/fixture", "https://example.invalid/%61uth/fixture",
            "https://example.invalid/P;sig=fixture", "https://example.invalid/token/fixture",
            "https://example.invalid/%3fx", "https://example.invalid/%2E%2e/path",
            "https://example.invalid/%252F", "https://example.invalid/%00", "https://example.invalid/%0A",
            "https://example.invalid/a b", "https://example.invalid/a\\b", "https://example.invalid/%ZZ"
        ]
        for address in invalid {
            let tabs = ["https://safe.invalid", address]
            #expect(throws: (any Error).self) { try ProjectResources(tabs: tabs, chat: nil, document: nil) }
            try rejectStored(["tabs": tabs])
        }
    }

    @Test func acceptsOnlyTheConversationRouteAndAnExactUUID() throws {
        for value in [
            "", "https://chatgpt.com/c/short", chat + "/", chat + "?q=1", chat + "#fragment",
            chat.replacing("chatgpt.com", with: "chatgpt.com.invalid"),
            chat.replacing("https:", with: "http:"), chat.replacing("/c/", with: "/g/"),
            chat.replacing("chatgpt.com", with: "u@chatgpt.com"),
            chat.replacing("chatgpt.com", with: "chatgpt.com:443")
        ] {
            #expect(throws: (any Error).self) { try ProjectResources(tabs: [], chat: value, document: nil) }
            try rejectStored(["tabs": [], "chat": value])
        }
    }

    @Test func documentMustBeAnUnambiguousAbsoluteLocalWordURL() throws {
        let invalid = [
            "Draft.docx", "https://example.invalid/Draft.docx", "file://host.invalid/Draft.docx",
            "file://u:p@host.invalid/Draft.docx", "file:relative.docx", "file:////remote/Draft.docx",
            "file:///Fixture/Draft.docx?arg=1", "file:///Fixture/Draft.docx#fragment",
            "file:///Fixture//Draft.docx", "file:///Fixture/./Draft.docx", "file:///Fixture/../Draft.docx",
            "file:///Fixture/%2e%2e/Draft.docx", "file:///Fixture/%252e%252e/Draft.docx",
            "file:///Fixture/a%2Fb.docx", "file:///Fixture/a%5Cb.docx", "file:///Fixture/a%00b.docx",
            "file:///Fixture/Draft.docx/", "file:///Fixture/.docx", "file:///Fixture/Draft.docm",
            "file:///Fixture/Draft.docx.app", "file:///Fixture/" + String(repeating: "a", count: 4096) + ".docx"
        ]
        for raw in invalid {
            let url = try #require(URL(string: raw))
            #expect(throws: (any Error).self) { try ProjectResources(tabs: [], chat: nil, document: url) }
            try rejectStored(["tabs": [], "document": raw])
        }
        let relative = try #require(URL(string: "Other.docx", relativeTo: document))
        #expect(throws: (any Error).self) { try ProjectResources(tabs: [], chat: nil, document: relative) }
    }

    @Test func malformedStorageCannotIntroduceAdditionalFields() throws {
        try rejectStored([:])
        try rejectStored(["tabs": "https://example.invalid"])
        try rejectStored(["tabs": [], "chat": 1])
        try rejectStored(["tabs": [], "document": ["relative": "file:///Fixture/X.docx"]])
        try rejectStored(["tabs": [], "unknown": "ignored"])
    }
}

extension ProjectResourcesTests {
    @Test func diagnosticsOmitPrivateResourceDetails() throws {
        let resources = try ProjectResources(tabs: ["https://example.test/plan"], chat: chat, document: document)
        var details = ""
        dump(resources, to: &details)
        for text in [details, String(describing: resources), String(reflecting: resources)] {
            #expect(!text.contains("https"))
            #expect(!text.contains(document.lastPathComponent))
        }
    }
}
