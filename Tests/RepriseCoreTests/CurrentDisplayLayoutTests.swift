import Foundation
import RepriseCore
import Testing

private let hereCommand = "Spara layout här 26/37/37 i två rader som Planering"
private let defaultCommand = "Spara layout 26/37/37 i två rader som Planering"
private let literalCommand = "Spara layout 26/37/37 i två rader som här 50/50"

@Suite struct CurrentDisplayLayoutTests {
    private func input(_ command: String, project: UUID, extra: [String: Any] = [:]) throws -> Data {
        var fields: [String: Any] = [
            "version": 1, "project": project.uuidString, "revision": 7,
            "command": command, "width": 5120, "height": 1440,
        ]
        fields.merge(extra) { _, new in new }
        return try JSONSerialization.data(withJSONObject: fields)
    }

    private func preview(_ command: String, project: UUID) throws -> LayoutPreview {
        let data = try input(command, project: project)
        let request = try #require(LayoutPreviewRequest(data))
        return try #require(LayoutPreview(request))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try #require(value)
    }

    @Test(arguments: [
        hereCommand,
        "Skapa layout här 26/37/37 i två rader som Planering",
        "SKAPA LAYOUT HÄR 26, 37, 37 I 2 RADER SOM Planering",
        "  Spara   layout   ha\u{308}r   26/37/37 i två rader som Planering  ",
    ])
    func explicitDisplay(_ command: String) throws {
        let request = try #require(LayoutCommand.request(command))
        #expect(request.currentDisplay)
        #expect(request.template.name == "Planering")
        #expect(request.template.widths == [26, 37, 37])
        #expect(request.template.rows == 2)
        #expect(LayoutCommand.parse(command) == nil)
        #expect(LayoutCommand.recognizes(command))
    }

    @Test(arguments: [
        (defaultCommand, "Planering"),
        (literalCommand, "här 50/50"),
        ("Skapa layout 26/37/37 i två rader som HÄR", "HÄR"),
    ])
    func defaultDisplay(_ command: String, name: String) throws {
        let request = try #require(LayoutCommand.request(command))
        let parsed = try #require(LayoutCommand.parse(command))
        #expect(!request.currentDisplay)
        #expect(request.template == parsed)
        #expect(parsed.name == name)
        #expect(parsed.widths == [26, 37, 37])
        #expect(parsed.rows == 2)
    }

    @Test(arguments: [
        "Spara layout här här 26/37/37 i två rader som Planering",
        "Spara layout 26/37/37 här i två rader som Planering",
        "Spara layout här26/37/37 i två rader som Planering",
        "Spara layout hä 26/37/37 i två rader som Planering",
        "Spara layout här i två rader som Planering",
        "Spara layout här", "Spara layout här 50/50 i två rader här",
        "Spara layout har 50/50", "Spara layout här 50/50 som", "Spara layout här ５０/５０",
        "Spara layout här\t26/37/37 i två rader som Planering",
        "Spara layout här\u{3000}26/37/37 i två rader som Planering",
        "Spara layout här 26/37,37 i två rader som Planering",
        "Skapa layout här 26/37/37 i två rader som Planering\nStarta appen",
    ])
    func malformedIsRecognizedButRejected(_ command: String) throws {
        #expect(LayoutCommand.recognizes(command))
        #expect(LayoutCommand.request(command) == nil)
        #expect(LayoutCommand.parse(command) == nil)
        let data = try input(command, project: UUID())
        #expect(LayoutPreviewRequest(data).flatMap(LayoutPreview.init) == nil)
    }

    @Test func requestRejectsDisplayField() throws {
        for command in [hereCommand, defaultCommand] {
            for field in [["display": "current"], ["currentDisplay": UUID().uuidString]] {
                let data = try input(command, project: UUID(), extra: field)
                #expect(LayoutPreviewRequest(data) == nil)
            }
        }
    }

    @Test(arguments: [
        (hereCommand, true, "Planering"), (defaultCommand, false, "Planering"), (literalCommand, false, "här 50/50"),
    ])
    func previewOutput(_ command: String, explicit: Bool, name: String) throws {
        let project = UUID()
        let preview = try preview(command, project: project)
        let output = try object(preview.encoded())
        #expect(Set(output.keys) == ["version", "status", "approvalRequired", "proposal", "zones"])
        #expect(output["version"] as? Int == 1)
        #expect(output["status"] as? String == "preview")
        #expect(output["approvalRequired"] as? Bool == true)

        var change: [String: String] = [
            "id": project.uuidString, "op": "zones", "name": name, "widths": "26/37/37", "rows": "2",
        ]
        if explicit { change["display"] = "current" }
        let expected: NSDictionary = ["version": 1, "revision": 7, "changes": [change]]
        #expect(output["proposal"] as? NSDictionary == expected)
        #expect(try object(preview.proposalData()) as NSDictionary == expected)

        let columns = [(0, 1331), (1331, 1895), (3226, 1894)]
        let zones = (0..<6).map { i in
            ["index": i + 1, "x": columns[i % 3].0, "y": i / 3 * 720, "width": columns[i % 3].1, "height": 720]
        }
        #expect(output["zones"] as? [[String: Int]] == zones)
    }

    @Test(arguments: [(hereCommand, true), (defaultCommand, false)])
    func proposalTargetsOnlyRequestedLayout(_ command: String, explicit: Bool) throws {
        let book = try ProjectBook(names: ["Studio", "Beta"])
        let screen = UUID()
        let data = try preview(command, project: book.active).proposalData()
        let result = try ConfigurationProposal.preview(
            data, in: book, revision: 7, only: book.active, currentDisplay: screen)
        let grid = try ZoneTemplate(name: "Planering", widths: [26, 37, 37], rows: 2)
        var options = book.projects[0].options
        try options.setTemplate(grid, display: explicit ? screen.uuidString : nil)
        var expected = book
        try expected.setOptions(options, for: book.active)
        #expect(result.before == book)
        #expect(result.after == expected)
        #expect(result.boundDisplay == (explicit ? screen : nil))
    }

    @Test func explicitDisplayRequiresScreen() throws {
        let book = try ProjectBook(names: ["Studio", "Beta"])
        let data = try preview(hereCommand, project: book.active).proposalData()
        #expect(throws: ConfigurationProposal.Failure.invalid) {
            _ = try ConfigurationProposal.preview(
                data, in: book, revision: 7, only: book.active, currentDisplay: nil)
        }
    }
}
