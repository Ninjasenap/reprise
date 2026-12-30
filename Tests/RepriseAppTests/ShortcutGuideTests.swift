import Foundation
import Testing
@testable import RepriseApp

@Suite struct ShortcutGuideTests {
    private let names = [
        "Hyper + D", "Hyper + K", "Hyper + 1", "Hyper + 2", "Hyper + 3", "Hyper + Z", "Hyper + W",
        "Hyper + E", "Control + Command + K", "Hyper + 4", "Hyper + 6", "Hyper + P", "Hyper + F", "Hyper + G",
        "Hyper + B", "Hyper + Tab",
    ]
    private let ids = Array(UInt32(1)...16)
    private let gesture = "Håll Skift medan du drar ett fönster."
    private let inactiveHeading = "\n\nEj aktiva\n"

    private func compact(_ id: UInt32) -> String {
        id == 9 ? "⌃⌘K" : names[Int(id) - 1]
    }

    @Test func registryMatchesExpectedOrder() {
        #expect(HotKeys.bindings.map(\.id) == ids)
        #expect(ids.map { HotKeys.names[$0] } == names.map(Optional.some))
    }

    /// Sixteen parallel blocks together cover every one of the 65,536 combinations.
    @Test(arguments: 0..<16)
    func everyFailureCombination(block: Int) {
        let blockSize = (1 << ids.count) / 16
        let start = block * blockSize
        var mismatches: [Int] = []
        for mask in start..<(start + blockSize) {
            let failures = ids.filter { mask & (1 << Int($0 - 1)) != 0 }
            let failed = Set(failures)
            let guide = ShortcutGuide(failures: failures)
            let dial: String? = !failed.contains(9) ? "⌃⌘K" : !failed.contains(2) ? "Hyper + K" : nil
            let search: String? = !failed.contains(8) ? "Hyper + E" : !failed.contains(13) ? "Hyper + F" : nil
            let expectedUnavailable = failures.map { names[Int($0) - 1] }
            let help = guide.help(gesture: gesture).components(separatedBy: inactiveHeading)
            let inactive = expectedUnavailable.isEmpty ? [] : [expectedUnavailable.joined(separator: ", ")]
            let matches = guide.dial == dial
                && guide.search == search
                && guide.dialSuffix == (dial.map { "    " + $0 } ?? "")
                && guide.searchSuffix == (search.map { "    " + $0 } ?? "")
                && guide.unavailable == expectedUnavailable
                && help.dropFirst().elementsEqual(inactive)
                && !help[0].contains("Control + Command + K")
                && ids.allSatisfy { (help[0].range(of: compact($0), options: .literal) == nil) == failed.contains($0) }
                && ids.allSatisfy { guide.suffix($0) == (failed.contains($0) ? "" : "    " + compact($0)) }
            if !matches { mismatches.append(mask) }
        }
        if !mismatches.isEmpty {
            Issue.record("\(mismatches.count) failed combinations, first masks \(mismatches.prefix(5))")
        }
    }

    @Test func ignoresUnknownAndDuplicateFailures() {
        let guide = ShortcutGuide(failures: [13, 99, 2, 13, 0, 2, .max])
        #expect(guide.unavailable == ["Hyper + K", "Hyper + F"])
        #expect(guide.suffix(99) == "")
        #expect(guide.suffix(0) == "")
        #expect(ShortcutGuide(failures: [0, 99]).unavailable.isEmpty)
    }

