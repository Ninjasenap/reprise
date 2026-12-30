import AppKit
import RepriseMac

/// Fills the submenu only when it opens, so the main menu never waits for other apps.
@MainActor
final class WorkspaceCycleMenu: NSObject, NSMenuDelegate {
    private weak var owner: AppDelegate?

    init(owner: AppDelegate) { self.owner = owner }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        owner?.fillCycleMenu(menu)
    }

    /// Prevents AppKit from filling the menu just to search for a key equivalent.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent,
                              target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }
}

extension AppDelegate {
    func addCycleMenu(to menu: NSMenu) {
        let list = submenu("Växla fönster på arbetsytan", in: menu)
        let source = WorkspaceCycleMenu(owner: self)
        list.delegate = source
        // NSMenu.delegate is weak. The parent row keeps the source alive with the submenu.
        menu.items.last?.representedObject = source
    }

    fileprivate func fillCycleMenu(_ menu: NSMenu) {
        guard ManagedWindow.trusted else {
            add("Aktivera fönsterstyrning först", to: menu) { _ in }.isEnabled = false
            return
        }
        guard !opening else {
            add("Vänta tills öppningen är klar", to: menu) { _ in }.isEnabled = false
            return
        }
        let deadline = ContinuousClock.now + .seconds(2)
        var count = 0
        var complete = true
        for slot in desktop.cycleSlots() {
            guard ContinuousClock.now < deadline else { complete = false; break }
            guard let entry = desktop.cycleEntry(for: slot) else { continue }
            if entry.application != nil, count > 0, menu.items.last?.tag == 1 { menu.addItem(.separator()) }
            count += 1
            let link = desktop.cycleLink(of: entry.window)
            let title = WorkspaceCycle.label(count, app: entry.window.appName, linked: link.linked, pinned: link.pinned)
            let row = add(title, to: menu) { owner in
                let confirmed = try owner.desktop.activateCycle(entry, input: .capture())
                if !confirmed { owner.inform("Fönsterfokus kunde inte bekräftas.", .warning) }
            }
            row.tag = link.linked ? 1 : 0
        }
        if !complete {
            add("Alla appar hann inte svara", to: menu) { _ in }.isEnabled = false
        } else if count == 0 {
            add("Inga fönster att växla till", to: menu) { _ in }.isEnabled = false
        }
    }

    /// Moves to the next suitable window on the active workspace.
    func cycleWorkspaceWindows() throws {
        guard !modal, !dial.visible, !palette.visible, !zonePicker.active else { return }
        guard !opening else { inform("Vänta tills öppningen är klar.", .failure); return }
        guard ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        let input = PlacementInput.capture()
        let deadline = ContinuousClock.now + .seconds(2)
        let slots = desktop.cycleSlots()
        let outcome = WorkspaceCycle.advance(
            slots, after: desktop.cyclePosition(in: slots),
            uninterrupted: { input.unchanged && ContinuousClock.now < deadline },
            resolve: { desktop.cycleEntry(for: $0) },
            activate: { try desktop.activateCycle($0, input: input) })
        switch outcome {
        case .activated: break
        case .unconfirmed: inform("Fönsterfokus kunde inte bekräftas.", .warning)
        case .empty: inform("Inga andra fönster att växla till", .failure)
        case .interrupted: inform("Växlingen avbröts. Försök igen.", .failure)
        }
    }
}
