import Foundation
import RepriseCore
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
}
