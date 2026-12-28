import Foundation
import RepriseCore

/// Pure rules for one explicit batch save. Contains app names, never window titles.
struct SaveWorkspacePlan: Equatable {
    enum Reason: Hashable {
        case pinned, foreign, unsupported, location, duplicate, ambiguous, unseen, signature, invalid
        case claimed(String)
        case removedOwner

        var text: String {
            switch self {
            case .pinned: "Fäst på alla arbetsytor"
            case .foreign: "Hör till en annan arbetsyta"
            case .unsupported: "Appen stöds inte (till exempel Edge och Apples appar)"
            case .location: "Appen ligger inte direkt i mappen Program"
            case .duplicate: "Appen är igång i flera exemplar"
            case .ambiguous: "Appen har flera fönster"
            case .unseen: "Ett ensamt, synligt fönster kunde inte bekräftas"
            case .signature: "Appens signatur kunde inte bekräftas"
            case .invalid: "Kopplingen kunde inte sparas säkert"
            case .claimed(let owner): "Appen är redan sparad för \(owner)"
            case .removedOwner:
                "Appen är sparad för en borttagen arbetsyta. Glöm den kopplingen under Sparade fönsterkopplingar först"
            }
        }
    }

    struct Skipped: Equatable {
        let name: String
        let reason: Reason
    }

    struct Captured: Equatable {
        let name: String
        let link: DurableLink
    }

    /// The complete list to store, including every rule outside this batch.
    let links: [DurableLink]
    let saved: [Captured]
    let skipped: [Skipped]

    /// Checks known without contacting the app. Window and signature checks follow separately.
    static func refusal(owner: UUID?, active: UUID, pinned: Bool, reserved: Bool, bundleID: String?,
                        regular: Bool, standardLocation: Bool, copies: Int) -> Reason? {
        guard owner == active else { return .foreign }
        guard !pinned else { return .pinned }
        guard !reserved, regular, let bundleID, ResumePolicy.allows(bundleID) else { return .unsupported }
        guard standardLocation else { return .location }
        return copies == 1 ? nil : .duplicate
    }

    /// Replaces only this workspace's rules for the captured apps. `ownerName` names another owner and
    /// returns nil for a removed workspace, whose rule must be forgotten explicitly first.
    init(existing: [DurableLink], captured: [Captured], skipped: [Skipped], workspace: UUID,
         ownerName: (UUID) -> String?) {
        // LaunchServices compares identifiers without regard to case.
        func key(_ link: DurableLink) -> String { link.app.bundleID.lowercased() }
        let counts = Dictionary(grouping: captured, by: { key($0.link) }).mapValues(\.count)
        var links = existing
        var saved: [Captured] = []
        var skipped = skipped
        for item in captured {
            let id = key(item.link)
            let reason: Reason?
            if item.link.app.workspace != workspace {
                reason = .foreign
            } else if counts[id] != 1 {
                reason = .ambiguous
            } else if let other = existing.first(where: { key($0) == id && $0.app.workspace != workspace }) {
                reason = ownerName(other.app.workspace).map(Reason.claimed) ?? .removedOwner
            } else {
                reason = nil
            }
            if let reason {
                skipped.append(.init(name: item.name, reason: reason))
                continue
            }
            let index = links.firstIndex { key($0) == id } ?? links.endIndex
            links.removeAll { key($0) == id }
            links.insert(item.link, at: index)
            saved.append(item)
        }
        self.links = links
        self.saved = saved
        self.skipped = skipped
    }

    /// One line per reason, in first-seen order, with every skipped app named.
    var skippedText: String? {
        guard !skipped.isEmpty else { return nil }
        var order: [Reason] = []
        var names: [Reason: [String]] = [:]
        for item in skipped {
            if names[item.reason] == nil { order.append(item.reason) }
            if names[item.reason]?.contains(item.name) != true { names[item.reason, default: []].append(item.name) }
        }
        return "Hoppas över:\n" + order.map { reason in
            "• \(names[reason, default: []].joined(separator: ", ")): \(reason.text)"
        }.joined(separator: "\n")
    }

    /// Workspace names come from the caller, so the approval shows exactly what is shared.
    func approvalText(workspaceName: (UUID) -> String?) -> String {
        let rows = saved.map { item -> String in
            var details: [String] = []
            let shares = item.link.shares.map { workspaceName($0) ?? "okänd arbetsyta" }.sorted()
            if !shares.isEmpty { details.append("delas med " + shares.joined(separator: ", ")) }
            if !item.link.zones.isEmpty { details.append("zonval: \(item.link.zones.count)") }
            return "• " + item.name + (details.isEmpty ? "" : " (" + details.joined(separator: "; ") + ")")
        }
        return ["Sparas:\n" + rows.joined(separator: "\n"), skippedText, """
        Tidigare sparade kopplingar för samma appar på den här arbetsytan ersätts. Alla andra behålls.

        Reprise sparar arbetsytornas ID, appens ID och signaturidentitet, delning samt valda zoners skärm-ID och \
        layout på den här datorn. \
        Fönstertitlar och dokument sparas aldrig. Inga appar öppnas och inga fönster flyttas nu.
        """].compactMap { $0 }.joined(separator: "\n\n")
    }
}
