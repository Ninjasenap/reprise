import RepriseCore

/// Describes the order in which a group's windows fill the zones of a template.
struct ZoneOrder: Equatable, Sendable {
    /// Zero-based zone indices, with the most recently used window's zone first.
    let indices: [Int]

    init(template: ZoneTemplate) {
        // With three full-height columns, the middle one goes to the most recently used window.
        let isThreeColumns = template.widths.count == 3 && template.rows == 1
        indices = isThreeColumns ? [1, 0, 2] : Array(0..<template.zoneCount)
    }

    var guidance: String {
        let surplus = "Övriga fönster ligger kvar."
        if indices.count > 3 {
            return "Zon 1 till \(indices.count), rad för rad. Senast använda fönster först. \(surplus)"
        }
        let numbers = indices.map { String($0 + 1) }
        guard let last = numbers.last else { return surplus }
        guard numbers.count > 1 else {
            return "Senast använda fönster placeras i zon \(last). \(surplus)"
        }
        let list = numbers.dropLast().joined(separator: ", ") + " och " + last
        return "Fönstren placeras i zon \(list), senast använda först. \(surplus)"
    }

    func assignedCount(eligible: Int) -> Int {
        min(max(eligible, 0), indices.count)
    }

    func result(eligible: Int) -> String {
        let assigned = assignedCount(eligible: eligible)
        let surplus = max(eligible, 0) - assigned
        let placed = assigned == 0 ? "Inga fönster placerades." : "\(assigned) fönster placerades."
        return surplus == 0 ? placed : "\(placed) \(surplus) fönster ligger kvar."
    }
}
