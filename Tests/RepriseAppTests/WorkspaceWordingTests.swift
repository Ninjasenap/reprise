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
        for text in texts { #expect(!text.lowercased().contains("projekt"), "\(text)") }
        #expect(texts.contains("Byt arbetsyta") && texts.contains("Granska arbetsyta"))
        #expect(texts.contains("Välj arbetsyta") && texts.contains("Aktiv arbetsyta, kan inte väljas"))
        #expect(KransView.recallHintSpoken == "Tryck R för att granska arbetsytan")
    }

    /// The texts in the middle of the smallest ring get 100 points, and a text there may shrink to four fifths.
    @Test func theTextsInTheMiddleFitTheSmallestRing() {
        let room = KransView.hubWidth * RingGeometry.smallest / 0.8
        #expect(abs(room - 125.6) < 0.1)
        func width(_ text: String, size: CGFloat, weight: NSFont.Weight, tracking: CGFloat = 0) -> CGFloat {
            let plain = NSFont.systemFont(ofSize: size, weight: weight)
            let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
            return (text as NSString).size(withAttributes: [.font: font]).width + tracking * CGFloat(text.count)
        }
        for mode in modes {
            for isActive in [false, true] {
                let label = mode.hubLabel(isActive: isActive)
                #expect(width(label, size: 12, weight: .semibold, tracking: 1.2) <= room, "\(label)")
                let detail = mode.hubDetail(isActive: isActive, countLabel: "2 fönster")
                #expect(width(detail, size: 14, weight: .medium) <= room, "\(detail)")
            }
        }
        #expect(width("R · Granska arbetsyta", size: 12, weight: .medium) <= room)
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
        #expect(ResourcesEditor.documentPrompt == "Välj ett Word-dokument att länka till arbetsytan.")
        #expect(SettingsWorkspaceTab.resourcesButton == "Arbetsytans resurser…")
        #expect(SettingsWorkspaceTab.unconfirmedCatalogue
            == "Den sparade listan över arbetsytor kunde inte bekräftas. Starta om Reprise och försök igen.")
    }
}
