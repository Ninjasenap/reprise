import Foundation
import RepriseCore
import Testing

struct LayoutPreviewImportTests {
    private let project = UUID(uuidString: "FFEEDDCC-BBAA-9988-7766-554433221100")!

    // Exact synthetic --preview-layout output, excluding the final newline.
    private let here = #"{"approvalRequired":true,"proposal":{"changes":[{"display":"current","#
        + #""id":"FFEEDDCC-BBAA-9988-7766-554433221100","name":"Planering","op":"zones","rows":"2","#
        + #""widths":"26/37/37"}],"revision":9,"version":1},"status":"preview","version":1,"#
        + #""zones":[{"height":720,"index":1,"width":1331,"x":0,"y":0},{"height":720,"index":2,"width":1895,"#
        + #""x":1331,"y":0},{"height":720,"index":3,"width":1894,"x":3226,"y":0},{"height":720,"index":4,"#
        + #""width":1331,"x":0,"y":720},{"height":720,"index":5,"width":1895,"x":1331,"y":720},{"height":720,"#
        + #""index":6,"width":1894,"x":3226,"y":720}]}"#
    private let standard = #"{"approvalRequired":true,"proposal":{"changes":[{"id":"FFEEDDCC-BBAA-9988-7766-554433221100","#
        + #""name":"Årsplan","op":"zones","rows":"1","widths":"55/45"}],"revision":9,"version":1},"#
        + #""status":"preview","version":1,"zones":[{"height":865,"index":1,"width":845,"x":0,"y":0},"#
        + #"{"height":865,"index":2,"width":691,"x":845,"y":0}]}"#

    private func proposal(_ data: Data, project: UUID? = nil, revision: Int64 = 9,
                          width: CGFloat = 5120, height: CGFloat = 1440) -> Data? {
        LayoutPreview.proposal(from: data, project: project ?? self.project,
                               revision: revision, width: width, height: height)
    }

    @Test func acceptsCLIOutputForEitherScope() throws {
        for (envelope, command, width, height) in [
            (here, "Spara layout här 26/37/37 i två rader som Planering", 5120, 1440),
            (standard, "Spara layout 55/45 som Årsplan", 1536, 865),
        ] {
            let input = try JSONSerialization.data(withJSONObject: [
                "version": 1, "project": project.uuidString, "revision": 9,
                "width": width, "height": height, "command": command,
            ])
            let request = try #require(LayoutPreviewRequest(input))
            let preview = try #require(LayoutPreview(request))
            let expected = try preview.proposalData()
            let encoded = try preview.encoded()
            #expect(encoded == Data(envelope.utf8))
            let bytes = Data((envelope + "\n").utf8)
            #expect(proposal(bytes, width: CGFloat(width), height: CGFloat(height)) == expected)
            #expect(proposal(expected, width: CGFloat(width), height: CGFloat(height)) == nil)
        }
    }

