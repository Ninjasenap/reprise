import AppKit
import RepriseCore

/// One possible reading of an ambiguous recall, described without window titles or resource data.
struct RecallChoice: Equatable {
    let plan: LocalRecall
    let title: String

    /// Keeps the given order, drops duplicates and ignores plans whose project is no longer in the book.
    static func choices(_ plans: [LocalRecall], in book: ProjectBook) -> [RecallChoice] {
        var choices: [Self] = []
        for plan in plans where !choices.contains(where: { $0.plan == plan }) {
            guard let index = book.projects.firstIndex(where: { $0.id == plan.target }) else { continue }
            let project = book.projects[index]
            let layout = plan.template.map {
                RecallPlacement(project: project, display: nil, explicit: $0).summary
            } ?? "Utan vald layout"
            choices.append(Self(plan: plan, title: "”\(project.name)” · \(layout)"))
        }
        return choices
    }
}

/// Keeps approval unavailable until a real choice has been selected.
@MainActor
final class RecallApproval: NSObject {
    private let button: NSButton

    init(button: NSButton) {
        self.button = button
        super.init()
        update(isReady: false)
    }

    @objc func selectionChanged(_ sender: NSPopUpButton) {
        update(isReady: (sender.selectedItem?.tag ?? -1) >= 0)
    }

    private func update(isReady: Bool) {
        button.isEnabled = isReady
        button.keyEquivalent = isReady ? "\r" : ""
    }
}

extension AppDelegate {
    /// Returns the explicitly selected plan, or nil on cancel. The caller must revalidate its state afterwards.
    func clarifyRecall(_ choices: [RecallChoice]) -> LocalRecall? {
        guard choices.count > 1, !modal else { return nil }

        let alert = NSAlert()
        alert.messageText = "Vilken arbetsyta och layout menar du?"
        var message = "Texten stämmer med flera val. Inget ändras förrän du har godkänt förhandsvisningen."
        let approve = alert.addButton(withTitle: "Förhandsvisa")
        alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}"

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.autoenablesItems = false
        let placeholder = NSMenuItem(title: "Välj arbetsyta", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        placeholder.isEnabled = false
        // Add items through the menu because NSPopUpButton removes earlier items with equal titles.
        popup.menu?.addItem(placeholder)
        let labels = choices.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
        for (index, label) in labels.enumerated() {
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            item.tag = index
            popup.menu?.addItem(item)
        }
        popup.select(placeholder)
        popup.lineBreakMode = .byTruncatingTail
        popup.setAccessibilityLabel("Arbetsyta och layout")
        popup.sizeToFit()

        let limit = max(180, min(560, (NSScreen.main?.visibleFrame.width ?? 800) - 120))
        if popup.frame.width > limit {
            // The alert text wraps, so every full label stays readable beside a narrower control.
            message += "\n\n" + labels.joined(separator: "\n")
        }
        popup.setFrameSize(NSSize(width: min(max(popup.frame.width, 290), limit),
                                  height: popup.frame.height))
        alert.informativeText = message
        alert.accessoryView = popup

        let approval = RecallApproval(button: approve)
        popup.target = approval
        popup.action = #selector(RecallApproval.selectionChanged(_:))
        alert.layout()
        alert.window.initialFirstResponder = popup

        return withDialog { () -> LocalRecall? in
            RunLoop.main.perform(inModes: [.modalPanel]) { [weak alert, weak popup] in
                MainActor.assumeIsolated {
                    guard let alert, let popup, NSApp.modalWindow === alert.window else { return }
                    alert.window.makeKey()
                    alert.window.makeFirstResponder(popup)
                }
            }
            // Control targets are weak, so keep the approval gate alive for the whole session.
            let response = withExtendedLifetime(approval) { alert.runModal() }
            guard response == .alertFirstButtonReturn, approve.isEnabled,
                  let index = popup.selectedItem?.tag,
                  choices.indices.contains(index) else { return nil }
            return choices[index].plan
        }
    }
}
