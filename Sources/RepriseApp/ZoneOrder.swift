import RepriseCore

/// Describes the order in which a group's windows fill the zones of a template.
struct ZoneOrder: Equatable, Sendable {
    /// Zero-based zone indices, with the most recently used window's zone first.
    let indices: [Int]

    init(template: ZoneTemplate) {
        let count = template.widths.count * template.rows
        // With three zones, the middle one goes to the most recently used window.
        indices = count == 3 ? [1, 0, 2] : Array(0..<count)
    }

    var guidance: String {
        let surplus = "Övriga fönster ligger kvar."
        if indices.count > 3 {
            return "Zon 1 till \(indices.count), rad för rad. Senast använda fönster först. \(surplus)"
        }
        let numbers = indices.map { String($0 + 1) }
        let list = numbers.dropLast().joined(separator: ", ") + " och " + numbers[numbers.count - 1]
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
