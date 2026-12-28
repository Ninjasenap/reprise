import Foundation
import RepriseCore
import Testing

struct ConfigurationSchemaTests {
    private typealias Schema = ConfigurationSchema

    private func preview(_ change: [String: String], in book: ProjectBook) throws -> ProjectBook {
        let data = try JSONSerialization.data(withJSONObject: [
            "version": Schema.version, "revision": 1, "changes": [change]
        ])
        return try ConfigurationProposal.preview(data, in: book, revision: 1).after
    }

    @Test func stableDiscoveryIsIndependentOfProjectData() throws {
        let data = try Schema.encoded()
        #expect(data == (try Schema.encoded()))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["version"] as? Int == 1)
        #expect(root["maxBytes"] as? Int == 16_384)
        #expect(root["maxOperations"] as? Int == 24)
        #expect(root["maxProjects"] as? Int == ProjectBook.maximumProjects)
        #expect(root["approvalRequired"] as? Bool == true)
        #expect(root["required"] as? [String] == ["version", "revision", "changes"])
        #expect(root["projects"] == nil && root["revision"] == nil)
        let settings = try #require(root["settings"] as? [[String: Any]])
        #expect(Set(settings.compactMap { $0["key"] as? String }) == [
            "project.name", "project.layout", "project.zones.name", "project.widths", "project.rows",
            "project.display", "project.learning", "project.highContrast", "project.previewDelay",
            "project.dragModifier", "project.tabs", "project.chat"
        ])
        let operations = try #require(root["operations"] as? [[String: Any]])
        let names = operations.compactMap { $0["op"] as? String }
        let expected = [
            "create", "rename", "layout", "remove", "zones", "clearZones",
            "saveTemplate", "forgetTemplate", "preferences", "resources"
        ]
        #expect(names == expected)
        let scoped = try Schema.encoded(singleProject: true)
        let document = try #require(JSONSerialization.jsonObject(with: scoped) as? [String: Any])
        let allowed = try #require(document["operations"] as? [[String: Any]])
        let scopedNames = allowed.compactMap { $0["op"] as? String }
        let scopedExpected = [
            "rename", "layout", "zones", "clearZones", "saveTemplate", "forgetTemplate", "preferences", "resources"
        ]
        #expect(scopedNames == scopedExpected)
    }

    @Test func registryCoversSnapshotSettingsAndDetectsAnUnregisteredField() throws {
        let book = try ProjectBook(names: ["Fixture"])
        let snapshot = try ConfigurationProposal.snapshot(book, revision: 1)
        let root = try #require(JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
        let items = try #require(root["projects"] as? [[String: String]])
        let summaries = Set(["hasResources", "hasCustomZones", "displayCount", "savedCount"])
        let schema = try #require(JSONSerialization.jsonObject(with: Schema.encoded()) as? [String: Any])
        let readOnly = try #require(schema["readOnlySnapshotFields"] as? [String: String])
        #expect(Set(readOnly.keys) == summaries)
        let fields = Set(try #require(items.first).keys)
        #expect(summaries.isSubset(of: fields))
        let editable = fields.subtracting(summaries).subtracting(["id"])
        let registered = Set(Schema.settings.map(\.field))
        #expect(Schema.settings.filter { $0.field == "name" }.count == 2)
        #expect(Set(Schema.settings.map(\.key)).count == Schema.settings.count)
        #expect(registered.subtracting(editable) == ["widths", "rows", "display", "tabs", "chat"])
        #expect(editable.isSubset(of: registered))
        let fixture = editable.union(["unregistered"])
        #expect(fixture.subtracting(registered) == ["unregistered"])
        let actionFields = Set(Schema.operations.flatMap { $0.required + $0.optional })
        #expect(actionFields == registered.union(["op", "id"]))
    }

    @Test func constraintsAndDefaultsMatchManualCreation() throws {
        let name = try #require(Schema.settings.first { $0.key == "project.name" })
        #expect(name.maxCharacters == ProjectBook.maximumNameLength)
        #expect(name.maxUTF8Bytes == ProjectBook.maximumNameBytes)
        #expect(name.minCharacters == 1 && name.defaultValue == nil)
        #expect(name.reset == .explicitValueRequired && name.sensitivity == .privateLabel)
        let layout = try #require(Schema.settings.first { $0.key == "project.layout" })
        #expect(layout.allowedValues == ["focus", "thirds", "halves"])
        #expect(layout.reset == .setDefaultValue && layout.sensitivity == .projectMetadata)
        var manual = try ProjectBook(names: ["A"])
        let defaults = try preview(["op": "create", "name": "B"], in: manual)
        _ = try manual.create("B")
        #expect(layout.defaultValue == manual.projects.last?.layout.rawValue)
        #expect(layout.defaultValue == defaults.projects.last?.layout.rawValue)
        for value in try #require(layout.allowedValues) {
            let created = try preview(["op": "create", "name": "C", "layout": value], in: manual)
            #expect(created.projects.last?.layout.rawValue == value)
        }
    }

    @Test func optionMetadataMatchesManualDefaultsAndConsent() throws {
        let defaults = ProjectOptions.empty
        let entries = Dictionary(uniqueKeysWithValues: Schema.settings.map { ($0.key, $0) })
        #expect(entries["project.learning"]?.defaultValue == String(defaults.learning))
        #expect(entries["project.learning"]?.allowedValues == ["false"])
        #expect(entries["project.previewDelay"]?.defaultValue == String(defaults.previewDelay))
        #expect(entries["project.highContrast"]?.defaultValue == String(defaults.highContrast))
        #expect(entries["project.highContrast"]?.allowedValues == ["true", "false"])
        let drag = try #require(entries["project.dragModifier"])
        #expect(drag.field == "dragModifier" && drag.scope == "project" && drag.type == "string")
        #expect(drag.sensitivity == .projectMetadata)
        #expect(drag.reset == .setDefaultValue)
        #expect(drag.defaultValue == defaults.dragModifier.rawValue)
        #expect(drag.allowedValues == ["shift", "option", "shiftOption", "controlOption", "disabled"])
        #expect(entries["project.rows"]?.allowedValues == ZoneTemplate.rowRange.map { String($0) })
        #expect(entries["project.zones.name"]?.maxCharacters == ZoneTemplate.maximumNameLength)
        #expect(entries["project.display"]?.sensitivity == .privateIdentifier)
        for key in ["project.tabs", "project.chat"] {
            #expect(entries[key]?.sensitivity == .privateResource)
            #expect(entries[key]?.defaultValue == "")
        }
    }

    @Test func operationFieldsMatchAcceptedAndRejectedProposals() throws {
        var book = try ProjectBook(names: ["A", "B", "D"])
        let id = book.projects[1].id.uuidString
        var options = ProjectOptions.empty
        try options.setTemplate(ZoneTemplate(name: "Saved", widths: [50, 50], rows: 1))
        try book.setOptions(options, for: book.projects[1].id)
        let samples = [
            ["op": "create", "name": "C"],
            ["op": "rename", "name": "C", "id": id],
            ["op": "layout", "layout": "thirds", "id": id],
            ["op": "remove", "id": id],
            ["op": "zones", "name": "New", "id": id, "widths": "30,40,30", "rows": "2"],
            ["op": "clearZones", "id": id],
            ["op": "saveTemplate", "id": id, "name": "Second", "widths": "26/37/37", "rows": "1"],
            ["op": "forgetTemplate", "id": id, "name": "Saved"],
            ["op": "preferences", "id": id, "highContrast": "true"],
            ["op": "resources", "id": id, "tabs": "https://example.test/"]
        ]
        let optionalFields = [
            "create": ["layout"], "zones": ["display"], "clearZones": ["display"],
            "preferences": ["learning", "highContrast", "previewDelay", "dragModifier"], "resources": ["chat"]
        ]
        #expect(Schema.operations.map(\.op) == samples.compactMap { $0["op"] })
        for (operation, change) in zip(Schema.operations, samples) {
            #expect(operation.minOptional == (operation.op == "preferences" ? 1 : 0))
            #expect(operation.required.count + operation.minOptional == change.count)
            #expect(Set(operation.required) == Set(change.keys).subtracting(operation.optional))
            #expect(operation.optional == (optionalFields[operation.op] ?? []))
            #expect(Schema.acceptsFields(change))
            #expect(try preview(change, in: book) != book)
            let omissions = change.keys.map { key in change.filter { $0.key != key } }
            var extra = change
            extra["unexpected"] = "value"
            for invalid in omissions + [extra, ["op": "unknown"]] {
                #expect(!Schema.acceptsFields(invalid))
                #expect(throws: (any Error).self) { try preview(invalid, in: book) }
            }
        }
        let optional = ["op": "create", "name": "C", "layout": "halves"]
        #expect(Schema.acceptsFields(optional))
        #expect(try preview(optional, in: book).projects.last?.layout == .halves)
    }

    @Test func layoutAndWidthsAdvertiseRatios() throws {
        let data = try Schema.encoded()
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = try #require(root["settings"] as? [[String: Any]])
        let layout = try #require(settings.first { $0["key"] as? String == "project.layout" })
        let widths = try #require(settings.first { $0["key"] as? String == "project.widths" })

        #expect(layout["allowedValues"] as? [String] == ZoneLayout.allCases.map(\.rawValue))
        #expect(layout["defaultValue"] as? String == ZoneLayout.focus.rawValue)
        #expect(widths["allowedValues"] == nil)

        for setting in [layout, widths] {
            let format = try #require(setting["ratioFormat"] as? [String: Any])
            #expect(format["separators"] as? [String] == ["/", ","])
            #expect(format["mixedSeparators"] as? Bool == false)
            #expect(format["spacesAroundSeparators"] as? Bool == true)
            #expect(format["minColumns"] as? Int == 2)
            #expect(format["maxColumns"] as? Int == 6)
            #expect(format["minWidth"] as? Int == 10)
            #expect(format["sum"] as? Int == 100)
            let example = try #require(format["example"] as? String)
            #expect(ZoneTemplate.parseWidths(example) == [26, 37, 37])
        }
    }
}
