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
        #expect(settings.compactMap { $0["key"] as? String } == ["project.name", "project.layout"])
        let operations = try #require(root["operations"] as? [[String: Any]])
        #expect(operations.compactMap { $0["op"] as? String } == ["create", "rename", "layout", "remove"])
    }

    @Test func registryCoversSnapshotSettingsAndDetectsAnUnregisteredField() throws {
        let book = try ProjectBook(names: ["Fixture"])
        let snapshot = try ConfigurationProposal.snapshot(book, revision: 1)
        let root = try #require(JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
        let items = try #require(root["projects"] as? [[String: String]])
        let editable = Set(try #require(items.first).keys).subtracting(["id"])
        let registered = Set(Schema.settings.map(\.field))
        #expect(registered.count == Schema.settings.count)
        #expect(Set(Schema.settings.map(\.key)).count == Schema.settings.count)
        #expect(Schema.settings.allSatisfy { $0.scope == "project" && $0.key == "project." + $0.field })
        #expect(registered == editable)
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

    @Test func operationFieldsMatchAcceptedAndRejectedProposals() throws {
        let book = try ProjectBook(names: ["A", "B"])
        let id = book.projects[1].id.uuidString
        let samples = [
            ["op": "create", "name": "C"],
            ["op": "rename", "name": "C", "id": id],
            ["op": "layout", "layout": "thirds", "id": id],
            ["op": "remove", "id": id]
        ]
        #expect(Schema.operations.map(\.op) == samples.compactMap { $0["op"] })
        for (operation, change) in zip(Schema.operations, samples) {
            #expect(operation.required.count == change.count)
            #expect(Set(operation.required) == Set(change.keys))
            #expect(operation.optional == (operation.op == "create" ? ["layout"] : []))
            #expect(Schema.acceptsFields(change))
            #expect(try preview(change, in: book) != book)
            let omissions = operation.required.map { key in change.filter { $0.key != key } }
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
}
