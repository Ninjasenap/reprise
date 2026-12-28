import Foundation
import RepriseCore
import Testing
@testable import RepriseMCP

@Suite struct OfflineToolsTests {
    private let preview = "reprise_preview_layout"
    private let schema = "reprise_configuration_schema"
    private let project = "11111111-2222-3333-4444-555555555555"

    private let command = "Spara layout här 26/37/37 i två rader som Planering"

    private func arguments(_ command: String) -> [String: Any] {
        ["version": 1, "project": project, "revision": 7,
         "command": command, "width": 1920, "height": 1080]
    }

    private func call(_ name: String, _ arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        let response = try OfflineTools.call(name: name, arguments: arguments)
        let result = try #require(response)
        #expect(Set(result.keys) == ["content", "isError"])
        let content = try #require(result["content"] as? [[String: String]])
        try #require(content.count == 1)
        #expect(Set(content[0].keys) == ["type", "text"])
        #expect(content.first?["type"] == "text")
        return (try #require(content.first?["text"]), try #require(result["isError"] as? Bool))
    }

    @Test func descriptorsAreStrictAndReadOnly() throws {
        let list = OfflineTools.list
        let serializable = JSONSerialization.isValidJSONObject(list)
        #expect(serializable)
        try #require(list.count == 2)
        #expect(list.compactMap { $0["name"] as? String } == [preview, schema])
        for tool in list {
            let input = try #require(tool["inputSchema"] as? [String: Any])
            #expect(input["type"] as? String == "object")
            #expect(input["additionalProperties"] as? Bool == false)
            let hints = try #require(tool["annotations"] as? [String: Bool])
            #expect(hints == ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false])
        }
        let input = try #require(list[0]["inputSchema"] as? [String: Any])
        let required = try #require(input["required"] as? [String])
        let properties = try #require(input["properties"] as? [String: [String: Any]])
        #expect(Set(required) == ["project", "revision", "version", "command", "width", "height"])
        #expect(Set(properties.keys) == Set(required))
        #expect(properties["version"]?["const"] as? Int == 1)
        #expect(properties["revision"]?["maximum"] as? Int64 == 9_007_199_254_740_991)
        for key in ["version", "revision", "width", "height"] {
            #expect(properties[key]?["type"] as? String == "integer")
        }
        let empty = try #require(list[1]["inputSchema"] as? [String: Any])
        #expect((empty["properties"] as? [String: Any])?.isEmpty == true)
        #expect((empty["required"] as? [String])?.isEmpty == true)
    }

    @Test(arguments: [
        "Spara layout här 26/37/37 i två rader som Planering",
        "Skapa layout 50/50 som Översikt",
        "Spara mall 26/37/37 som Skrivrum",
    ])
    func previewMatchesCLIBody(_ text: String) throws {
        var input = arguments(text)
        input["revision"] = 9_007_199_254_740_991
        let data = try JSONSerialization.data(withJSONObject: input)
        let request = try #require(LayoutPreviewRequest(data))
        let layout = try #require(LayoutPreview(request))
        let expected = try layout.encoded()
        let parsed = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for fields in [input, parsed] {
            let response = try call(preview, fields)
            #expect(!response.isError)
            #expect(Data(response.text.utf8) == expected)
        }
    }

    @Test func schemaMatchesCLIBody() throws {
        let result = try call(schema, [:])
        let expected = try ConfigurationSchema.encoded(singleProject: true)
        #expect(!result.isError)
        #expect(Data(result.text.utf8) == expected)
    }

    @Test func nonIntegersAreRefused() throws {
        let error = try call(schema, ["extra": 1]).text
        let json = Data("[1.0, 1e0, true, 1.5, 9223372036854775808, null]".utf8)
        let parsed = try #require(try JSONSerialization.jsonObject(with: json) as? [Any])
        let values: [Any] = parsed + [
            true, false, 1.0, 1920.0, Float(64), Decimal(64), NSDecimalNumber(value: 64),
            NSNumber(value: true), NSNumber(value: 1.0), Double.nan, Double.infinity,
            UInt64.max, "1", Date(timeIntervalSince1970: 0), [1], ["a": 1],
        ]
        for field in ["version", "revision", "width", "height"] {
            for value in values {
                var input = arguments(command)
                input[field] = value
                let result = try call(preview, input)
                #expect(result.isError)
                #expect(result.text == error)
            }
        }
    }

    @Test func invalidFieldsGiveOneSafeError() throws {
        let syntheticMarker = "SYNTHETIC_7F3A"
        let changes: [(String, Any)] = [
            ("version", 2), ("revision", 0), ("revision", Int64.min),
            ("revision", 9_007_199_254_740_992), ("revision", Int64.max),
            ("width", 0), ("width", 1), ("width", 65537), ("height", 1), ("height", Int.max),
            ("project", syntheticMarker), ("project", 1), ("project", Data()),
            ("command", "Spara mall här 26/37/37"),
            ("command", ""), ("command", "   "), ("command", syntheticMarker), ("command", "Spara layout 50/49"),
            ("command", syntheticMarker + "\n"), ("command", "Spara layout 50/50" + String(repeating: " ", count: 495)),
            ("command", NSNull()), ("command", Date(timeIntervalSince1970: 0)), (syntheticMarker, syntheticMarker),
        ]
        var inputs: [[String: Any]] = changes.map { key, value in
            var input = arguments(command)
            input[key] = value
            return input
        }
        for field in arguments(command).keys {
            var input = arguments(command)
            input[field] = nil
            inputs.append(input)
            input[syntheticMarker] = 1
            inputs.append(input)
        }
        inputs.append([:])

        let error = try call(schema, [syntheticMarker: syntheticMarker])
        #expect(error.isError)
        #expect(!error.text.isEmpty && !error.text.contains(syntheticMarker))
        for input in inputs {
            let result = try call(preview, input)
            #expect(result.isError)
            #expect(result.text == error.text)
        }
    }

    @Test func unknownToolIsNil() throws {
        let isUnknown = try OfflineTools.call(name: "reprise_unknown", arguments: [:]) == nil
        #expect(isUnknown)
    }
}
