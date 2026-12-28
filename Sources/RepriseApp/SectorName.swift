/// Visual excerpts only. Use the complete catalogue so paging or highlighting
/// a different project cannot rename another sector.
enum SectorName {
    static func labels(_ names: [String]) -> [String] {
        let letters = names.map(Array.init)
        let folded = letters.map { $0.map { $0.lowercased() } }
        let long = names.indices.filter { letters[$0].count > 8 }
        var labels = names
        for i in long {
            // At 300 pt, a compact sector can retain just two wide letters at each edge.
            let forks = long.filter { j in
                i != j && folded[i].prefix(2) == folded[j].prefix(2)
                    && folded[i].suffix(2) == folded[j].suffix(2)
            }.map { j in
                zip(folded[i], folded[j]).prefix(while: { $0 == $1 }).count
            }
            guard let first = forks.min(), let last = forks.max() else { continue }
            let head = excerpt(letters[i], at: first)
            let tail = excerpt(letters[i], at: last)
            labels[i] = head == tail ? "…\(tail)…" : "\(head)…\(tail)"
        }

        // Distinct groups can share an excerpt. Keep the stable catalogue number visible.
        let groups = Dictionary(grouping: names.indices) { labels[$0].lowercased() }
        var reserved = Set(names.map { $0.lowercased() }).union(groups.keys)
        for i in names.indices where names[i] != labels[i] {
            guard groups[labels[i].lowercased()]?.count != 1 else { continue }
            labels[i] = "\(i + 1) · \(labels[i])"
            while !reserved.insert(labels[i].lowercased()).inserted { labels[i] = "#" + labels[i] }
        }
        return labels
    }

    /// Keep a short word or number intact. Start at the difference for long compounds.
    private static func excerpt(_ name: [Character], at offset: Int) -> String {
        var pivot = min(offset, name.count - 1)
        while pivot > 0 && name[pivot].isWhitespace { pivot -= 1 }
        var start = pivot
        while start > 0 && !name[start - 1].isWhitespace { start -= 1 }
        if name[start...].prefix(while: { !$0.isWhitespace }).count > 4 { start = pivot }
        return String(name[start...].prefix(while: { !$0.isWhitespace }).prefix(4))
    }
}