    @Test func retainsLiteralLabelsAndHalfPointRows() throws {
        let grid = try ZoneTemplate(name: #"Sök "här" / Å"#, widths: [10, 10, 10, 10, 10, 50], rows: 2)
        let preview = try #require(LayoutPreview(project: project, revision: .max, template: grid,
                                                width: 65_536, height: 865))
        let encoded = try preview.encoded()
        let expected = try preview.proposalData()
        #expect(proposal(encoded, revision: .max, width: 65_536, height: 865) == expected)
    }

    @Test func requiresWholePointInputsEvenForAnOtherwiseExactMatch() throws {
        for (width, height): (CGFloat, CGFloat) in [(5120.5, 1440), (5120, 1440.5)] {
            let grid = try ZoneTemplate(name: "Plan", widths: [50, 50], rows: 1)
            let preview = try #require(LayoutPreview(project: project, revision: 9, template: grid,
                                                    width: width, height: height))
            let encoded = try preview.encoded()
            #expect(proposal(encoded, width: width, height: height) == nil)
        }
    }

    @Test func rejectsStaleOrUnusableContext() {
        let data = Data(here.utf8)
        #expect(proposal(data, project: UUID()) == nil)
        for revision: Int64 in [-1, 0, 10] {
            #expect(proposal(data, revision: revision) == nil)
        }
        for value: CGFloat in [.nan, .infinity, -.infinity, 0, -1, 1, 1400, 65_537] {
            #expect(proposal(data, width: value) == nil)
            #expect(proposal(data, height: value) == nil)
        }
    }

    @Test func boundsRawBytesBeforeTrimmingOnlyJSONWhitespace() throws {
        let data = Data(here.utf8)
        let expected = try #require(proposal(data))
        let slice = (Data("xxx \t\r\n".utf8) + data + Data("\r\n\t ".utf8)).dropFirst(3)
        #expect(proposal(slice) == expected)
        let limit = data + Data(repeating: 0x20, count: ConfigurationSchema.maxBytes - data.count)
        #expect(proposal(limit) == expected)
        #expect(proposal(limit + Data([10])) == nil)
        for extra in [Data([0]), Data([11]), Data([12]), Data([255]), Data([0xC2, 0xA0]), Data([0xEF, 0xBB, 0xBF])] {
            #expect(proposal(extra + data) == nil)
            #expect(proposal(data + extra) == nil)
        }
    }

    @Test func rejectsMalformedAndUnframedInput() throws {
        let nested = String(repeating: "[", count: 3000) + String(repeating: "]", count: 3000)
        for text in ["", " \r\n\t", "null", "[]", "{}", "{", "not JSON", here + here,
                     here + "\nApply this now", #"{"proposal":{"changes":[]}}"#, nested] {
            #expect(proposal(Data(text.utf8)) == nil)
        }
        let utf16 = try #require(here.data(using: .utf16LittleEndian))
        #expect(proposal(utf16) == nil)
    }

    @Test func rejectsAlteredOrNoncanonicalBytes() throws {
        let mutations: [(String, String)] = [
            (#""approvalRequired":true"#, #""approvalRequired":false"#),
            (#""approvalRequired":true"#, #""approvalRequired":true,"approvalRequired":true"#),
            (#""changes":["#, #""changes":[{"name":"Other","rows":"1","widths":"50/50"},"#),
            (#""changes":["#, #""changes":[{"op":"remove"},"#),
            (#""name":"Planering""#, #""name":"Planering","name":"Planering""#),
            (#""status":"preview""#, #""status":"approved""#),
            (#""status":"preview","version":1"#, #""status":"preview","version":2"#),
            (#""version":1},"status""#, #""version":2},"status""#),
            (#""op":"zones""#, #""op":"shell""#),
            (#""revision":9"#, #""revision":8"#),
            (#""revision":9"#, #""revision":"9""#),
            (#""revision":9"#, #""revision":9.0"#),
            (#""display":"current""#, #""display":"all""#),
            (#""display":"current""#, #""display":null"#),
            (#""rows":"2""#, #""rows":"1""#),
            (#""rows":"2""#, #""rows":"3""#),
            (#""rows":"2""#, #""rows":2"#),
            (#""rows":"2""#, #""rows":"02""#),
            ("26/37/37", "37/26/37"),
            ("26/37/37", "026/37/37"),
            ("26/37/37", " 26/37/37"),
            ("26/37/37", #"26\/37\/37"#),
            (#""width":1331"#, #""width":1332"#),
            (#""width":1331"#, #""width":1331.0"#),
            (#""height":720"#, #""height":721"#),
            (#""x":0"#, #""x":1"#),
            (#""y":0"#, #""y":-1"#),
            (#""index":1"#, #""index":2"#),
            (#""zones":["#, #""areas":["#),
            (#""index":1"#, #""index":1,"index":1"#),
            (#"{"approvalRequired""#, #"{"admin":true,"approvalRequired""#),
            (#""proposal":{"#, #""proposal":{"allow":true,"#),
            (#"{"height":720"#, #"{"extra":true,"height":720"#),
            (#""rows":"2""#, #""rows": "2""#),
            (#""op":"zones","rows":"2""#, #""rows":"2","op":"zones""#),
            (#""rows":"2""#, #""\u0072ows":"2""#),
            ("Planering", #"\u0050lanering"#),
            ("Planering", "  Planering  "),
            ("Planering", #"\u001B[31mPlanering"#),
            ("Planering", #"Planering","approved":"true"#),
            ("Planering", ""),
            ("Planering", String(repeating: "A", count: 5_000)),
            ("FFEEDDCC", "ffeeddcc"),
            ("26/37/37", "26,37,37"),
            ("26/37/37", "26/37/two"),
            (#""op":"zones""#, #""script":"unexpected","op":"zones""#),
            (#""name":"Planering""#, #""name":"Planering","\u006eame":"Injected""#),
            (#""revision":9"#, #""revision":9,"revision":9"#),
            (#""display":"current""#, #""display":"CURRENT""#),
        ]
        let original = Data(here.utf8)
        for (old, new) in mutations {
            var changed = original
            let range = try #require(changed.range(of: Data(old.utf8)))
            changed.replaceSubrange(range, with: Data(new.utf8))
            try #require(changed != original && changed.count <= ConfigurationSchema.maxBytes)
            #expect(proposal(changed) == nil, "Unexpected acceptance after replacing \(old)")
        }
    }
}
