import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Call while populating the status menu, with the same front window as the other rows.
    func addSharing(to menu: NSMenu, front: ManagedWindow?) {
        guard let desktop else { return }
        let sharing = submenu("Dela mellan arbetsytor", in: menu)
        func note(_ text: String) { add(text, to: sharing) { _ in }.isEnabled = false }

        if desktop.sharedPlacementFailed {
            note("Zonplaceringen vid senaste bytet kunde inte bekräftas")
            sharing.addItem(.separator())
        }
        guard !opening, let front, let state = desktop.sharing(for: front) else {
            note("Välj ett kopplat fönster för att dela det")
            return
        }
        let source = desktop.active.id
        let projects = desktop.book.projects
        guard state.includes(source) else {
            let names = projects.filter { state.includes($0.id) }.map(\.name)
            guard !state.pinned else { note("Fäst på alla arbetsytor från " + Desktop.listed(names)); return }
            note("Hör till " + Desktop.listed(names) + ". Välj Koppla eller lossa fönster för att visa det här också.")
            return
        }
        guard !state.pinned else { note("Lossa fästet för att välja arbetsytor"); return }
        guard !state.reserved else { note("Arbetsytans eget Edge-fönster kan inte delas"); return }
        guard projects.count > 1 else { note("Skapa först en annan arbetsyta"); return }

        for project in projects where project.id != source {
            let shared = state.includes(project.id)
            let row = add(project.name, to: sharing) { owner in
                owner.drag.cancel()
                let note = try owner.desktop.setSharing(front, with: project.id, !shared, from: source)
                owner.inform((shared ? "Inte längre kopplat till " : "Kopplat också till ") + project.name + ". " + note)
            }
            row.state = shared ? .on : .off
            row.image = NSImage(systemSymbolName: project.icon, accessibilityDescription: nil)
            row.toolTip = front.appName + " · Samma fönster visas på de valda arbetsytorna."
        }
        if !state.workspaces.isEmpty {
            add("Koppla loss från " + desktop.active.name, to: sharing) { owner in
                owner.drag.cancel()
                owner.inform(try owner.desktop.endSharingHere(front, from: source))
            }.toolTip = front.appName + " · Fönstret minimeras här och finns kvar på övriga arbetsytor."
        }

        sharing.addItem(.separator())
        let generation = displayGeneration
        let display = desktop.zoneSelection(for: front, generation: generation)?.display
        for project in projects where state.includes(project.id) {
            let zones = submenu("Zon på " + project.name, in: sharing)
            let selected = state.zones[project.id]
            @discardableResult
            func choose(_ title: String, _ zone: SharedZone?, message: String) -> NSMenuItem {
                let row = add(title, to: zones) { owner in
                    guard owner.displayGeneration == generation else { throw Desktop.Problem.displayChanged }
                    let note = try owner.desktop.setSharedZone(zone, for: front, in: project.id, from: source)
                    owner.inform(message + project.name + ". " + note)
                }
                let same = zone == selected || (zone != nil && selected?.fixed == false && zone?.display == selected?.display
                    && zone?.index == selected?.index && selected?.layout(for: project.template(for: zone?.display)) != nil)
                row.state = same ? .on : .off
                return row
            }
            choose("Behåll fönstrets läge", nil, message: "Ingen vald zon på ")
            zones.addItem(.separator())
            guard let display, let key = display.repriseKey else {
                add("Skärmen kunde inte identifieras", to: zones) { _ in }.isEnabled = false
                continue
            }
            let template = project.template(for: key)
            for (index, label) in Self.zoneLabels(for: template).enumerated() {
                guard let zone = SharedZone(display: key, template: template, index: index) else { continue }
                choose("\(index + 1). \(label)", zone, message: "Zon \(index + 1) används vid nästa byte till ")
                    .toolTip = "Gäller på " + display.localizedName + " så länge kolumnerna har lika många zoner."
            }
            if let selected, selected.fixed {
                zones.addItem(.separator())
                add("Vald i en snabblayout: \(selected.template.name), zon \(selected.index + 1)", to: zones) { _ in }
                    .isEnabled = false
            } else if let selected, selected.display != key || selected.layout(for: template) == nil {
                zones.addItem(.separator())
                add("Den valda zonen gäller en annan skärm eller layout", to: zones) { _ in }.isEnabled = false
            }
        }
    }
}
