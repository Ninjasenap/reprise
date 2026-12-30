import Foundation
import RepriseCore
import RepriseMac

@MainActor
protocol WorkspaceAppWindow: AnyObject {
    var applicationEnded: Bool { get }
    func sameApplication(as other: Self) -> Bool
    /// What the app says. It can keep saying so after its window has come back into view.
    func applicationHidden() throws -> Bool
    /// Hidden according to the app, and none of its windows is in view.
    func applicationConcealed() throws -> Bool
    /// A `VisibilityFailure` or an `UnissuedChange` guarantees that no request was issued. Only `.ineligible`
    /// permits a Dock fallback. After a late state change (`.notAttempted`) the app is left as it is.
    func setApplicationHidden(_ hidden: Bool, members: [Self]) throws
}

extension ManagedWindow: WorkspaceAppWindow {}

/// A hide belongs to a verified process, not to the app's bundle or a window title.
/// A partial set of windows always goes through individual Dock operations.
///
/// A switch degrades app by app. An app that could not be asked, or that was asked nothing, is left as it is and
/// its windows are reported with those that the Dock transaction leaves. Only a request whose outcome is unknown
/// stops the switch for an app with a linked window.
@MainActor
final class WorkspaceVisibility<Window: WorkspaceAppWindow> {
    @MainActor private final class Receipt {
        let first: Window
        let members: [Window]
        /// A hide may still land, so only a successful reveal can end the claim.
        var uncertain = false
        let since = ContinuousClock.now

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
    /// Hides that were taken back before the app had confirmed them. An app that is slow to answer can still carry
    /// one out afterwards, and then says that it is hidden although Reprise has no claim.
    private var takenBack: [Receipt] = []
    /// One window for each app where hiding did not work. Its windows go through the Dock from then on.
    private var dockOnly: [Window] = []
    /// Windows leave the screen a moment after the app says that it is hidden.
    private let grace: Duration

    init(grace: Duration = .seconds(1)) { self.grace = grace }

