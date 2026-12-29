import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

struct DisplayGuidanceTests {
    private func prompt(_ book: ProjectBook, singleProject: Bool) throws -> String {
        singleProject
            ? try ConfigurationReview.activePrompt(book, revision: 7)
            : try ConfigurationReview.prompt(book, revision: 7)
    }

    private func examples(in prompt: String) throws -> [[String: String]] {
        try prompt.components(separatedBy: "\n")
            .filter { $0.hasPrefix(#"{"op":"#) }
            .map { try JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
    }

    @Test(arguments: [false, true])
    func schemaDescribesTheAliasWithoutAnAllowlist(singleProject: Bool) throws {
        let data = try ConfigurationSchema.encoded(singleProject: singleProject)
        let document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = try #require(document["settings"] as? [[String: Any]])
        let display = try #require(settings.first { $0["field"] as? String == "display" })
        #expect(display["minCharacters"] as? Int == "current".count)
        #expect(display["maxCharacters"] as? Int == 36)
        #expect(display["maxUTF8Bytes"] as? Int == 36)
        #expect(display["allowedValues"] == nil)

        let format = try #require(display["displayFormat"] as? [String: Any])
        #expect(format["alias"] as? String == "current")
        #expect(format["aliasCaseSensitive"] as? Bool == true)
        #expect(format["whenOmitted"] as? String == "projectWide")
        #expect(format["alternative"] as? String == "UUID")
        #expect(display["defaultValue"] == nil)
        #expect(settings.filter { $0["displayFormat"] != nil }.count == 1)

        let operations = try #require(document["operations"] as? [[String: Any]])
        let targets = operations.filter { ($0["optional"] as? [String])?.contains("display") == true }
        #expect(Set(targets.compactMap { $0["op"] as? String }) == ["zones", "clearZones"])
    }

    @Test(arguments: [false, true])
    func promptExamplesUseTheAliasOnlyAsADisplay(singleProject: Bool) throws {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        let screen = UUID()
        var options = ProjectOptions.empty
        try options.setTemplate(.preset(.halves), display: screen.uuidString)
        try book.setOptions(options, for: book.active)
        let changes = try examples(in: prompt(book, singleProject: singleProject))
        #expect(changes.allSatisfy(ConfigurationSchema.acceptsFields))

        let current = changes.filter { $0["display"] == "current" }
        #expect(Set(current.compactMap { $0["op"] }) == ["zones", "clearZones"])
        #expect(current.contains { $0["op"] == "zones" && $0["widths"] == "26/37/37" })
        #expect(changes.allSatisfy { change in
            change.allSatisfy { $0.value != "current" || $0.key == "display" }
        })

        // Each exported example must work after substituting just the project ID.
        for change in current {
            let example = change.mapValues { $0 == "<id>" ? book.active.uuidString : $0 }
            let data = try JSONSerialization.data(withJSONObject: [
                "version": ConfigurationSchema.version, "revision": 7, "changes": [example]
            ])
            let plan = singleProject
                ? try ConfigurationProposal.preview(data, in: book, revision: 7, only: book.active, currentDisplay: screen)
                : try ConfigurationProposal.preview(data, in: book, revision: 7, currentDisplay: screen)
            #expect(plan.boundDisplay == screen)
            let active = try #require(plan.after.projects.first { $0.id == book.active })
            let widths = active.options.byDisplay[screen.uuidString]?.widths
            #expect(widths == (example["op"] == "zones" ? [26, 37, 37] : nil))
        }

        // Project-wide and explicit UUID forms remain documented.
        for operation in ["zones", "clearZones"] {
            #expect(changes.contains { $0["op"] == operation && $0["display"] == nil })
            #expect(changes.contains { $0["op"] == operation && $0["display"] == "<skärmens UUID>" })
        }
    }

    @Test(arguments: [false, true])
    func promptExplainsCaptureReviewAndExactSpelling(singleProject: Bool) throws {
        let text = try prompt(ProjectBook(names: ["Alpha"]), singleProject: singleProject)
        #expect(text.contains("när jag öppnar Reprises inställningar för att granska förslaget"))
        #expect(text.contains("vilken skärm det gäller i förhandsvisningen"))
        #expect(text.contains("kontrollerar skärmen igen innan ändringen sparas"))
        #expect(text.contains("Skriv current exakt så, med små bokstäver"))
        #expect(text.contains("Då behövs inget UUID"))
        #expect(text.contains("Utan display ändrar du arbetsytans standardrutnät"))
        #expect(text.contains("Gissa aldrig"))
    }

    @Test(arguments: [false, true])
    func displayOverrideNeverLeaksIntoThePrompt(singleProject: Bool) throws {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        let screen = UUID().uuidString
        var options = ProjectOptions.empty
        try options.setTemplate(ZoneTemplate(name: "Hidden", widths: [23, 77], rows: 1), display: screen)
        try book.setOptions(options, for: book.active)
        let text = try prompt(book, singleProject: singleProject)
        let schema = try ConfigurationSchema.encoded(singleProject: singleProject)
        #expect(text.contains(String(decoding: schema, as: UTF8.self)))
        #expect(!text.localizedCaseInsensitiveContains(screen))
        #expect(!text.contains("Hidden"))
        #expect(!text.contains("23/77"))

        // Changing private values at fixed counts must leave the entire export byte-identical.
        var changed = ProjectOptions.empty
        let other = try ZoneTemplate(name: "Replacement", widths: [43, 57], rows: 2)
        try changed.setTemplate(other, display: UUID().uuidString)
        try book.setOptions(changed, for: book.active)
        let replacement = try prompt(book, singleProject: singleProject)
        #expect(Data(text.utf8) == Data(replacement.utf8))
    }
}
