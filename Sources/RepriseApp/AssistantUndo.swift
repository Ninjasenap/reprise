import Foundation
import RepriseCore

/// Taking back an assistant's change piece by piece. A piece goes back only if it is still as the assistant left
/// it, so a later choice by the user always stands, and the reply names what was left for that reason.
enum AssistantUndo {
    struct Outcome {
        /// Pieces that were put back.
        var restored = 0
        /// What was not put back, and why.
        var left: [String] = []
        /// What else the user should know, such as where a window ended up.
        var notes: [String] = []

        /// Counts the step if it succeeds. A failure is reported and never stops the steps that follow.
        mutating func step(_ failure: String, _ body: () throws -> Void) {
            do {
                try body()
                restored += 1
            } catch { left.append(failure + " " + error.localizedDescription) }
        }
    }

    /// Never says that something was undone when nothing was.
    static func text(_ summary: String, _ outcome: Outcome) -> String {
        let rest = (outcome.left + outcome.notes).map { " " + $0 }.joined()
        guard outcome.restored > 0 else { return "Inget kunde ångras av: \(summary)\(rest)" }
        return (outcome.left.isEmpty ? "Ångrat: " : "Delvis ångrat: ") + summary + rest
    }

    struct Catalogue {
        var book: ProjectBook
        var restored = 0
        /// Names workspaces only, never a stored value, since the text goes to the client too.
        var left: [String] = []
    }

    /// Puts back what a settings change replaced: `before` and `after` are the catalogue around that change, and
    /// `current` is the catalogue now. Each value is compared by itself, so a switch of workspace, new learning
    /// history or a later choice elsewhere does not stand in the way. Learning is never turned on again and its
    /// history never returns. `removable` says whether a workspace is free of windows and links.
    static func catalogue(before: ProjectBook, after: ProjectBook, current: ProjectBook,
                          removable: (UUID) -> Bool = { _ in true }) -> Catalogue {
        var result = Catalogue(book: current)
        for (index, old) in before.projects.enumerated() {
            guard let new = after.projects.first(where: { $0.id == old.id }) else {
                readd(old, at: index, to: &result)
                continue
            }
            guard old != new else { continue }
            guard let now = result.book.projects.first(where: { $0.id == old.id }) else {
                result.left.append("Arbetsytan \(AssistantEffects.name(new.name)) finns inte längre.")
                continue
            }
            restore(old, new, now, in: &result)
        }
        for new in after.projects where !before.projects.contains(where: { $0.id == new.id }) {
            guard let now = result.book.projects.first(where: { $0.id == new.id }) else { continue }
            var book = result.book
            if now == new, now.id != book.active, removable(now.id), (try? book.remove(now.id)) != nil {
                result.book = book
                result.restored += 1
            } else {
                result.left.append("Arbetsytan \(AssistantEffects.name(now.name)) används eller har ändrats och är kvar.")
            }
        }
        return result
    }

    /// A workspace that the change removed comes back with its settings and in its old place.
    private static func readd(_ old: ProjectBook.Project, at index: Int, to result: inout Catalogue) {
        guard !result.book.projects.contains(where: { $0.id == old.id }) else { return }
        let name = AssistantEffects.name(old.name)
        var options = old.options
        // Also empties the history, which is how the catalogue keeps a workspace without learning.
        options.learning = false
        var projects = result.book.projects
        projects.insert(.init(id: old.id, name: old.name, symbol: old.symbol, layout: old.layout, options: options),
                        at: min(index, projects.count))
        guard let book = try? ProjectBook(projects: projects, active: result.book.active) else {
            result.left.append("Arbetsytan \(name) kunde inte återskapas, eftersom dess namn eller plats är upptagen.")
            return
        }
        result.book = book
        result.restored += 1
        if old.options.learning { result.left.append("Inlärningen för \(name) är avstängd och dess historik är borta.") }
    }

    private static func restore(_ old: ProjectBook.Project, _ new: ProjectBook.Project, _ now: ProjectBook.Project,
                                in result: inout Catalogue) {
        var name = now.name, layout = now.layout, options = now.options
        var restored = 0, kept = 0
        /// Puts one value back if the change replaced it and nobody has replaced it again.
        func settle<Value: Equatable>(_ before: Value, _ after: Value, _ current: Value, _ put: () -> Void) {
            guard before != after else { return }
            guard current == after else {
                kept += 1
                return
            }
            put()
            restored += 1
        }
        settle(old.name, new.name, now.name) { name = old.name }
        settle(old.layout, new.layout, now.layout) { layout = old.layout }
        let (was, became) = (old.options, new.options)
        settle(was.custom, became.custom, options.custom) { options.custom = was.custom }
        settle(was.byDisplay, became.byDisplay, options.byDisplay) { options.byDisplay = was.byDisplay }
        settle(was.saved, became.saved, options.saved) { options.saved = was.saved }
        settle(was.highContrast, became.highContrast, options.highContrast) { options.highContrast = was.highContrast }
        settle(was.dragModifier, became.dragModifier, options.dragModifier) { options.dragModifier = was.dragModifier }
        settle(was.icon, became.icon, options.icon) { options.icon = was.icon }
        settle(was.resources, became.resources, options.resources) { options.resources = was.resources }

        let title = AssistantEffects.name(now.name)
        var book = result.book
        do {
            // A layout also clears the workspace's own zones, so the options follow it.
            if layout != now.layout { try book.setLayout(layout, for: now.id) }
            if book.projects.first(where: { $0.id == now.id })?.options != options { try book.setOptions(options, for: now.id) }
        } catch {
            result.left.append("Inställningarna för \(title) kunde inte återställas.")
            return
        }
        // Another workspace can have taken the name since. The rest still goes back.
        if name != now.name, (try? book.rename(now.id, to: name)) == nil {
            restored -= 1
            result.left.append("Namnet \(AssistantEffects.name(name)) är upptaget, så arbetsytan heter fortfarande \(title).")
        }
        result.book = book
        result.restored += restored
        if kept > 0 { result.left.append("En del av inställningarna för \(title) har ändrats sedan dess och är kvar.") }
        if was.learning, !became.learning {
            result.left.append("Inlärningen för \(title) är fortsatt avstängd och dess historik är borta.")
        }
    }
}
