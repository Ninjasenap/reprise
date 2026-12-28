import RepriseCore

extension ZoneTemplate {
    /// A row count is only enough when every column shares the same even split.
    var needsHeightDetails: Bool { hasIndependentSplits }

    /// Describes the vertical split, e.g. "2 rader" or "höjder 100;60/40;25/25/50 procent".
    /// Semicolons separate columns from left to right. Heights run from top to bottom.
    var splitSummary: String {
        if needsHeightDetails { return "höjder \(heightText) procent" }
        return rows == 1 ? "1 rad" : "\(rows) rader"
    }
}
