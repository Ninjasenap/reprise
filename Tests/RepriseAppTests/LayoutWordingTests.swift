import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// A saved layout has one name in what the user reads: "layout". "Mall" is left only as a word in a typed command.
@MainActor
struct LayoutWordingTests {
    /// Every Swift file of the app, with its lines that are not comments.
    private func sourceLines() throws -> [(file: String, number: Int, code: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        var found: [(String, Int, String)] = []
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = String(line).trimmingCharacters(in: .whitespaces)
                if !code.hasPrefix("//") { found.append((file.lastPathComponent, number + 1, code)) }
            }
        }
        #expect(found.count > 1000)
        return found
    }

    /// The command "Spara mall 26/37/37 som Skrivrum" still works and is still shown as an example of what to
    /// type. No other text says "mall".
    @Test func onlyATypedCommandSaysMall() throws {
        let word = try NSRegularExpression(pattern: #"\bmall"#, options: .caseInsensitive)
        var files: Set<String> = []
        for line in try sourceLines() {
            guard word.firstMatch(in: line.code, range: NSRange(line.code.startIndex..., in: line.code)) != nil
            else { continue }
            let typed = line.code.contains("Spara mall 26/37/37 som Skrivrum") || line.code.contains(#"next("mall""#)
            #expect(typed, "\(line.file):\(line.number) \(line.code)")
            files.insert(line.file)
        }
        // The grammar, the example in the schema, the help, the hint in the review and the offline tool.
        #expect(files == ["LayoutCommand.swift", "ConfigurationSchema.swift", "ShortcutGuide.swift", "Dialogs.swift",
                          "OfflineTools.swift"])
        #expect(LayoutCommand.request("Spara mall 26/37/37 som Skrivrum")?.saveOnly == true)
    }

    @Test func noTextSaysRutnat() throws {
        for line in try sourceLines() {
            #expect(!line.code.lowercased().contains("rutnät"), "\(line.file):\(line.number) \(line.code)")
        }
    }

    @Test func theEditorAndTheReviewSayLayout() throws {
        _ = NSApplication.shared
        let book = try ProjectBook(names: ["Studio", "Other"])
        let template = try ZoneTemplate(name: "Plan", widths: [26, 37, 37], rows: 2)
        let old = try ZoneTemplate(name: "PLAN", widths: [40, 60], rows: 1)
        let area = CGSize(width: 5120, height: 1415)
        let new = AppDelegate.savedTemplateAlert(template, project: book.projects[0], replaced: nil, area: area)
        let replacing = AppDelegate.savedTemplateAlert(template, project: book.projects[0], replaced: old, area: area)
        #expect(new.messageText == "Spara layouten \"Plan\" i listan?")
        #expect(replacing.messageText == "Ersätt den sparade layouten \"Plan\" i listan?")
        #expect(new.informativeText.contains("Ny layout  \"Plan\""))
        #expect(replacing.informativeText.contains("Sparad layout  \"PLAN\""))
        for alert in [new, replacing] {
            #expect(!alert.window.isVisible)
            for text in [alert.messageText, alert.informativeText] + alert.buttons.map(\.title) {
                #expect(!text.lowercased().contains("mall"), "\(text)")
            }
        }
    }
}
