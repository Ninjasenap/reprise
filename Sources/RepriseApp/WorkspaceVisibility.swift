import Foundation
import RepriseCore
import RepriseMac

@MainActor
protocol WorkspaceAppWindow: AnyObject {
    var applicationEnded: Bool { get }
    func sameApplication(as other: Self) -> Bool
    func applicationHidden() throws -> Bool
    /// A `VisibilityFailure` guarantees no request was issued. Only `.ineligible`
    /// permits a Dock fallback. A late state change (`.notAttempted`) aborts the switch.
    func setApplicationHidden(_ hidden: Bool, members: [Self]) throws
}

extension ManagedWindow: WorkspaceAppWindow {}

/// A hide belongs to a verified process, not to the app's bundle or a window title.
/// A partial set of windows always goes through individual Dock operations.
@MainActor
final class WorkspaceVisibility<Window: WorkspaceAppWindow> {
    @MainActor private final class Receipt {
        let first: Window
        let members: [Window]
        /// A hide may still land, so only a successful reveal can end the claim.
        var uncertain = false

        init(first: Window, members: [Window]) {
            self.first = first
            self.members = members
        }

        func write(_ hidden: Bool) throws {
            try first.setApplicationHidden(hidden, members: members)
        }
    }

    private var hidden: [Receipt] = []
    private var switching = false

    /// `only` hides nothing but these windows and shows nothing. Use it for windows that arrive after a switch.
    func transition(group: WindowGroup<Window>, from source: UUID, to target: UUID, only: [Window]? = nil,
                    timing: SwitchTiming = SwitchTiming(),
                    perform: (Set<ObjectIdentifier>) throws -> Void) throws {
        guard !switching else { throw WindowGroup<Window>.Failure.busy }
        switching = true
        defer { switching = false }
        var changes: [(receipt: Receipt, hide: Bool)] = []
        let priorFailures = group.failedRollbacks
        do {
            hidden.removeAll { $0.first.applicationEnded }
            // Settle hides in doubt first, whatever the app currently reads as.
            for receipt in hidden where receipt.uncertain {
                do { try timing.measure(.applications) { try receipt.write(false) } } catch {
                    guard isUnlinked(receipt, in: group) else { throw error }
                    continue
                }
                forget(receipt)
            }
            // A manual reveal ends our claim. Never reveal an app hidden by someone else.
            let retained = try timing.measure(.applications) {
                try hidden.filter { try $0.first.applicationHidden() }
            }
            hidden = retained
            for receipt in retained where only == nil && (!receipt.members.contains(where: { group.isTracked($0) })
                || receipt.members.contains(where: { group.isPresent($0, in: target) })) {
                // One shared member is enough to reveal the app. Its siblings then use the Dock.
                changes.append((receipt, false))
                do { try timing.measure(.applications) { try receipt.write(false) } } catch {
                    guard isUnlinked(receipt, in: group) else { throw error }
                    // Keep the claim, so a later switch or quit tries again.
                    changes.removeLast()
                    continue
                }
                timing.count(.revealed)
                forget(receipt)
            }
            // Windows of an app that the user hid. They are out of view already and stay as they are.
            var aside: Set<ObjectIdentifier> = []
            if source != target {
                var visited = Set<ObjectIdentifier>()
                for window in only ?? (group.present(in: source) + group.unlinked) where !visited.contains(ObjectIdentifier(window)) {
                    let members = group.all.filter { window.sameApplication(as: $0) }
                    visited.formUnion(members.map(ObjectIdentifier.init))
                    // Hiding the app would take windows along that were not asked for.
                    if let only, !members.allSatisfy({ member in only.contains { $0 === member } }) { continue }
                    // Their app did not answer just now, so asking again would only delay the switch.
                    guard !members.allSatisfy({ group.isSetAside($0) }) else { continue }
                    let claimed = hidden.contains { $0.first.sameApplication(as: window) }
                    if !claimed, (try? timing.measure(.applications) { try window.applicationHidden() }) == true {
                        aside.formUnion(members.map(ObjectIdentifier.init))
                        continue
                    }
                    guard !members.isEmpty, members.allSatisfy({
                        !group.isPresent($0, in: target) && group.unowned($0) && !group.isPinned($0)
                    }), !claimed else {
                        // Only the in-memory ownership table is consulted here.
                        if members.contains(where: {
                            group.isPinned($0) || group.isPresent($0, in: target)
                        }) {
                            timing.count(.shared)
                        }
                        continue
                    }
                    let receipt = Receipt(first: window, members: members)
                    changes.append((receipt, true))
                    do {
                        try timing.measure(.applications) { try claimAndHide(receipt) }
                        timing.count(.hidden)
                    } catch VisibilityFailure.ineligible {
                        timing.count(.ineligible)
                        // Nothing was written, so these windows go through the Dock instead.
                        changes.removeLast()
                    } catch {
                        guard isUnlinked(receipt, in: group) else { throw error }
                        // Take the hide back and try the Dock. If that fails, the claim stays for a later try.
                        if hidden.contains(where: { $0 === receipt }),
                           (try? timing.measure(.applications) { try receipt.write(false) }) != nil {
                            forget(receipt)
                        }
                        changes.removeLast()
                        timing.count(.ineligible)
                    }
                }
            }
            let excluded = Set(hidden.flatMap { $0.members.map(ObjectIdentifier.init) })
            try perform(excluded.union(aside))
        } catch {
            // The Dock transaction has attempted its rollback already, in both workspaces.
            // Reverse only our own actions, but report windows it could not restore.
            var incomplete = group.failedRollbacks != priorFailures
            for (receipt, hide) in changes.reversed() where !receipt.first.applicationEnded {
                do {
                    if hide {
                        // A hide that was never issued left no claim to undo.
                        guard hidden.contains(where: { $0 === receipt }) else { continue }
                        receipt.uncertain = true
                        try timing.measure(.applications) { try receipt.write(false) }
                        forget(receipt)
                    } else {
                        if try timing.measure(.applications, { try receipt.first.applicationHidden() }) { continue }
                        forget(receipt)
                        try timing.measure(.applications) { try claimAndHide(receipt) }
                    }
                } catch { incomplete = true }
            }
            if incomplete { throw Desktop.Problem.incomplete }
            throw error
        }
    }

    /// Hidden together with its app, as far as Reprise knows.
    func claims(_ window: Window) -> Bool { hidden.contains { $0.members.contains { $0 === window } } }

    /// Windows that nobody has linked never stop a switch.
    private func isUnlinked(_ receipt: Receipt, in group: WindowGroup<Window>) -> Bool {
        receipt.members.allSatisfy { group.owner(of: $0) == nil }
    }

    /// Only a `VisibilityFailure` proves that the application never received the request.
    private func claimAndHide(_ receipt: Receipt) throws {
        receipt.uncertain = true
        hidden.append(receipt)
        do {
            try receipt.write(true)
            receipt.uncertain = false
        } catch let failure as VisibilityFailure {
            switch failure {
            case .ineligible, .notAttempted:
                forget(receipt)
                throw failure
            }
        }
    }

    private func forget(_ receipt: Receipt) {
        hidden.removeAll { $0 === receipt }
    }

    func release() -> Int {
        guard !switching else { return hidden.count }
        for receipt in hidden {
            do {
                if !receipt.first.applicationEnded {
                    // A visible read proves nothing while a hide is in doubt.
                    let needsReveal = receipt.uncertain ? true : try receipt.first.applicationHidden()
                    if needsReveal {
                        receipt.uncertain = true
                        try receipt.write(false)
                    }
                }
                forget(receipt)
            } catch { continue }
        }
        return hidden.count
    }
}