    @Test func helpListsAllRegisteredShortcuts() {
        let help = ShortcutGuide(failures: []).help(gesture: gesture)
        for id in ids { #expect(help.contains(compact(id))) }
        #expect(help.contains("Visa Krans · ⌃⌘K eller Hyper + K"))
        #expect(help.contains("Sök arbetsyta · Hyper + E eller Hyper + F"))
        #expect(help.contains("Hyper + 4  Fyra kolumner"))
        #expect(help.contains("Hyper + 6  Sex zoner"))
        #expect(help.contains("⌃⌥⇧⌘"))
        #expect(help.contains(gesture))
        #expect(!help.contains("Ej aktiva"))
    }

    @Test func helpUsesTheRemainingAliases() {
        let help = ShortcutGuide(failures: [9, 8]).help(gesture: gesture)
        #expect(help.contains("Visa Krans · Hyper + K"))
        #expect(help.contains("Sök arbetsyta · Hyper + F"))
        #expect(help.hasSuffix(inactiveHeading + "Hyper + E, Control + Command + K"))
    }

    @Test func helpFallsBackToMenuWhenEverythingFails() {
        let guide = ShortcutGuide(failures: ids)
        let help = guide.help(gesture: gesture)
        #expect(guide.dial == nil)
        #expect(guide.search == nil)
        #expect(help.contains("menyraden"))
        for item in ["Visa Krans", "Sök arbetsyta", "Layout", "Koppla eller lossa fönster", "Fönster här", "Ångra placering"] {
            #expect(help.contains(item))
        }
        #expect(help.hasSuffix(inactiveHeading + names.joined(separator: ", ")))
    }

    @Test func previousWorkspaceRouteRemainsWhenItsShortcutFails() {
        let route = "Tillbaka till föregående arbetsyta"
        let registered = ShortcutGuide(failures: []).help(gesture: gesture)
        #expect(registered.contains(route + "    Hyper + B\n"))
        let failed = ShortcutGuide(failures: [15]).help(gesture: gesture)
        #expect(failed.contains(route + "\n"))
        #expect(failed.hasSuffix(inactiveHeading + "Hyper + B"))
        let allFailed = ShortcutGuide(failures: ids).help(gesture: gesture)
        #expect(allFailed.contains(route + "\n"))
    }

    @Test func windowCycleRouteRemainsWhenItsShortcutFails() {
        let route = "Växla mellan fönster"
        let registered = ShortcutGuide(failures: []).help(gesture: gesture)
        #expect(registered.contains(route + "    Hyper + Tab\n"))
        let failed = ShortcutGuide(failures: [16]).help(gesture: gesture)
        #expect(failed.contains(route + "\n"))
        #expect(failed.hasSuffix(inactiveHeading + "Hyper + Tab"))
        let allFailed = ShortcutGuide(failures: ids).help(gesture: gesture)
        #expect(allFailed.contains(route + "\n"))
    }

    @Test func zonePickerRouteRemainsWhenItsShortcutFails() {
        // The menu is named Placera fönster, see `LayoutMenu`.
        let route = "Placera fönster → Välj zon…"
        let hint = "Välj zon med siffror eller piltangenter. Retur placerar fönstret."
        let registered = ShortcutGuide(failures: []).help(gesture: gesture)
        #expect(registered.contains(route + "    Hyper + G\n"))
        let failed = ShortcutGuide(failures: [14]).help(gesture: gesture)
        #expect(failed.contains(route + "\n"))
        #expect(failed.hasSuffix(inactiveHeading + "Hyper + G"))
        let allFailed = ShortcutGuide(failures: ids).help(gesture: gesture)
        #expect(allFailed.contains(route + "\n"))
        for help in [registered, failed, allFailed] { #expect(help.contains(hint)) }
    }

    @Test func searchAndScopeGuidanceRemainAvailableWithoutKeys() {
        for failures in [[], [9, 8], ids] {
            let help = ShortcutGuide(failures: failures).help(gesture: gesture)
            #expect(help.contains("Studio 26/37/37 · Bara den här gången"))
            #expect(help.contains("Spara layout här 26/37/37"))
            #expect(help.contains("Spara mall 26/37/37 som Skrivrum"))
            #expect(help.contains("arbetsytans standard"))
            #expect(help.contains(gesture))
        }
    }

    /// Links are saved, and a window can belong to several workspaces. See `docs/restore-links.md`.
    @Test func linkGuidanceDescribesSavedLinksAndWhatASwitchHides() {
        for failures in [[], [9, 8], ids] {
            let help = ShortcutGuide(failures: failures).help(gesture: gesture)
            let section = help.components(separatedBy: "\n\n").first { $0.hasPrefix("Vid byte") }
            #expect(section == """
            Vid byte visas fönster som är kopplade till arbetsytan och fönster som är fästa. \
            Fönster som bara hör till andra arbetsytor döljs. \
            När Koppla fönster automatiskt är på döljs också fönster som inte är kopplade. \
            Okopplade fönster i Finder och andra delar av macOS ligger kvar.
            Reprise sparar vilka arbetsytor en app hör till, och det finns kvar när Reprise startas om. \
            Appar som inte kan sparas är kopplade tills Reprise avslutas. Fästa fönster sparas inte.
            """)
            // The earlier text said that every link ends with Reprise and that every linked window is hidden.
            #expect(!help.contains("Kopplingarna gäller tills Reprise avslutas"))
            #expect(!help.contains("Vid byte döljs kopplade fönster som inte är fästa"))
            // Finder is never hidden as an app, so its unlinked windows stay in view.
            #expect(!help.contains("döljs också fönster som inte är kopplade.\n"))
        }
    }
}
