import Foundation
import RepriseCore
import Testing

struct SavedTemplatePreviewTests {
    private let project = UUID(uuidString: "FFEEDDCC-BBAA-9988-7766-554433221100")!
    private let proposal = #"{"changes":[{"id":"FFEEDDCC-BBAA-9988-7766-554433221100","name":"Planering","op":"saveTemplate","rows":"2","widths":"26/37/37"}],"revision":9,"version":1}"#
    private var envelope: String {
        #"{"approvalRequired":true,"proposal":"# + proposal
            + #","status":"preview","version":1,"zones":[{"height":720,"index":1,"width":1331,"x":0,"y":0},"#
            + #"{"height":720,"index":2,"width":1895,"x":1331,"y":0},{"height":720,"index":3,"width":1894,"x":3226,"y":0},"#
            + #"{"height":720,"index":4,"width":1331,"x":0,"y":720},{"height":720,"index":5,"width":1895,"x":1331,"y":720},"#
            + #"{"height":720,"index":6,"width":1894,"x":3226,"y":720}]}"#
    }

    private func extract(_ text: String, id: UUID? = nil, revision: Int64 = 9, width: CGFloat = 5120) -> Data? {
        LayoutPreview.proposal(from: Data(text.utf8), project: id ?? project,
                               revision: revision, width: width, height: 1440)
    }

    @Test func commandAndDirectPreviewProduceTheSameExactBytes() throws {
        let input = try JSONSerialization.data(withJSONObject: [
            "version": 1, "project": project.uuidString, "revision": 9,
            "width": 5120, "height": 1440, "command": "Spara mall 26/37/37 i två rader som Planering"
        ])
        let request = try #require(LayoutPreviewRequest(input))
        let command = try #require(LayoutPreview(request))
        let grid = try ZoneTemplate(name: "Planering", widths: [26, 37, 37], rows: 2)
        let direct = try #require(LayoutPreview(project: project, revision: 9, template: grid,
                                                width: 5120, height: 1440, saveOnly: true))
        #expect(try command.encoded() == Data(envelope.utf8))
        #expect(try direct.encoded() == Data(envelope.utf8))
        #expect(try command.proposalData() == Data(proposal.utf8))
        #expect(extract(envelope + "\n") == Data(proposal.utf8))
        #expect(LayoutPreview(project: project, revision: 9, template: grid, width: 5120,
                              height: 1440, currentDisplay: true, saveOnly: true) == nil)
    }

    @Test func importedProposalReplacesOnlyTheSavedEntry() throws {
        var book = try ProjectBook(names: ["Studio", "Other"])
        let screen = UUID()
        let existing = try ZoneTemplate(name: "PLANERING", widths: [55, 45], rows: 1)
        var options = ProjectOptions.empty
        try options.setTemplate(existing)
        try options.setTemplate(existing, display: screen.uuidString)
        try book.setOptions(options, for: book.active)
        let text = envelope.replacingOccurrences(of: project.uuidString, with: book.active.uuidString)
        let data = try #require(extract(text, id: book.active))
        let plan = try ConfigurationProposal.preview(data, in: book, revision: 9, only: book.active,
                                                     currentDisplay: screen)
        var expected = book
        options.saved = [try ZoneTemplate(name: "Planering", widths: [26, 37, 37], rows: 2)]
        try expected.setOptions(options, for: expected.active)
        #expect(plan.after == expected)
        #expect(plan.boundDisplay == nil)
    }

    @Test func refusesAnyDisplayFieldAndAlteredBytes() {
        for value in [#""current""#, #""CURRENT""#, "\"\(UUID().uuidString)\"", "null", "false"] {
            let text = envelope.replacingOccurrences(of: #""id":"#, with: "\"display\":\(value),\"id\":")
            #expect(extract(text) == nil)
        }
        let mutations = [
            ("saveTemplate", "forgetTemplate"), ("saveTemplate", "savetemplate"),
            (#""op":"saveTemplate""#, #""op":"saveTemplate","op":"zones""#),
            (#""approvalRequired":true"#, #""approvalRequired":false"#),
            (#""rows":"2""#, #""rows":"02""#), ("26/37/37", "26,37,37"),
            (#""width":1895"#, #""width":1894"#), (#""op":"#, #""saveOnly":true,"op":"#)
        ]
        for (old, new) in mutations {
            #expect(extract(envelope.replacingOccurrences(of: old, with: new)) == nil)
        }
        #expect(extract(envelope, revision: 10) == nil)
        #expect(extract(envelope, id: UUID()) == nil)
        #expect(extract(envelope, width: 5119) == nil)
    }
}
