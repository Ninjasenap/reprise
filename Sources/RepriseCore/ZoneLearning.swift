import Foundation

/// Bounded local learning for one project. It holds only opaque identifiers and column percentages.
/// Callers record completed manual adjustments only, never automatic moves, undo or one-off overrides.
public struct ZoneLearning: Codable, Equatable, Sendable {
    public enum Failure: Error, Equatable { case invalidScope, invalidState }

    public static let empty = ZoneLearning()
    public static let maximumScopes = 8
    public static let requiredVisits = 3
    /// Largest difference per column, in percentage points, that still counts as the same pattern.
    public static let tolerance = 2

    fileprivate struct Observation: Codable, Equatable, Sendable {
        let visit: UUID
        let widths: [Int]
    }

    fileprivate struct Scope: Codable, Equatable, Sendable {
        let display: UUID
        let roles: [UUID]
        /// The latest distinct visits, oldest first.
        var observations: [Observation] = []
        var dismissed: [Int]?

        /// The latest widths, once every required visit agrees with them.
        var pattern: [Int]? {
            guard observations.count == ZoneLearning.requiredVisits,
                  let latest = observations.last?.widths,
                  observations.allSatisfy({ ZoneLearning.isComparable($0.widths, latest) })
            else { return nil }
            return latest
        }

        /// Whether an earlier dismissal hides the current pattern.
        var isSuppressed: Bool {
            guard let dismissed, let pattern else { return false }
            return ZoneLearning.isComparable(pattern, dismissed)
        }

        /// The current pattern, unless it is dismissed.
        var suggested: [Int]? { isSuppressed ? nil : pattern }

        func matches(_ display: UUID, _ roles: [UUID]) -> Bool {
            self.display == display && self.roles == roles
        }

        func validate() throws {
            guard (1...ZoneLearning.requiredVisits).contains(observations.count),
                  Set(observations.map(\.visit)).count == observations.count
            else { throw Failure.invalidState }
            for widths in observations.map(\.widths) + [dismissed].compactMap({ $0 }) {
                try ZoneLearning.validate(roles: roles, widths: widths)
            }
        }
    }

    /// Keep the full scope private so equality catches changes to visit IDs and dismissals.
    package struct Entry: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
                          CustomReflectable {
        fileprivate let scope: Scope

        /// Recorded widths, oldest visit first.
        package var widths: [[Int]] { scope.observations.map(\.widths) }
        /// True only when an earlier dismissal hides the current pattern.
        package var suppressed: Bool { scope.isSuppressed }
        /// The pattern that can be suggested now, if any.
        package var suggested: [Int]? { scope.suggested }

        package func onDisplay(_ display: UUID) -> Bool { scope.display == display }

        package func matches(display: UUID, roles: [UUID]) -> Bool { scope.matches(display, roles) }

        package var description: String { "ZoneLearning.Entry(visits: \(scope.observations.count))" }
        package var debugDescription: String { description }
        package var customMirror: Mirror {
            Mirror(self, children: ["visits": scope.observations.count])
        }
    }

    /// Least recently recorded scope first.
    private var scopes: [Scope] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try values.decode([Scope].self, forKey: .scopes)
        guard decoded.count <= Self.maximumScopes else { throw Failure.invalidState }
        for (index, scope) in decoded.enumerated() {
            try scope.validate()
            guard !decoded[..<index].contains(where: { $0.matches(scope.display, scope.roles) })
            else { throw Failure.invalidState }
        }
        scopes = decoded
    }

    /// Stored observations across all scopes. Each visit counts once per scope.
    public var observationCount: Int { scopes.reduce(0) { $0 + $1.observations.count } }

    /// Snapshots of all scopes, most recently recorded first.
    package var entries: [Entry] { scopes.reversed().map { Entry(scope: $0) } }

    /// Removes the entry's scope only if it is unchanged since the snapshot was taken.
    @discardableResult
    package mutating func forget(_ entry: Entry) -> Bool {
        guard let index = scopes.firstIndex(of: entry.scope) else { return false }
        scopes.remove(at: index)
        return true
    }

    /// Records the final widths of a visit. A later adjustment in the same visit replaces the earlier one.
    /// Invalid input throws and leaves the state unchanged.
    public mutating func record(display: UUID, roles: [UUID], visit: UUID, widths: [Int]) throws {
        try Self.validate(roles: roles, widths: widths)
        var scope = Scope(display: display, roles: roles)
        if let index = index(display, roles) { scope = scopes.remove(at: index) }

        scope.observations.removeAll { $0.visit == visit }
        scope.observations.append(Observation(visit: visit, widths: widths))
        if scope.observations.count > Self.requiredVisits {
            scope.observations.removeFirst(scope.observations.count - Self.requiredVisits)
        }
        // Only a newly established pattern lifts a dismissal. A single stray move does not.
        if let pattern = scope.pattern, let dismissed = scope.dismissed,
           !Self.isComparable(pattern, dismissed) {
            scope.dismissed = nil
        }

        scopes.append(scope)
        if scopes.count > Self.maximumScopes {
            scopes.removeFirst(scopes.count - Self.maximumScopes)
        }
    }

    /// A proposal for the user to approve. Reading it changes nothing.
    public func suggestion(display: UUID, roles: [UUID]) -> ZoneTemplate? {
        guard let index = index(display, roles), let widths = scopes[index].suggested else { return nil }
        // Prefer a built-in preset so that thirds keep their exact geometry.
        let presets: [ZoneTemplate] = [.preset(.focus), .preset(.halves), .preset(.thirds)]
        if let preset = presets.first(where: { $0.widths == widths }) { return preset }
        let name = widths.map { String($0) }.joined(separator: " / ")
        return try? ZoneTemplate(name: name, widths: widths, rows: 1)
    }

    /// Hides the current suggestion until a different pattern is established in the same scope.
    public mutating func dismiss(display: UUID, roles: [UUID]) {
        guard let index = index(display, roles), let pattern = scopes[index].pattern else { return }
        scopes[index].dismissed = pattern
    }

    private func index(_ display: UUID, _ roles: [UUID]) -> Int? {
        scopes.firstIndex { $0.matches(display, roles) }
    }

    /// Requires one distinct role per contiguous column in a single row.
    private static func validate(roles: [UUID], widths: [Int]) throws {
        _ = try ZoneTemplate(name: "Zoner", widths: widths, rows: 1)
        guard roles.count == widths.count, Set(roles).count == roles.count
        else { throw Failure.invalidScope }
    }

    private static func isComparable(_ first: [Int], _ second: [Int]) -> Bool {
        first.count == second.count && zip(first, second).allSatisfy { abs($0 - $1) <= tolerance }
    }
}

/// Keep incidental diagnostics free of display, role and visit identifiers.
extension ZoneLearning: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "ZoneLearning(observations: \(observationCount))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["observations": observationCount]) }
}
