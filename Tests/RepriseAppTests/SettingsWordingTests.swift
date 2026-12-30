import Foundation
import RepriseCore
@testable import RepriseMac
import Testing
@testable import RepriseApp

/// The words of the settings panes: one name for one thing, and a reason wherever a control is turned off.
@MainActor
struct SettingsWordingTests {
    @Test func theTwoContrastSwitchesHaveDifferentNames() {
        // The one above the preview changes only the picture. The other one belongs to the active workspace.
        #expect(ThemeSettingsView.previewContrastLabel == "Förhandsvisa hög kontrast")
        #expect(ThemeSettingsView.previewContrastLabel != "Hög kontrast")
        #expect(ThemeSettingsView.previewContrastHelp
            == "Ändrar bara bilden här. Hög kontrast i Krans väljer du för varje arbetsyta, längst ned på fliken.")
    }

    @Test func theAdviceOnReducedMotionFollowsTheStatus() {
        for destination in [AnimationSettingsDestination.accessibilityMotion, .accessibilityDisplay] {
            let on = AnimationSettingsView.reduceMotionNote(on: true, path: destination.path)
            let off = AnimationSettingsView.reduceMotionNote(on: false, path: destination.path)
            #expect(on.hasPrefix("”Minska rörelse” är på, "))
            #expect(!on.contains("Slå på"))
            #expect(off.hasPrefix("Slå på ”Minska rörelse” under \(destination.path) "))
            for text in [on, off] {
                #expect(text.contains(destination.path))
                #expect(text.hasSuffix("Reprise kan bara läsa av inställningen."))
            }
        }
    }

    @Test func aFullListSaysWhyNothingCanBeCreated() {
        #expect(SettingsProjects.maximum == 12)
        #expect(SettingsProjects.fullNote
            == "Du har 12 av 12 arbetsytor, och fler får inte plats. Ta bort en för att kunna skapa en ny.")
    }

    /// The interface says "arbetsyta". The Edge window that belongs to one workspace was the last to say "projekt".
    @Test func theWorkspacesOwnEdgeWindowIsNotCalledAProject() {
        var texts = LinkRefusalCode.allCases.map(\.text) + LeftoverCode.allCases.map(\.text)
        texts += RestoreCode.allCases.map(\.text) + NoteGap.allCases.map(\.text)
        texts += [LinkRefusal.pinned, .reserved, .unsupported, .location, .ended, .signature].map(\.text)
        texts += [AgentProblem.protectedBrowser.rawValue]
        let browser: [ProjectBrowser.Failure] = [.changed, .window, .permission, .identity, .policy, .profile,
                                                 .absent, .locked, .launch, .uncertain]
        texts += browser.map(\.rawValue)
        texts += [BrowserDelivery.Failure.denied, .busy, .uncertain].map(\.rawValue)
        for text in texts { #expect(!text.lowercased().contains("projekt"), "\(text)") }

        #expect(LinkRefusalCode.projectBrowser.text == "Arbetsytans eget Edge-fönster")
        #expect(NoteGap.projectBrowser.text == "Arbetsytans eget Edge-fönster, sparas aldrig")
        #expect(LinkRefusal.reserved.text.hasPrefix("Arbetsytans eget Edge-fönster kopplas på nytt"))
        #expect(AgentProblem.protectedBrowser.rawValue.hasPrefix("En arbetsytas eget Edge-fönster kan inte ingå."))
        #expect(ProjectBrowser.Failure.absent.rawValue == "Arbetsytans Edge-profil finns inte på den här datorn.")
        #expect(BrowserDelivery.Failure.busy.rawValue == "Reprise arbetar redan med arbetsytans Edge-fönster.")
    }

    /// The rule for a layout's name is told without the stored size. That size stops only a name of composed emoji.
    /// Only Claude has been tried, and undo of a general switch takes back the switch alone. The texts say so.
    @Test func theAssistantTextsClaimNoMoreThanIsTrue() {
        #expect(AppDelegate.assistantSummary
            == "En AI på den här datorn kan byta arbetsyta, koppla appar och ändra inställningar. "
            + "Hittills är det bara provat med Claude.")
        let limits = AppDelegate.assistantLimits
        #expect(limits.contains("Hittills är det bara provat med Claude. ChatGPT och Gemini är inte provade."))
        #expect(!limits.contains("till exempel Claude, ChatGPT eller Gemini"))
        #expect(limits.contains("går reglaget tillbaka, men inte det som hann hända medan det var ändrat."))
        for name in ["Koppla fönster automatiskt", "Koppla loss fönster som minimeras", "Öppna kopplade appar vid byte"] {
            #expect(limits.contains(name), "\(name)")
        }
    }

    @Test func theRuleForALayoutNameIsInPlainWords() throws {
        let rule = ZoneEditor.Draft.nameRule
        #expect(rule == "Ange ett synligt namn på högst 32 tecken. Ett namn med många emojier kan behöva vara kortare.")
        for word in ["byte", "UTF"] { #expect(!rule.contains(word)) }

        func accepted(_ name: String) -> Bool { (try? ZoneTemplate(name: name, widths: [50, 50], rows: 1)) != nil }
        #expect(accepted(String(repeating: "å", count: 32)))
        #expect(accepted(String(repeating: "🙂", count: 32)))
        #expect(!accepted(String(repeating: "å", count: 33)))
        let composed = String(repeating: "👨‍👩‍👧‍👦", count: 32)
        #expect(composed.count == 32 && !accepted(composed))
    }

    /// The settings entry is called "Arbetsytans resurser…", and texts that point to it use its name.
    @Test func theResourcesAreNamedAsInTheSettings() {
        #expect(ResourcesEditor.title == "Arbetsytans resurser")
    }
}
