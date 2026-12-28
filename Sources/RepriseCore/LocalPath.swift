/// Splits POSIX paths on the slash scalar. A Swift Character can merge the slash
/// with a following combining mark and hide a separator that the kernel sees.
package enum LocalPath {
    /// Returns nil unless the path is absolute, below root and free of NUL,
    /// empty, "." and ".." components.
    package static func components(_ absolute: String) -> [String]? {
        let scalars = absolute.unicodeScalars
        guard scalars.first == "/", !absolute.utf8.contains(0) else { return nil }
        let parts = scalars.dropFirst()
            .split(separator: "/", omittingEmptySubsequences: false).map { String($0) }
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        return parts
    }

    /// Check the cached mount paths before opening a file.
    /// An unparseable path or mount root (including "/") counts as nonlocal.
    package static func isOnNonlocalMount(_ path: String, nonlocalMounts: [String]) -> Bool {
        guard let target = foldedComponents(path) else { return true }
        return nonlocalMounts.contains { mount in
            guard let root = foldedComponents(mount) else { return true }
            return target.starts(with: root)
        }
    }

    /// Use canonical String equality per component and conservatively include case variants.
    private static func foldedComponents(_ path: String) -> [String]? {
        components(path)?.map { $0.lowercased().uppercased() }
    }
}
