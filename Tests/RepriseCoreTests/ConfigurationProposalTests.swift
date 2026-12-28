import Foundation
import RepriseCore
import Testing

struct ConfigurationProposalTests {
    private func request(_ changes: String, revision: Int64 = 1) -> Data {
        Data(#"{"version":1,"revision":\#(revision),"changes":[\#(changes)]}"#.utf8)
    }

    private func reject(_ data: Data, in book: ProjectBook, revision: Int64 = 1) {
        #expect(throws: (any Error).self) {
            try ConfigurationProposal.preview(data, in: book, revision: revision)
        }
    }

    @Test func snapshotContainsOnlyOrderedPublicFields() throws {
        var book = try ProjectBook(names: ["Zulu", "Alpha"])
        try book.setLayout(.thirds, for: book.projects[1].id)
        let data = try ConfigurationProposal.snapshot(book, revision: 42)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(root.keys) == ["version", "revision", "projects"])
        #expect(root["version"] as? Int == 1)
        #expect(root["revision"] as? Int == 42)
        let items = try #require(root["projects"] as? [[String: String]])
        let expected = book.projects.map {
            ["id": $0.id.uuidString, "name": $0.name, "layout": $0.layout.rawValue,
             "learning": "false", "highContrast": "false", "previewDelay": "420",
             "dragModifier": "shift",
             "hasResources": "false", "hasCustomZones": "false", "displayCount": "0", "savedCount": "0"]
        }
        #expect(items == expected)
        try book.select(book.projects[1].id)
        #expect(try ConfigurationProposal.snapshot(book, revision: 42) == data)
        reject(data, in: book, revision: 42)
    }

    @Test func previewsAllOperationsWithoutApplyingOrSwitching() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let before = try ConfigurationProposal.snapshot(book, revision: 1)
        let data = request(#"""
        {"op":"create","name":"News","layout":"halves"},
        {"op":"rename","id":"\#(book.active)","name":"A: \"B\" \\ C"},
        {"op":"layout","id":"\#(book.active)","layout":"thirds"},
        {"op":"remove","id":"\#(book.projects[1].id)"},
        {"op":"create","name":"Default"}
        """#)
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.before == book && plan.revision == 1)
        #expect(plan.after.active == book.active)
        #expect(plan.after.projects.map(\.name) == [#"A: "B" \ C"#, "News", "Default"])
        #expect(plan.after.projects.map(\.layout) == [.thirds, .halves, .focus])
        #expect(try ConfigurationProposal.snapshot(book, revision: 1) == before)
    }

    @Test func removalOfActiveProjectStaysInThePreview() throws {
        let book = try ProjectBook(names: ["A", "B", "C"])
        let data = request(#"{"op":"remove","id":"\#(book.active)"}"#)
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.before.active == book.projects[0].id)
        #expect(plan.after.active == book.projects[1].id)
        #expect(plan.after.projects == Array(book.projects.dropFirst()))
    }

    @Test func removalCannotLeaveFewerThanTwoProjectsAtAnyStep() throws {
        func remove(_ project: ProjectBook.Project) -> String { #"{"op":"remove","id":"\#(project.id)"}"# }
        let create = #"{"op":"create","name":"New"}"#
        let pair = try ProjectBook(names: ["A", "B"])
        let trio = try ProjectBook(names: ["A", "B", "C"])
        let rejected = [
            (pair, remove(pair.projects[0])),
            (pair, remove(pair.projects[1])),
            (pair, remove(pair.projects[1]) + "," + create),
            (trio, remove(trio.projects[1]) + "," + remove(trio.projects[2]))
        ]
        for (book, changes) in rejected {
            #expect(throws: ConfigurationProposal.Failure.invalid) {
                try ConfigurationProposal.preview(request(changes), in: book, revision: 1)
            }
        }
        let replaced = try ConfigurationProposal.preview(
            request(create + "," + remove(pair.projects[1])), in: pair, revision: 1).after
        #expect(replaced.projects.map(\.name) == ["A", "New"])
    }

    @Test func singleProjectBooksStayReadableAndEditable() throws {
        let original = try ProjectBook(names: ["Only"])
        let book = try JSONDecoder().decode(ProjectBook.self, from: JSONEncoder().encode(original))
        #expect(book == original)
        #expect(try !ConfigurationProposal.snapshot(book, revision: 1).isEmpty)
        let rename = request(#"{"op":"rename","id":"\#(book.active)","name":"Renamed"}"#)
        let after = try ConfigurationProposal.preview(rename, in: book, revision: 1).after
        #expect(after.projects.map(\.name) == ["Renamed"])
        // The proposal limit must not leak into the model used by the manual UI.
        var manual = try ProjectBook(names: ["A", "B"])
        try manual.remove(manual.projects[1].id)
        #expect(manual.projects.map(\.name) == ["A"])
    }

    @Test func rejectsInvalidEnvelopesAndAmbiguousJSON() throws {
        let book = try ProjectBook(names: ["A"])
        let change = #"{"op":"create","name":"B"}"#
        for json in [
            "", "{", "[]",
            #"{"version":2,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":true,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":1,"changes":[\#(change)]}"#,
            #"{"version":1,"revision":1,"changes":[\#(change)],"active":null}"#,
            #"{"version":1,"revision":1,"changes":[\#(change)],}"#,
            #"{"version":1,"revision":1,"changes":[\#(change), ]}"#,
            #"{"version":1,"revision":1,"revision":1,"changes":[\#(change)]}"#,
            #"{"version":1,"revision":1.000000000000000001,"changes":[\#(change)]}"#
        ] { reject(Data(json.utf8), in: book) }
        reject(Data([0xff, 0x00]), in: book)
        reject(request(#"{"op":"create","name":"One","\u006eame":"Two"}"#), in: book)
        reject(request(change), in: book, revision: 2)
        reject(request(change, revision: 0), in: book, revision: 0)
        let large: Int64 = 9_007_199_254_740_993
        let valid = try ConfigurationProposal.preview(request(change, revision: large), in: book, revision: large)
        #expect(valid.revision == large)
        reject(request(change, revision: large), in: book, revision: large - 1)
    }

    @Test func rejectsInvalidOperationsWithoutPartialChanges() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let id = book.active
        let valid = #"{"op":"create","name":"Gamma"}"#
        for change in [
            #"{"op":"select","id":"\#(id)"}"#,
            #"{"op":"script","id":"\#(id)"}"#,
            #"{"op":"create","name":"Delta","id":"\#(id)"}"#,
            #"{"op":"create","name":"Delta","layout":null}"#,
            #"{"op":"create","name":"Delta","layout":"grid"}"#,
            #"{"op":"create","name":"alpha"}"#,
            #"{"op":"create","name":"bad\nname"}"#,
            #"{"op":"rename","id":"\#(id)","name":"New","layout":"thirds"}"#,
            #"{"op":"rename","id":"\#(id)","name":" "}"#,
            #"{"op":"rename","id":"\#(UUID())","name":"New"}"#,
            #"{"op":"layout","id":"\#(id)"}"#,
            #"{"op":"layout","id":"\#(id)","layout":"grid"}"#,
            #"{"op":"layout","id":"\#(id)","layout":"focus","name":"New"}"#,
            #"{"op":"layout","id":"\#(UUID())","layout":"focus"}"#,
            #"{"op":"remove","id":"\#(id)","name":"Alpha"}"#,
            #"{"op":"remove","id":"invalid"}"#,
            #"{"op":"remove","id":"\#(UUID())"}"#,
            #"{"op":"remove","id":"\#(id)"},{"op":"rename","id":"\#(id)","name":"New"}"#
        ] { reject(request(valid + "," + change), in: book) }
        #expect(book.projects.map(\.name) == ["Alpha", "Beta"])
        #expect(book.active == id)
    }

    @Test func rejectsEmptyUnchangedAndInvalidCatalogs() throws {
        let book = try ProjectBook(names: ["A"])
        let id = book.active
        reject(request(""), in: book)
        reject(request(#"{"op":"layout","id":"\#(id)","layout":"focus"}"#), in: book)
        reject(request(#"{"op":"rename","id":"\#(id)","name":"B"},{"op":"rename","id":"\#(id)","name":"A"}"#), in: book)
        reject(request(#"{"op":"remove","id":"\#(id)"}"#), in: book)
        let full = try ProjectBook(names: (1...12).map(String.init))
        reject(request(#"{"op":"create","name":"Extra"}"#), in: full)
    }

    @Test func acceptsOnlyBoundedProposals() throws {
        let book = try ProjectBook(names: ["A"])
        let changes = (1...25).map { #"{"op":"rename","id":"\#(book.active)","name":"A\#($0)"}"# }
        var data = request(changes.prefix(24).joined(separator: ","))
        data.append(Data(repeating: 32, count: 16 * 1024 - data.count))
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 1)
        #expect(plan.after.projects[0].name == "A24")
        data.append(32)
        reject(data, in: book)
        reject(request(changes.joined(separator: ",")), in: book)
    }

    private func configured(_ edit: (inout ProjectOptions) throws -> Void) throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        var options = book.projects[0].options
        try edit(&options)
        try book.setOptions(options, for: book.projects[0].id)
        return book
    }

    private static let display = "ABCDEF01-2345-4678-9ABC-DEF012345678"
    private static let chat = "https://chatgpt.com/c/abcdef01-2345-4678-9abc-def012345678"

    @Test func zoneOperationsMatchManualEditsAndKeepSavedTemplates() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let id = book.projects[0].id
        let set = try ConfigurationProposal.preview(request(#"""
        {"op":"zones","id":"\#(id)","name":"Wide","widths":"60,40","rows":"1"},
        {"op":"zones","id":"\#(id)","name":"Grid","widths":"25,50,25","rows":"2","display":"\#(Self.display.lowercased())"}
        """#), in: book, revision: 1).after
        var expected = book.projects[0].options
        try expected.setTemplate(ZoneTemplate(name: "Wide", widths: [60, 40], rows: 1))
        try expected.setTemplate(ZoneTemplate(name: "Grid", widths: [25, 50, 25], rows: 2), display: Self.display)
        #expect(set.projects[0].options == expected)
        #expect(set.projects[1] == book.projects[1])

        let noDefault = try ConfigurationProposal.preview(
            request(#"{"op":"clearZones","id":"\#(id)"}"#), in: set, revision: 1).after
        var withoutCustom = expected
        withoutCustom.custom = nil
        #expect(noDefault.projects[0].options == withoutCustom)

        let noOverride = try ConfigurationProposal.preview(
            request(#"{"op":"clearZones","id":"\#(id)","display":"\#(Self.display)"}"#), in: set, revision: 1).after
        expected.byDisplay[Self.display] = nil
        #expect(noOverride.projects[0].options == expected)
        #expect(noOverride.projects[0].options.saved.map(\.name) == ["Grid", "Wide"])
    }

    @Test(arguments: ZoneModifier.allCases)
    func dragModifierMatchesManualEdit(_ modifier: ZoneModifier) throws {
        var book = try configured { $0.dragModifier = modifier == .shift ? .option : .shift }
        try book.select(book.projects[1].id)
        let id = book.projects[0].id
        let after = try ConfigurationProposal.preview(request(#"""
        {"op":"preferences","id":"\#(id)","dragModifier":"\#(modifier.rawValue)"}
        """#), in: book, revision: 1, only: id).after
        var options = book.projects[0].options
        options.dragModifier = modifier
        var manual = book
        try manual.setOptions(options, for: id)
        #expect(after == manual)

        let data = try ConfigurationProposal.snapshot(after, revision: 2, only: id)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(root["projects"] as? [[String: String]])
        #expect(items.count == 1)
        #expect(items.first?["id"] == id.uuidString)
        #expect(items.first?["dragModifier"] == modifier.rawValue)
    }

    @Test(arguments: [
        "\"\"", #""Shift""#, #"" shift""#, #""shift ""#, #""command""#, #""shift,option""#,
        "null", "true", "1", #"["shift"]"#, #"{"value":"shift"}"#
    ])
    func dragModifierRejectsUnknownValuesAndWrongTypes(_ json: String) throws {
        let book = try configured { $0.dragModifier = .option }
        let id = book.projects[0].id
        let data = request(#"""
        {"op":"preferences","id":"\#(id)","highContrast":"true","dragModifier":\#(json)}
        """#)
        #expect(throws: ConfigurationProposal.Failure.invalid) {
            try ConfigurationProposal.preview(data, in: book, revision: 1, only: id)
        }
    }

    @Test func dragModifierRejectsMixedScopeAndStaleRevision() throws {
        let book = try configured { $0.dragModifier = .option }
        let id = book.projects[0].id
        let valid = #"{"op":"preferences","id":"\#(id)","dragModifier":"disabled"}"#
        let misplaced = #"{"op":"resources","id":"\#(id)","tabs":"","dragModifier":"disabled"}"#
        let other = #"{"op":"preferences","id":"\#(book.projects[1].id)","dragModifier":"controlOption"}"#
        let mixed = request("\(valid),\(other)")
        #expect(try ConfigurationProposal.preview(mixed, in: book, revision: 1).after != book)
        #expect(throws: ConfigurationProposal.Failure.invalid) {
            try ConfigurationProposal.preview(mixed, in: book, revision: 1, only: id)
        }
        reject(request("\(valid),\(misplaced)"), in: book)
        #expect(throws: ConfigurationProposal.Failure.stale) {
            try ConfigurationProposal.preview(request(valid), in: book, revision: 2, only: id)
        }
    }

    @Test func preferencesAndResourcesPreserveUnmentionedValues() throws {
        let document = URL(fileURLWithPath: "/Fixture/Plan.docx", isDirectory: false)
        let book = try configured {
            $0.learning = true
            $0.dragModifier = .controlOption
            $0.resources = try ProjectResources(tabs: ["https://example.test/old"], chat: Self.chat, document: document)
        }
        let id = book.projects[0].id
        let after = try ConfigurationProposal.preview(request(#"""
        {"op":"preferences","id":"\#(id)","learning":"false","highContrast":"true","previewDelay":"1500"},
        {"op":"preferences","id":"\#(id)","previewDelay":"150"},
        {"op":"resources","id":"\#(id)","tabs":"https://example.test/a\nhttps://example.test/b"}
        """#), in: book, revision: 1).after
        var expected = book.projects[0].options
        expected.learning = false
        expected.highContrast = true
        expected.previewDelay = 150
        expected.resources = try ProjectResources(
            tabs: ["https://example.test/a", "https://example.test/b"], chat: Self.chat, document: document)
        #expect(after.projects[0].options == expected)

        let cleared = try ConfigurationProposal.preview(
            request(#"{"op":"resources","id":"\#(id)","tabs":"","chat":""}"#), in: after, revision: 1).after
        expected.resources = try ProjectResources(tabs: [], chat: nil, document: document)
        #expect(cleared.projects[0].options == expected)

        let link = request(#"{"op":"resources","id":"\#(id)","tabs":"","chat":"\#(Self.chat)"}"#)
        let relinked = try ConfigurationProposal.preview(link, in: cleared, revision: 1)
        expected.resources = try ProjectResources(tabs: [], chat: Self.chat, document: document)
        #expect(relinked.after.projects[0].options == expected)
    }

    @Test func learningCanOnlyBeRevokedAndHistoryIsPrivate() throws {
        let book = try configured { $0.learning = true }
        let id = book.active
        let snapshot = try ConfigurationProposal.snapshot(book, revision: 1)
        var observed = book
        var options = book.projects[0].options
        try options.history.record(display: UUID(), roles: [UUID(), UUID()], visit: UUID(), widths: [41, 59])
        try observed.setOptions(options, for: id)
        #expect(try ConfigurationProposal.snapshot(observed, revision: 1) == snapshot)
        let disable = request(#"{"op":"preferences","id":"\#(id)","learning":"false"}"#)
        let plan = try ConfigurationProposal.preview(disable, in: observed, revision: 1)
        #expect(plan.before == observed && plan.before.projects[0].options.history.observationCount == 1)
        #expect(plan.after.projects[0].options == .empty)
        let enable = request(#"{"op":"preferences","id":"\#(id)","learning":"true","highContrast":"true"}"#)
        reject(enable, in: observed)
        reject(enable, in: plan.after)
    }

    @Test func snapshotSummarizesOptionsWithoutPrivateValues() throws {
        let book = try configured {
            $0.resources = try ProjectResources(tabs: ["https://example.test/private"], chat: Self.chat,
                                                document: URL(fileURLWithPath: "/Fixture/Plan.docx", isDirectory: false))
            try $0.setTemplate(ZoneTemplate(name: "SecretZone", widths: [60, 40], rows: 1))
            try $0.setTemplate(ZoneTemplate(name: "SecretDisplay", widths: [50, 50], rows: 2), display: Self.display)
        }
        let data = try ConfigurationProposal.snapshot(book, revision: 1)
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(root["projects"] as? [[String: String]])
        let project = book.projects[0]
        #expect(items[0] == [
            "id": project.id.uuidString, "name": project.name, "layout": project.layout.rawValue,
            "learning": "false", "highContrast": "false", "previewDelay": "420", "hasResources": "true",
            "dragModifier": "shift",
            "hasCustomZones": "true", "displayCount": "1", "savedCount": "2",
        ])
        #expect(items[1]["hasResources"] == "false" && items[1]["hasCustomZones"] == "false")
        let text = String(decoding: data, as: UTF8.self).lowercased()
        for secret in ["example", "chatgpt", "plan.docx", "secretzone", "secretdisplay", Self.display.lowercased()] {
            #expect(!text.contains(secret))
        }
    }

    @Test func invalidOptionOperationsRejectTheWholeBatch() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let id = book.projects[0].id
        let valid = #"{"op":"rename","id":"\#(id)","name":"Changed"}"#
        #expect(try ConfigurationProposal.preview(request(valid), in: book, revision: 1).after != book)
        let zones = #""op":"zones","id":"\#(id)","name":"Z""#
        let clear = #""op":"clearZones","id":"\#(id)""#
        let preferences = #""op":"preferences","id":"\#(id)""#
        let resources = #""op":"resources","id":"\#(id)""#
        let nineTabs = Array(repeating: "https://example.test/a", count: 9).joined(separator: #"\n"#)
        var invalid = ["60,4 0", "060,40", "+60,40", "60,40,", "60,30", "95,5", "100", "", "６０,40"]
            .map { #"\#(zones),"widths":"\#($0)","rows":"1""# }
        invalid += ["0", "3", "01", "+1", " 1", ""].map { #"\#(zones),"widths":"60,40","rows":"\#($0)""# }
        invalid += [#""display":"main""#, #""display":"""#, #""path":"/tmp/a""#]
            .flatMap { [#"\#(zones),"widths":"60,40","rows":"1",\#($0)"#, "\(clear),\($0)"] }
        invalid += ["149", "1501", "0420", "+420", "420.0", " 420", "４２０", ""]
            .map { #"\#(preferences),"previewDelay":"\#($0)""# }
        invalid += [#""learning":"true""#, #""learning":"False""#, #""highContrast":"TRUE""#, #""highContrast":"1""#,
                    #""previewDelay":420"#, #""highContrast":"true","permission":"accessibility""#]
            .map { "\(preferences),\($0)" }
        invalid += [#""tabs":"https://example.test/a\n""#, #""tabs":"https://example.test/a\n\nhttps://example.test/b""#,
                    #""tabs":"https://example.test/a\r\nhttps://example.test/b""#, #""tabs":"https://example.test/?q=1""#,
                    #""tabs":"file:///Fixture/Plan.docx""#, #""tabs":"\#(nineTabs)""#, #""chat":"""#,
                    #""tabs":"","chat":"https://example.test/c/1""#, #""tabs":"","document":"/Fixture/Plan.docx""#]
            .map { "\(resources),\($0)" }
        invalid += [zones, preferences, resources, #"\#(zones),"widths":"60,40""#,
                    #""op":"clearZones","id":"\#(UUID())""#, #""op":"grant","id":"\#(id)""#]
        for fields in invalid { reject(request("\(valid),{\(fields)}"), in: book) }
    }

    @Test(arguments: ["26/37/37", "26,37,37", "26 / 37 / 37", "26 ,37,  37"])
    func layoutShorthandMatchesExplicitZones(_ raw: String) throws {
        var book = try ProjectBook(names: ["Alpha"])
        let id = book.projects[0].id
        try book.setLayout(.thirds, for: id)
        let shorthand = try ConfigurationProposal.preview(
            request(#"{"op":"layout","id":"\#(id.uuidString)","layout":"\#(raw)"}"#),
            in: book, revision: 1
        )
        let explicit = try ConfigurationProposal.preview(
            request(#"{"op":"zones","id":"\#(id.uuidString)","name":"26/37/37","widths":"\#(raw)","rows":"1"}"#),
            in: book, revision: 1
        )
        let template = try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: 1)
        let project = try #require(shorthand.after.projects.first)
        #expect(shorthand.after == explicit.after)
        #expect(project.layout == .thirds)
        #expect(project.options.custom == template)
        #expect(project.options.saved == [template])
    }

    @Test func createShorthandSavesTemplateAndKeepsFocusFallback() throws {
        let book = try ProjectBook(names: ["Alpha"])
        let proposal = try ConfigurationProposal.preview(
            request(#"{"op":"create","name":"Beta","layout":"26 / 37 / 37"}"#),
            in: book, revision: 1
        )
        let template = try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: 1)
        let project = try #require(proposal.after.projects.first { $0.name == "Beta" })
        #expect(project.layout == .focus)
        #expect(project.options.custom == template)
        #expect(project.options.saved == [template])
    }

    @Test(arguments: ["1", "2"])
    func explicitZonesKeepNameAndRows(_ rows: String) throws {
        let book = try ProjectBook(names: ["Alpha"])
        let id = book.projects[0].id
        let proposal = try ConfigurationProposal.preview(
            request(#"{"op":"zones","id":"\#(id.uuidString)","name":"Writing","widths":"26/37/37","rows":"\#(rows)"}"#),
            in: book, revision: 1
        )
        let count = try #require(Int(rows))
        let template = try ZoneTemplate(name: "Writing", widths: [26, 37, 37], rows: count)
        #expect(proposal.after.projects[0].options.custom == template)
    }

    // Backslash sequences are JSON escapes that the request decoder resolves.
    @Test(arguments: [
        "", "100", "26/37,37", "26//37/37", "/26/37/37", "26/37/37/",
        " 26/37/37", "26/37/37 ", #"26\t/37/37"#, #"26/37/37\n"#, #"26/\u000037/37"#,
        "026/37/37", "+26/37/37", "-26/63/63", "2 6/37/37", "26%/37%/37%", "26.0/37/37",
        #"\uFF12\uFF16/37/37"#, #"26\u00A0/37/37"#, "99999999999999999999/37/37",
        "26/37/36", "9/45/46", "10/10/10/10/10/10/40"
    ])
    func malformedWidthsRejectEveryOperation(_ raw: String) throws {
        let book = try ProjectBook(names: ["Alpha"])
        let id = book.projects[0].id.uuidString
        reject(request(#"{"op":"layout","id":"\#(id)","layout":"\#(raw)"}"#), in: book)
        reject(request(#"{"op":"create","name":"Beta","layout":"\#(raw)"}"#), in: book)
        reject(request(#"{"op":"zones","id":"\#(id)","name":"Custom","widths":"\#(raw)","rows":"1"}"#), in: book)
        // A valid first operation must not rescue a malformed second one.
        reject(request(#"{"op":"rename","id":"\#(id)","name":"Gamma"},{"op":"layout","id":"\#(id)","layout":"\#(raw)"}"#), in: book)
    }
}
