/// Synthetic recall boundary. Resource IDs stand for references already verified
/// by an app adapter. No desktop services, content, model or transport here.
struct Recall {
    struct Project: Hashable {
        let context: Int
        let id: Int
    }

    struct Scope: Hashable {
        let project: Project
        let display: Int
        let roles: [Role]
    }

    enum Role { case browser, document, conversation }
    enum Layout: String {
        case thirds = "1/3 each"
        case wideMiddle = "30/40/30"
        case halfMiddle = "25/50/25"
        case broadMiddle = "20/60/20"
    }
    enum Source { case explicit, pin, manual, approval, fallback }
    struct Choice: Equatable {
        let layout: Layout
        let source: Source
    }

    enum Event {
        case completedDrag(Layout, visit: Int)
        case pin(Layout?), approve, dismiss, reset, learning(Bool)
        case shortcut, automatic, uncertain, undo
    }

    struct History {
        private var pinned: Layout?
        private var latest: Choice?
        private var enabled = false
        private var visits: [Int: Layout] = [:]
        private(set) var suggestion: Layout?
        var observationCount: Int { visits.count }

        func choose(explicit: Layout? = nil, fallback: Layout) -> Choice {
            if let explicit { return Choice(layout: explicit, source: .explicit) }
            if let pinned { return Choice(layout: pinned, source: .pin) }
            return latest ?? Choice(layout: fallback, source: .fallback)
        }

        mutating func record(_ event: Event) {
            switch event {
            case .completedDrag(let layout, let visit):
                latest = Choice(layout: layout, source: .manual)
                guard enabled else { return }
                // A correction within the same visit replaces its earlier observation.
                visits[visit] = layout
                if let suggestion, visits.values.filter({ $0 == suggestion }).count < 3 {
                    self.suggestion = nil
                }
                if suggestion == nil, visits.values.filter({ $0 == layout }).count >= 3 {
                    suggestion = layout
                }
            case .pin(let layout):
                pinned = layout
            case .approve:
                guard let suggestion else { return }
                latest = Choice(layout: suggestion, source: .approval)
                visits = visits.filter { $0.value != suggestion }
                self.suggestion = nil
            case .dismiss:
                // Only new evidence can produce another suggestion.
                visits = visits.filter { $0.value != suggestion }
                suggestion = nil
            case .reset:
                visits.removeAll()
                suggestion = nil
                if latest?.source == .approval { latest = nil }
            case .learning(let value):
                enabled = value
                if !value { suggestion = nil }
            case .shortcut, .automatic, .uncertain, .undo:
                break
            }
        }
    }

    struct Reference: Equatable {
        let id: Int
        let role: Role
        var available = true
    }

    enum Action { case open, reuse, skipMissing }
    struct Step: Equatable {
        let reference: Int
        let action: Action
    }

    struct Plan: Equatable {
        let scope: Scope
        let choice: Choice
        let steps: [Step]
        fileprivate let caller: Int
        fileprivate let grantRevision: Int
        fileprivate let revision: Int
    }

    enum Result: Equatable { case applied(Step), skipped, denied, stale, cancelled }

    private struct Access: Hashable {
        let caller: Int
        let project: Project
    }

    private struct Run {
        let plan: Plan
        var expectedRevision: Int
        var results: [Result] = []
    }

    private let aliases: [Project: String]
    private var references: [Project: [Reference]]
    private var grants: [Access: Set<Action>] = [:]
    private var grantRevisions: [Access: Int] = [:]
    private var revisions: [Project: Int] = [:]
    private var histories: [Scope: History] = [:]
    private var live: [Project: Set<Int>] = [:]
    private var runs: [Int: [Int: Run]] = [:]
    // A caller can cancel before its first delayed step creates a run.
    private var cancelledRequests: [Int: Set<Int>] = [:]
    private(set) var effects: [Step] = []

    init(aliases: [Project: String], references: [Project: [Reference]]) {
        self.aliases = aliases
        self.references = references
    }

    /// nil revokes access. An empty set permits preview only.
    mutating func grant(_ actions: Set<Action>?, to caller: Int, for project: Project) {
        let access = Access(caller: caller, project: project)
        grants[access] = actions
        grantRevisions[access, default: 0] += 1
    }

    mutating func forget(_ id: Int, in project: Project) {
        references[project]?.removeAll { $0.id == id }
        revisions[project, default: 0] += 1
    }

    func isOpen(_ id: Int, in project: Project) -> Bool {
        live[project]?.contains(id) == true
    }

    func history(_ scope: Scope) -> History { histories[scope] ?? History() }

    mutating func record(_ event: Event, in scope: Scope) {
        histories[scope, default: History()].record(event)
        revisions[scope.project, default: 0] += 1
    }

    /// A fixed Swedish fixture or the resolved alias. Unknown and ambiguous
    /// aliases have the same outcome, requiring clarification without effects.
    func preview(_ request: String, as caller: Int, display: Int,
                 explicit: Layout? = nil, fallback: Layout = .wideMiddle) -> Plan? {
        let prefix = "Ta fram fönster för att jag ska kunna jobba med "
        let alias = request.hasPrefix(prefix) ? String(request.dropFirst(prefix.count)) : request
        let matches = grants.keys.filter { $0.caller == caller && aliases[$0.project] == alias }
        guard matches.count == 1, let access = matches.first else { return nil }
        let project = access.project
        let resources = references[project] ?? []
        let scope = Scope(project: project, display: display, roles: resources.map(\.role))
        let steps = resources.map { resource in
            let exists = isOpen(resource.id, in: project)
            let missing: Action = resource.available ? .open : .skipMissing
            return Step(reference: resource.id, action: exists ? .reuse : missing)
        }
        return Plan(scope: scope, choice: history(scope).choose(explicit: explicit, fallback: fallback),
                    steps: steps, caller: caller, grantRevision: grantRevisions[access, default: 0],
                    revision: revisions[project, default: 0])
    }

    mutating func cancel(_ requestID: Int, as caller: Int) {
        cancelledRequests[caller, default: []].insert(requestID)
    }

    /// A delayed effect is addressed by request and index. Repeat checks before
    /// disclosing any prior outcome. Receipts live only in this simulation.
    mutating func apply(_ plan: Plan, as caller: Int, requestID: Int, index: Int) -> Result {
        let project = plan.scope.project
        let access = Access(caller: caller, project: project)
        guard plan.caller == caller, let actions = grants[access],
              grantRevisions[access] == plan.grantRevision,
              plan.steps.indices.contains(index),
              plan.steps.allSatisfy({ $0.action == .skipMissing || actions.contains($0.action) }),
              !actions.isEmpty else { return .denied }

        var run = runs[caller]?[requestID] ?? Run(plan: plan, expectedRevision: plan.revision)
        guard run.plan == plan, index <= run.results.count else { return .denied }
        if index < run.results.count { return run.results[index] }
        guard cancelledRequests[caller]?.contains(requestID) != true else { return .cancelled }
        guard run.expectedRevision == revisions[project, default: 0] else { return .stale }

        let step = plan.steps[index]
        let result: Result
        if step.action == .skipMissing {
            result = .skipped
        } else {
            live[project, default: []].insert(step.reference)
            effects.append(step)
            revisions[project, default: 0] += 1
            run.expectedRevision += 1
            result = .applied(step)
        }
        run.results.append(result)
        runs[caller, default: [:]][requestID] = run
        return result
    }
}