    /// `only` hides nothing but these windows and shows nothing. Use it for windows that arrive after a switch.
    func transition(group: WindowGroup<Window>, from source: UUID, to target: UUID, only: [Window]? = nil,
                    timing: SwitchTiming = SwitchTiming(),
                    perform: (Set<ObjectIdentifier>) throws -> Void) throws {
        guard !switching else { throw WindowGroup<Window>.Failure.busy }
        switching = true
        defer { switching = false }
        var changes: [(receipt: Receipt, hide: Bool)] = []
        /// Windows whose app this switch leaves as it is. Reported once the switch is saved.
        var left: [Window] = []
        /// Claims whose app gave no answer just now. They stay, and the app is not asked again in this switch.
        var silent: [Receipt] = []
        func answered(_ receipt: Receipt) -> Bool { !silent.contains { $0 === receipt } }
        let priorFailures = group.failedRollbacks
        do {
            hidden.removeAll { $0.first.applicationEnded }
            dockOnly.removeAll { $0.applicationEnded }
            settleTakenBack { receipt in receipt.members.allSatisfy { !group.isTracked($0) || !group.unowned($0) } }
            // Settle hides in doubt first, whatever the app currently reads as.
            for receipt in hidden where receipt.uncertain {
                do { try timing.measure(.applications) { try receipt.write(false) } } catch {
                    // Still in doubt, so the claim stays for a later switch or for quitting. Stopping here would
                    // take nothing back, and would stop every switch for as long as the app is silent.
                    silent.append(receipt)
                    left += receipt.members
                    continue
                }
                forget(receipt)
            }
            // A manual reveal ends our claim. Never reveal an app hidden by someone else.
            hidden = timing.measure(.applications) {
                hidden.filter { receipt in
                    // Only a successful reveal ends a claim whose hide may still land.
                    if receipt.uncertain { return true }
                    do { return try receipt.first.applicationHidden() } catch {
                        // No answer is not a reveal. Assume that the app is still hidden and keep the claim.
                        silent.append(receipt)
                        return true
                    }
                }
            }
            for receipt in hidden where answered(receipt) && ContinuousClock.now - receipt.since >= grace {
                // The app says that it is hidden, but its windows are in view.
                guard (try? receipt.first.applicationConcealed()) == false else { continue }
                // Nothing is out of view, so nothing is lost if the app never confirms this.
                dockOnly.append(receipt.first)
                try? receipt.write(false)
                forget(receipt)
            }
            for receipt in hidden where only == nil && (!receipt.members.contains(where: { group.isTracked($0) })
                || receipt.members.contains(where: { group.isPresent($0, in: target) })) {
                guard answered(receipt) else {
                    // Nothing is sent to an app that gave no answer a moment ago. It stays hidden for now.
                    left += receipt.members.filter { group.isPresent($0, in: target) }
                    continue
                }
                // One shared member is enough to reveal the app. Its siblings then use the Dock.
                changes.append((receipt, false))
                do { try timing.measure(.applications) { try receipt.write(false) } } catch {
                    guard wasNeverIssued(error) || isUnlinked(receipt, in: group) else { throw error }
                    // Keep the claim, so a later switch or quit tries again.
                    changes.removeLast()
                    left += receipt.members.filter { group.isPresent($0, in: target) }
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
                    if !claimed, (try? timing.measure(.applications) { try window.applicationConcealed() }) == true {
                        // One that Reprise put in the Dock earlier still has to come back from there.
                        aside.formUnion(members.filter(group.unowned).map(ObjectIdentifier.init))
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
                    guard !goesThroughDock(window) else {
                        timing.count(.ineligible)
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
                    } catch VisibilityFailure.notAttempted where !isUnlinked(receipt, in: group) {
                        // Nothing was written, and the app could not be asked or changed meanwhile: the user hid
                        // it just now, or it does not answer. Its windows stay as they are and keep their links.
                        changes.removeLast()
                        aside.formUnion(members.map(ObjectIdentifier.init))
                        left += members
                        timing.count(.ineligible)
                    } catch {
                        guard isUnlinked(receipt, in: group) else { throw error }
                        // Take the hide back and try the Dock. If that fails, the claim stays for a later try.
                        if hidden.contains(where: { $0 === receipt }),
                           (try? timing.measure(.applications) { try receipt.write(false) }) != nil {
                            forget(receipt)
                            takenBack.append(receipt)
                            dockOnly.append(window)
                        }
                        changes.removeLast()
                        timing.count(.ineligible)
                    }
                }
            }
            // A claim can outlive what its app shows while the app is silent. A member that Reprise has put in
            // the Dock meanwhile has to come back from there, so the Dock transaction keeps it.
            let excluded = Set(hidden.flatMap { $0.members.filter(group.unowned).map(ObjectIdentifier.init) })
            try perform(excluded.union(aside))
            group.noteSkipped(left)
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

    /// Windows that nobody has linked never stop a switch, even after a request with an unknown outcome.
    private func isUnlinked(_ receipt: Receipt, in group: WindowGroup<Window>) -> Bool {
        receipt.members.allSatisfy { group.owner(of: $0) == nil }
    }

    /// Only these prove that the application was sent nothing.
    private func wasNeverIssued(_ error: any Error) -> Bool { error is VisibilityFailure || error is UnissuedChange }

    /// Hiding the app has failed before, or it already says that it is hidden although its windows are in view.
    private func goesThroughDock(_ window: Window) -> Bool {
        dockOnly.contains { $0.sameApplication(as: window) } || (try? window.applicationHidden()) == true
    }

    /// Shows apps that carried out a hide after it had been taken back. Each is tried once.
    private func settleTakenBack(where ours: (Receipt) -> Bool) {
        let pending = takenBack
        takenBack = []
        for receipt in pending where !receipt.first.applicationEnded && ours(receipt)
            && !hidden.contains(where: { $0.first.sameApplication(as: receipt.first) })
            && (try? receipt.first.applicationHidden()) == true {
            try? receipt.write(false)
        }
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
        settleTakenBack { _ in true }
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
