import AppKit
import RepriseMac

extension AppDelegate {
    /// Capture one approved target. Previewing a zone never reads another window.
    func showZonePicker(for target: Desktop.ZoneSelection, input: PlacementInput) throws {
        guard !opening, !modal, !dial.visible, !palette.visible, !zonePicker.active else {
            throw Desktop.Problem.changed
        }
        drag.cancel()
        notice.hide()
        let display = target.display
        let labels = Self.zoneLabels(for: target.template)
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self, let desktop = self.desktop else { return false }
            return !self.opening && !self.modal && !self.dial.visible && !self.palette.visible
                && target.matches(visit: desktop.visit, revision: desktop.revision, generation: self.displayGeneration)
                && desktop.active.id == target.project && input.unchanged
        }
        guard valid(), NSScreen.screens.contains(where: { $0 === display }),
              display.visibleFrame == target.area, desktop.allowed(target.window),
              target.window.stillFocused(), try target.window.frame() == target.frame,
              valid() else { throw Desktop.Problem.changed }

        let shown = zonePicker.show(template: target.template, area: target.area,
                                    display: display.localizedName, labels: labels, valid: valid) { [weak self] index in
            guard let self else { return }
            self.quietFocus()
            defer { self.quietFocus() }
            // Panels are closed. The original handle must still have focus.
            let destination = "Zon \(index + 1) · " + labels[index] + " · " + display.localizedName
            do {
                guard valid(), !self.zonePicker.active else { throw Desktop.Problem.changed }
                try self.desktop.confirmCatalogue()
                let note = try self.desktop.place(target, zone: index, generation: self.displayGeneration, input: input)
                self.inform("Placerat · " + destination + (note.map { "\n" + $0 } ?? ""), note == nil ? .done : .neutral)
            } catch let misfit as ZoneMisfit {
                self.inform(misfit.text, .warning)
            } catch {
                let reason = (error as? Desktop.Problem)?.rawValue ?? "Kontrollera fönstret."
                self.inform("Placeringen kunde inte bekräftas · " + destination + "\n" + reason, .failure)
            }
        }
        if !shown { inform("Kunde inte visa zonerna. Välj en zon direkt i menyn Placera fönster.", .failure) }
    }
}
