import AppKit
import RepriseCore
import RepriseMac

/// Reviews and applies a template once, without changing any settings.
@MainActor
enum QuickArrangement {
    struct Context: Equatable {
        let project: UUID
        let visit: UUID
        let revision: Int64
        let manual: UInt64
        let display: ConfigurationDisplay
    }

    /// Returns nil if the user cancels. Stale state throws and is never retried.
    static func run(_ template: ZoneTemplate, expected: Context,
                    read: () throws -> Context,
                    checkStore: () throws -> Void,
                    approve: () -> Bool,
                    arrange: () throws -> String) throws -> String? {
        func validate() throws {
            try checkStore()
            let current = try read()
            guard current == expected,
                  expected.display.matches([current.display]),
                  template.frames(in: expected.display.area).count == template.widths.count * template.rows
            else { throw Desktop.Problem.changed }
        }

        try validate()
        guard approve() else { return nil }
        // The alert runs a nested event loop, so anything may have changed.
        try validate()
        return try arrange()
    }

    static func alert(_ template: ZoneTemplate, project: ProjectBook.Project,
                      display: ConfigurationDisplay) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Ordna fönstren en gång?"
        alert.informativeText = [
            "Arbetsyta  \(ConfigurationReview.quotedName(project.name))",
            "Skärm  \(ConfigurationReview.quotedName(display.name))",
            "Layout  \(AppDelegate.layoutDetails(template))",
            "\n\(ZoneOrder(template: template).guidance)",
            "\nBara synliga fönster som är kopplade till arbetsytan och inte är fästa flyttas. "
                + "Inga appar öppnas och inga inställningar ändras.",
            "\nVälj Ångra placering i menyn för att återställa fönstren."
        ].joined(separator: "\n")
        return AppDelegate.finishLayoutAlert(alert, template: template, area: display.area.size,
                                             replacing: false, title: "Ordna en gång")
    }
}

extension AppDelegate {
    /// Capture the project and screen at search entry. A modal review never retargets the command.
    func oneTimeLayout(on screen: NSScreen) -> (ZoneTemplate) -> Void {
        let project = desktop.active
        let dragAtStart = drag.dragGeneration
        let expected = ConfigurationDisplay.capture(screen, generation: displayGeneration).map {
            QuickArrangement.Context(project: project.id, visit: desktop.visit, revision: desktop.revision,
                                     manual: desktop.manualGeneration, display: $0)
        }
        return { [weak self] template in
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform {
                    guard let expected else { throw Desktop.Problem.displayChanged }
                    try self.reviewOneTimeLayout(template, project: project, expected: expected,
                                                 dragAtStart: dragAtStart)
                }
            }
        }
    }

    private func reviewOneTimeLayout(_ template: ZoneTemplate, project: ProjectBook.Project,
                                     expected: QuickArrangement.Context, dragAtStart: UInt64) throws {
        var input: PlacementInput?
        let result = try QuickArrangement.run(template, expected: expected, read: {
            guard !opening, !modal, !palette.visible, !dial.visible, drag.dragGeneration == dragAtStart,
                  NSEvent.pressedMouseButtons & 1 == 0 else { throw Desktop.Problem.changed }
            guard ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
            try expected.display.verify(generation: displayGeneration)
            return .init(project: desktop.active.id, visit: desktop.visit, revision: desktop.revision,
                         manual: desktop.manualGeneration, display: expected.display)
        }, checkStore: {
            try desktop.confirmCatalogue()
        }, approve: {
            let alert = QuickArrangement.alert(template, project: project, display: expected.display)
            guard withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true else { return false }
            input = .capture()
            return true
        }, arrange: {
            guard let input, input.unchanged else { throw Desktop.Problem.changed }
            let display = try expected.display.verifiedScreen(generation: displayGeneration)
            return try desktop.arrange(on: display, template: template, input: input)
        })
        if let result { inform(result) }
    }
}
