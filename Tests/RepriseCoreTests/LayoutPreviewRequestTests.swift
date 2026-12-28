import Foundation
import RepriseCore
import Testing

struct LayoutPreviewRequestTests {
    private static let id = "ABCDEF01-2345-4678-9ABC-DEF012345678"

    /// Arguments are raw JSON fragments.
    private static func packet(
        version: String = "1", project: String = "\"\(id)\"", revision: String = "7",
        command: String = #""grid""#, width: String = "800", height: String = "600",
        extra: String = ""
    ) -> String {
        #"{"version":\#(version),"project":\#(project),"revision":\#(revision),"#
            + #""command":\#(command),"width":\#(width),"height":\#(height)\#(extra)}"#
    }

    private func decode(_ json: String) -> LayoutPreviewRequest? {
        LayoutPreviewRequest(Data(json.utf8))
    }

    @Test func decodesAllFields() throws {
        let request = try #require(decode(Self.packet()))
        #expect(request.project == UUID(uuidString: Self.id))
        #expect(request.revision == 7)
        #expect(request.command == "grid")
        #expect(request.width == 800)
        #expect(request.height == 600)
    }

    @Test func acceptsEquivalentForms() {
        let expected = decode(Self.packet())
        #expect(expected != nil)
        #expect(decode(Self.packet(project: "\"\(Self.id.lowercased())\"")) == expected)
        #expect(decode(" \n\t" + Self.packet() + "\r\n") == expected)
        #expect(decode(Self.packet().replacingOccurrences(of: "version", with: #"\u0076ersion"#)) == expected)
        let reordered = #"{"height":600,"width":800,"command":"grid","revision":7,"project":"\#(Self.id)","version":1}"#
        #expect(decode(reordered) == expected)
    }

    @Test func acceptsNumericBounds() {
        #expect(decode(Self.packet(revision: "1", width: "1", height: "1")) != nil)
        let top = decode(Self.packet(revision: "9223372036854775807", width: "65536", height: "65536"))
        #expect(top?.revision == .max)
    }

    @Test func preservesExactText() throws {
        let raw = #""  a:b, 1.5e3 {\"x\":[1,]} \\ e\u0301 å 🧩 ""#
        let text = "  a:b, 1.5e3 {\"x\":[1,]} \\ e\u{301} å 🧩 "
        let request = try #require(decode(Self.packet(command: raw)))
        #expect(Array(request.command.utf8) == Array(text.utf8))
    }

    @Test func enforcesCommandByteLimit() {
        #expect(decode(Self.packet(command: #""x""#))?.command == "x")
        let full = String(repeating: "å", count: 256)
        #expect(decode(Self.packet(command: "\"\(full)\""))?.command == full)
        #expect(decode(Self.packet(command: "\"\(full)a\"")) == nil)
    }

    @Test func enforcesPacketLimit() {
        #expect(LayoutPreviewRequest.maxBytes == 4096)
        let json = Self.packet()
        let padding = String(repeating: " ", count: LayoutPreviewRequest.maxBytes - json.utf8.count)
        #expect(decode(json + padding) != nil)
        #expect(decode(json + padding + " ") == nil)
    }

    @Test(arguments: [
        packet(version: "2"), packet(version: "1.0"), packet(version: "true"), packet(version: #""1""#),
        packet(project: "null"), packet(project: #""ABCDEF01234546789ABCDEF012345678""#),
        packet(project: "\"{\(id)}\""), packet(project: "\"a\(id.dropFirst())\""),
        packet(revision: "0"), packet(revision: "-1"), packet(revision: "9223372036854775808"),
        packet(revision: "1.0"), packet(revision: "1e2"), packet(revision: "01"),
        packet(width: "0"), packet(width: "65537"), packet(width: "null"),
        packet(height: "-1"), packet(height: "65537"), packet(height: "99999999999999999999"),
        packet(height: "6E2"), packet(height: #""600""#),
    ])
    func rejectsInvalidValues(_ json: String) {
        #expect(decode(json) == nil)
    }

    @Test(arguments: [
        "\"\"", #""   ""#, "null", "[]", "\"a\nb\"", #""a\nb""#, #""a\tb""#, #""\u0000""#,
        #""\u007f""#, #""\u0085""#, #""\u2028""#, #""\u2029""#, #""\ud800""#, #""\x""#,
    ])
    func rejectsInvalidCommand(_ command: String) {
        #expect(decode(Self.packet(command: command)) == nil)
    }

    @Test(arguments: [
        "", "{}", "null", "[\(packet())]", packet() + packet(), packet() + "x",
        String(packet().dropLast()),
        packet(extra: ","), packet(extra: #","other":1"#), packet(extra: #","width":800"#),
        packet(extra: #","\u0077idth":800"#),
        packet().replacingOccurrences(of: #""height":600"#, with: #""\u0077idth":600"#),
        packet().replacingOccurrences(of: #","height":600"#, with: ""),
        packet().replacingOccurrences(of: "height", with: "Height"),
    ])
    func rejectsInvalidStructure(_ json: String) {
        #expect(decode(json) == nil)
    }

    @Test func rejectsHostileBytes() throws {
        let valid = Data(Self.packet().utf8)
        #expect(LayoutPreviewRequest(Data([0xEF, 0xBB, 0xBF]) + valid) == nil)
        #expect(LayoutPreviewRequest(valid + Data([0])) == nil)
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian] {
            let wrongEncoding = try #require(Self.packet().data(using: encoding))
            #expect(LayoutPreviewRequest(wrongEncoding) == nil)
        }
        let range = try #require(valid.range(of: Data("grid".utf8)))
        for bytes: [UInt8] in [[0xFF], [0xC0, 0xAF], [0xED, 0xA0, 0x80], [0xE2, 0x82], [0x00]] {
            var hostile = valid
            hostile.replaceSubrange(range, with: bytes)
            #expect(LayoutPreviewRequest(hostile) == nil)
        }
    }

    @Test func rejectsHugeIntegerAndRepeatedFieldsWithinLimit() {
        let huge = Self.packet(revision: String(repeating: "9", count: 3000))
        let repeated = Self.packet(extra: String(repeating: #","\u0077idth":800"#, count: 200))
        for json in [huge, repeated] {
            #expect(json.utf8.count <= LayoutPreviewRequest.maxBytes)
            #expect(decode(json) == nil)
        }
    }

    @Test func rejectsDeepNesting() {
        let arrays = String(repeating: "[", count: 1900) + String(repeating: "]", count: 1900)
        let objects = String(repeating: #"{"a":"#, count: 600) + "1" + String(repeating: "}", count: 600)
        #expect(decode(arrays) == nil)
        #expect(decode(Self.packet(command: arrays)) == nil)
        #expect(decode(Self.packet(command: objects)) == nil)
        #expect(decode(String(repeating: "[", count: LayoutPreviewRequest.maxBytes)) == nil)
    }
}
