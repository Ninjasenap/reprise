/// One eligibility pass over the exact window list. The caller must take a
/// fresh sample on each side of the WindowServer scan. No result is cached.
@MainActor
enum VisibilityBatch {
    static func eligible<Member>(
        _ members: [Member],
        verify: (Member) throws -> Void,
        read: (Member) throws -> VisibilitySample,
        observe: (Member, Bool) -> Void
    ) throws -> Bool {
        guard !members.isEmpty else { throw VisibilityFailure.notAttempted }
        for member in members {
            try verify(member)
            let sample = try read(member)
            // A successful AX call may have outlived its application.
            try verify(member)
            guard sample.standard, !sample.fullScreen else { return false }
            observe(member, sample.minimized)
            guard !sample.minimized else { return false }
        }
        return true
    }
}
