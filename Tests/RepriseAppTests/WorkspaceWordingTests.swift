import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// The user's word for a sector of the dial is "arbetsyta", in the dial as in the settings. "Projekt" is only a name
/// in the code.
@MainActor
struct WorkspaceWordingTests {
    private let modes: [DialMode] = [.switchProject, .moveWindow, .recallProject]

    @Test func theDialNeverSaysProject() throws {
        var texts: [String] = []
        for mode in modes {
            texts.append(mode.actionName)
            for isActive in [false, true] {
                texts += [mode.hubLabel(isActive: isActive),
                          mode.hubDetail(isActive: isActive, countLabel: "2 fönster"),
                          mode.sectorLabel(name: "Alfa", isActive: isActive),
                          mode.announcement(name: "Alfa", isActive: isActive, countLabel: "2 fönster")]
                for isHot in [false, true] {
                    texts.append(mode.sectorValue(isActive: isActive, isHot: isHot, countLabel: "2 fönster"))
                }
            }
        }
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        let items = book.projects.map { DialItem(project: $0, windows: [DialWindow(app: "Editor")]) }
        var state = Krans(ids: items.map(\.id), active: book.active, diameter: 392, opening: .zero, windows: [1, 1])
        state.step(backwards: false)
        let hint = KransView(items: items, active: book.active, state: state, allowsRecall: true,
                             select: { _ in }, changePage: {}, cancel: {}).recallHint
        texts.append(try #require(hint))
        texts.append(KransView.recallHintSpoken)
        // What VoiceOver reads when the dial opens, and why an app cannot be dragged.
        for mode in modes {
            texts += [mode.opening(active: "Alfa", offersReview: false), mode.opening(active: "Alfa", offersReview: true)]
        }
        texts += [DialRefusal.pinned.text, DialRefusal.project.text]
        for text in texts { #expect(!text.lowercased().contains("projekt"), "\(text)") }
        #expect(DialMode.switchProject.opening(active: "Alfa", offersReview: true)
            == "Byt arbetsyta. Aktiv arbetsyta, Alfa. Tryck R för att granska markerad arbetsyta.")
        #expect(DialMode.moveWindow.opening(active: "Alfa", offersReview: false) == "Flytta fönster. Aktiv arbetsyta, Alfa.")
        #expect(DialRefusal.project.text == "Arbetsytans eget Edge-fönster kan inte flyttas.")
        #expect(texts.contains("Byt arbetsyta") && texts.contains("Granska arbetsyta"))
        #expect(texts.contains("Välj arbetsyta") && texts.contains("Aktiv arbetsyta, kan inte väljas"))
        #expect(KransView.recallHintSpoken == "Tryck R för att granska arbetsytan")
    }

    /// The files behind the dial, search, the review and the notice hold no text with "projekt" for the user to read.
    /// Comments and names in the code may say it.
    @Test func theDialSearchAndReviewHoldNoProjectText() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/RepriseApp")
        let literal = try NSRegularExpression(pattern: #""[^"]*projekt[^"]*""#, options: .caseInsensitive)
        for name in ["DialViews", "DialRowView", "DialApps", "DialController", "ProjectPalette", "ProjectActions",
                     "RecallReview", "StatusNotice"] {
            let text = try String(contentsOf: sources.appendingPathComponent(name + ".swift"), encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = String(line).trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                let found = literal.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil
                #expect(!found, "\(name).swift:\(number + 1) \(code)")
            }
        }
    }

    /// No text in the app says "projekt" for a workspace. Three places keep the word, and none of them is read as a
    /// text: a typed phrase that still finds a workspace, the words that pick an icon from a workspace's name, and
    /// the list of word parts where a long name may be broken.
    @Test func onlyTypedAndMatchedWordsSayProject() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
        let literal = try NSRegularExpression(pattern: #""[^"]*projekt[^"]*""#, options: .caseInsensitive)
        let kept = ["LocalRecall.swift": #"let prefixes = ["", "projekt ", phrase, phrase + "projekt "]"#,
                    "WorkspaceIcon.swift": #"words("projekt project projects")"#,
                    "DialText.swift": #""text", "projekt", "arbets","#]
        var found: [String: Int] = [:]
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let code = String(line).trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//"),
                      literal.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil else { continue }
                let name = file.lastPathComponent
                #expect(kept[name].map(code.contains) == true, "\(name):\(number + 1) \(code)")
                found[name, default: 0] += 1
            }
        }
        #expect(found == ["LocalRecall.swift": 1, "WorkspaceIcon.swift": 1, "DialText.swift": 1])
        // What a refused command says. That the typed phrase still works is tested with the search.
        #expect(Desktop.Problem.restart.rawValue.hasPrefix("Listan över arbetsytor har ändrats."))
        #expect(Desktop.Problem.protectedProfile.rawValue == "En arbetsytas eget Edge-fönster hör bara till den arbetsytan.")
    }

    @Test func theThemeEditorNamesTheActiveWorkspace() {
        #expect(ThemeRole.active.label == "Aktiv arbetsyta")
        #expect(ThemeIssue.activeSurface.message
            == "Aktiv arbetsyta behöver skilja sig tydligare i ljushet från sektorerna.")
        #expect(ThemeIssue.activeCandidate.message
            == "Aktiv arbetsyta och markerat val behöver skilja sig tydligare i ljushet.")
        for role in ThemeRole.allCases { #expect(!role.label.lowercased().contains("projekt")) }
        let issues: [ThemeIssue] = [.name, .duplicateName, .textContrast, .secondaryContrast, .outlineContrast,
                                    .activeSurface, .candidateSurface, .activeCandidate]
        for issue in issues { #expect(!issue.message.lowercased().contains("projekt")) }
        #expect(ThemeSettingsView.previewCaption.hasPrefix("Aktiv arbetsyta "))
    }

    @Test func theResourcesBelongToTheWorkspace() {
        #expect(ResourcesEditor.title == "Arbetsytans resurser")
        #expect(ResourceTexts.check == "Kontrollera arbetsytans resurser")
        #expect(ResourceTexts.unconfirmedPath
            == "Word-fönstret kopplades. Kontrollera sökvägen under Arbetsytans resurser i inställningarna.")
        #expect(ResourcesEditor.documentPrompt == "Välj ett Word-dokument att länka till arbetsytan.")
        #expect(SettingsWorkspaceTab.resourcesButton == "Arbetsytans resurser…")
        #expect(SettingsWorkspaceTab.unconfirmedCatalogue
            == "Den sparade listan över arbetsytor kunde inte bekräftas. Starta om Reprise och försök igen.")
    }
}
