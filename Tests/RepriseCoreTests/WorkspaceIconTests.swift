import Foundation
import Testing
@testable import RepriseCore

struct WorkspaceIconTests {
    @Test(arguments: [
        ("Kommunikation", "bubble.left.and.bubble.right.fill"), ("Kundkommunikation", "bubble.left.and.bubble.right.fill"),
        ("KOMMUNIKATIONSPLAN", "bubble.left.and.bubble.right.fill"), ("Chat", "bubble.left.and.bubble.right.fill"),
        ("Möten", "person.2.fill"), ("Kundmöten", "person.2.fill"), ("Mejl", "envelope.fill"),
        ("Kod", "chevron.left.forwardslash.chevron.right"), ("Webbutveckling", "chevron.left.forwardslash.chevron.right"),
        ("Skriva", "pencil"), ("Analys", "chart.bar.fill"), ("Data och statistik", "chart.bar.fill"),
        ("Studio", "paintpalette.fill"), ("Foto", "camera.fill"), ("Fotoredigering", "camera.fill"),
        ("Videoredigering", "video.fill"), ("Musik", "music.note"), ("Ekonomi och budget", "banknote.fill"),
        ("Politik", "building.columns.fill"), ("Kommunen", "building.columns.fill"), ("Hem", "house.fill"),
        ("Familj", "house.fill"), ("Träning", "figure.run"), ("Hälsa", "heart.fill"), ("Planering", "calendar"),
        ("Research", "magnifyingglass"), ("Läsa", "book.fill"), ("Studier", "graduationcap.fill"), ("Resor", "airplane"),
        ("Shopping", "cart.fill"), ("Spel", "gamecontroller.fill"), ("Inställningar", "gearshape.fill"),
        ("Projekt", "folder.fill"), ("Arkiv", "archivebox.fill"), ("AI", "sparkles"), ("Servrar", "server.rack"),
        ("Nätverk", "network"), ("Mat", "fork.knife"), ("Anteckningar", "note.text"), ("Dagbok", "note.text")
    ]) func namesGiveTheirIcon(name: String, symbol: String) {
        #expect(WorkspaceIcon.automatic(for: name) == symbol)
        #expect(WorkspaceIcon.automatic(for: name.uppercased()) == symbol)
        #expect(WorkspaceIcon.automatic(for: name.decomposedStringWithCanonicalMapping) == symbol)
    }

    @Test(arguments: ["Start", "Atlas", "Smart", "Matematik", "Professor", "Paint", "Skiss", "", "  ", "123", "Arbetsyta 1"])
    func shortWordsDoNotMatchInsideOthers(name: String) {
        #expect(WorkspaceIcon.automatic(for: name) == nil)
    }

    @Test func theMostSpecificMatchWins() {
        // Telling words before general ones, wherever they are.
        #expect(WorkspaceIcon.automatic(for: "Projekt AI") == "sparkles")
        #expect(WorkspaceIcon.automatic(for: "Arkiv foto") == "camera.fill")
        // Whole words before parts, then the longest, then the first.
        #expect(WorkspaceIcon.automatic(for: "Musikstudion och kod") == "chevron.left.forwardslash.chevron.right")
        #expect(WorkspaceIcon.automatic(for: "Kod och planering") == "calendar")
        #expect(WorkspaceIcon.automatic(for: "Musik Resor") == "music.note")
        #expect(WorkspaceIcon.automatic(for: "Resor Musik") == "airplane")
    }

    @Test func everyAutomaticIconCanAlsoBeChosen() {
        let symbols = WorkspaceIcon.choices.map(\.symbol)
        #expect((40...60).contains(symbols.count) && Set(symbols).count == symbols.count)
        #expect(Set(WorkspaceIcon.choices.map(\.name)).count == symbols.count)
        #expect(Set(WorkspaceIcon.automaticSymbols).isSubset(of: symbols))
    }

    @Test func theUsersChoiceComesFirstAndTheStoredSymbolLast() throws {
        #expect(WorkspaceIcon.symbol(for: "Kod", chosen: "star.fill", stored: "bolt.fill") == "star.fill")
        #expect(WorkspaceIcon.symbol(for: "Kod", chosen: nil, stored: "bolt.fill").hasPrefix("chevron"))
        #expect(WorkspaceIcon.symbol(for: "Kod", chosen: "future.symbol", stored: "bolt.fill").hasPrefix("chevron"))
        #expect(WorkspaceIcon.symbol(for: "Atlas", chosen: nil, stored: "bolt.fill") == "bolt.fill")

        var book = try ProjectBook(names: ["Atlas", "Kod"])
        let id = book.projects[0].id
        #expect(book.projects[0].icon == book.projects[0].symbol)
        try book.rename(id, to: "Musik")
        #expect(book.projects[0].icon == "music.note")
        var options = book.projects[0].options
        options.icon = "airplane"
        try book.setOptions(options, for: id)
        try book.rename(id, to: "Foto")
        #expect(book.projects[0].icon == "airplane")
        options.icon = nil
        try book.setOptions(options, for: id)
        #expect(book.projects[0].icon == "camera.fill" && options == .empty)
        // Two workspaces can show the same one. The stored symbols stay unique.
        try book.rename(id, to: "Kod 2")
        #expect(book.projects[0].icon == book.projects[1].icon && book.projects[0].symbol != book.projects[1].symbol)
    }

    @Test func aSavedChoiceIsReadAndAnUnknownOneIsAutomaticButKept() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Older catalogues keep their exact bytes.
        let empty = String(decoding: try encoder.encode(ProjectOptions()), as: UTF8.self)
        #expect(!empty.contains("symbol"))
        var options = ProjectOptions()
        options.icon = "airplane"
        let saved = String(decoding: try encoder.encode(options), as: UTF8.self)
        #expect(try JSONDecoder().decode(ProjectOptions.self, from: Data(saved.utf8)).icon == "airplane")
        let later = saved.replacingOccurrences(of: "airplane", with: "future.symbol")
        let read = try JSONDecoder().decode(ProjectOptions.self, from: Data(later.utf8))
        try read.validate()
        let kept = String(decoding: try encoder.encode(read), as: UTF8.self)
        #expect(read.icon == nil && kept == later)
        options.icon = "not.in.the.grid"
        #expect(options.icon == nil && options == .empty)
    }
}
