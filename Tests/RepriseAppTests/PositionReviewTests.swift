import Foundation
import Testing
@testable import RepriseApp

private let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
private let visitID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
private let otherID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
private let mainID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
private let sideID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!
private let roleA = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000000")!
private let roleB = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000000")!
private let roleC = UUID(uuidString: "CCCCCCCC-0000-0000-0000-000000000000")!

private let mainFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
// The side display sits to the left, so its origin is negative.
private let sideFrame = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
private let bothDisplays = [mainID: mainFrame, sideID: sideFrame]

private let currentFrames = [
    roleA: CGRect(x: 0, y: 0, width: 400, height: 300),
    roleB: CGRect(x: 500, y: 0, width: 400, height: 300),
    roleC: CGRect(x: -1900, y: 100, width: 600, height: 500),
]
// Role B already sits at its target.
private let targetFrames = [
    roleA: CGRect(x: 0, y: 400, width: 400, height: 300),
    roleB: CGRect(x: 500, y: 0, width: 400, height: 300),
    roleC: CGRect(x: -1000, y: 100, width: 600, height: 500),
]

private func makeReview(
    project: UUID = projectID,
    visit: UUID = visitID,
    revision: Int64 = 1,
    generation: UInt64 = 1,
    displays: [UUID: CGRect] = bothDisplays,
    current: [UUID: CGRect] = currentFrames,
    targets: [UUID: CGRect] = targetFrames
) -> PositionReview? {
    PositionReview(
        project: project, visit: visit, revision: revision, generation: generation,
        displays: displays, current: current, targets: targets
    )
}

private func replacing(
    _ frames: [UUID: CGRect], _ id: UUID, with frame: CGRect?
) -> [UUID: CGRect] {
    var copy = frames
    copy[id] = frame
    return copy
}

@Suite struct PositionReviewTests {
    @Test func changedIsSortedAndSkipsUnchangedTargets() throws {
        let review = try #require(makeReview())
        #expect(review.changed == [roleA, roleC])
    }

    @Test func matchingFramesAreANoOp() throws {
        let review = try #require(makeReview(targets: currentFrames))
        #expect(review.changed.isEmpty)
    }

    @Test func comparisonIsExact() throws {
        let nudged = CGRect(x: 0.25, y: 0, width: 400, height: 300)
        let review = try #require(
            makeReview(targets: replacing(currentFrames, roleA, with: nudged))
        )
        #expect(review.changed == [roleA])
    }

    @Test func targetsMayMoveBetweenDisplays() throws {
        let moved = CGRect(x: -1900, y: 700, width: 400, height: 300)
        let review = try #require(
            makeReview(targets: replacing(currentFrames, roleA, with: moved))
        )
        #expect(review.changed == [roleA])
    }

    @Test func identicalStateRevalidates() throws {
        let review = try #require(makeReview())
        #expect(review == makeReview())
    }

    @Test func identityChangesBreakEquality() throws {
        let review = try #require(makeReview())
        for candidate in [makeReview(project: otherID), makeReview(visit: otherID),
                          makeReview(revision: 2), makeReview(generation: 2)] {
            let fresh = try #require(candidate)
            #expect(fresh != review)
        }
    }

    @Test func manualMoveBreaksEqualityEvenForUnchangedTarget() throws {
        let review = try #require(makeReview())
        let dragged = CGRect(x: 520, y: 0, width: 400, height: 300)
        let fresh = try #require(
            makeReview(current: replacing(currentFrames, roleB, with: dragged))
        )
        #expect(review != fresh)
        #expect(fresh.changed == [roleA, roleB, roleC])
    }

    @Test func newTargetBreaksEqualityEvenWithTheSameMoveList() throws {
        let review = try #require(makeReview())
        let revised = CGRect(x: 20, y: 400, width: 400, height: 300)
        let fresh = try #require(makeReview(targets: replacing(targetFrames, roleA, with: revised)))
        #expect(fresh.changed == review.changed)
        #expect(fresh != review)
    }

    @Test func displayChangesBreakEqualityWithoutChangingMoves() throws {
        let review = try #require(makeReview())
        let resized = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        let fresh = try #require(
            makeReview(displays: replacing(bothDisplays, mainID, with: resized))
        )
        let substituted = try #require(
            makeReview(displays: [otherID: mainFrame, sideID: sideFrame])
        )
        let extra = try #require(makeReview(displays: replacing(
            bothDisplays, otherID, with: CGRect(x: 1440, y: 0, width: 1440, height: 900))))
        #expect(review != fresh)
        #expect(review != substituted)
        #expect(review != extra)
        #expect(review.changed == fresh.changed)
        #expect(review.changed == substituted.changed)
    }

    @Test func detachedDisplayIsRejected() {
        #expect(makeReview(displays: [mainID: mainFrame]) == nil)
        #expect(makeReview(displays: [:]) == nil)
    }

    @Test func roleKeysMustMatchAndBeNonempty() {
        let frame = CGRect(x: 1000, y: 400, width: 200, height: 200)
        let missing = replacing(targetFrames, roleC, with: nil)
        let extra = replacing(targetFrames, otherID, with: frame)
        let substituted = replacing(missing, otherID, with: frame)

        #expect(makeReview(current: [:], targets: [:]) == nil)
        #expect(makeReview(targets: missing) == nil)
        #expect(makeReview(targets: extra) == nil)
        #expect(makeReview(targets: substituted) == nil)
        #expect(makeReview(current: replacing(currentFrames, otherID, with: frame)) == nil)
    }

    @Test(arguments: [
        CGRect(x: 0, y: 0, width: 0, height: 300),
        CGRect(x: 0, y: 0, width: -400, height: 300),
        CGRect(x: CGFloat.nan, y: 0, width: 400, height: 300),
        CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 300),
        // Straddles both displays.
        CGRect(x: -200, y: 400, width: 400, height: 300),
        // Partly and fully off screen.
        CGRect(x: 1300, y: 400, width: 400, height: 300),
        CGRect(x: 5000, y: 5000, width: 400, height: 300),
    ])
    func invalidFramesAreRejectedOnEitherSide(frame: CGRect) {
        #expect(makeReview(current: replacing(currentFrames, roleA, with: frame)) == nil)
        #expect(makeReview(targets: replacing(targetFrames, roleA, with: frame)) == nil)
    }

    @Test(arguments: [
        // Overlaps the main display.
        CGRect(x: -1900, y: 0, width: 1920, height: 1080),
        CGRect(x: -1920, y: 0, width: 0, height: 1080),
        CGRect(x: -1920, y: 0, width: CGFloat.infinity, height: 1080),
    ])
    func invalidDisplaysAreRejected(frame: CGRect) {
        #expect(makeReview(displays: replacing(bothDisplays, sideID, with: frame)) == nil)
    }
}
