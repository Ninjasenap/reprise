import Testing
@testable import RepriseMac

@MainActor
private final class Scene {
    struct RequestError: Error {}

    let originals: Set<Int> = [1, 2]
    var before: Int?
    var after: Int?
    var reportsFresh: Bool?
    var cancelsInPredicate = false
    var requestFails = false
    private(set) var cancelled = false
    private(set) var requests = 0
    private(set) var checked: [Int] = []

    init(before: Int? = nil, after: Int? = nil) {
        self.before = before
        self.after = after
    }

    func isFresh(_ handle: Int) -> Bool {
        checked.append(handle)
        if cancelsInPredicate { cancelled = true }
        if let reportsFresh { return reportsFresh }
        return !originals.contains(handle)
    }

    func resolve(requiringFresh: Bool) async throws -> Int {
        var fresh: ((Int) -> Bool)?
        if requiringFresh { fresh = { self.isFresh($0) } }
        return try await WordDocument.resolve(
            fresh: fresh,
            validate: { if self.cancelled { throw CancellationError() } },
            lookup: { self.requests == 0 ? self.before : self.after },
            request: {
                self.requests += 1
                if self.requestFails { throw RequestError() }
            })
    }

    func expectUncertain() async {
        do {
            let handle = try await resolve(requiringFresh: true)
            Issue.record("Expected uncertain, got handle \(handle)")
        } catch WordDocument.Failure.uncertain {
        } catch {
            Issue.record("Expected uncertain, got \(error)")
        }
    }
}

@MainActor
struct FreshWordWindowTests {
    @Test(arguments: [false, true])
    func normalReusesExistingOrOpensOnce(exists: Bool) async throws {
        let scene = Scene(before: exists ? 1 : nil, after: 3)
        let handle = try await scene.resolve(requiringFresh: false)
        #expect(handle == (exists ? 1 : 3))
        #expect(scene.requests == (exists ? 0 : 1))
    }

    @Test func preexistingMatchIsUncertainEvenIfReportedFresh() async {
        let scene = Scene(before: 1, after: 3)
        scene.reportsFresh = true
        await scene.expectUncertain()
        #expect(scene.requests == 0)
    }

    @Test func delayedLabelOnOriginalHandleIsUncertain() async {
        let scene = Scene(after: 2)
        await scene.expectUncertain()
        #expect(scene.requests == 1)
        #expect(scene.checked.contains(2))
    }

    @Test func verifiedNewHandleReturns() async throws {
        let scene = Scene(after: 3)
        let handle = try await scene.resolve(requiringFresh: true)
        #expect(handle == 3)
        #expect(scene.requests == 1)
        #expect(scene.checked.contains(3))
    }

    @Test func cancellationDuringPredicateIsRechecked() async {
        let scene = Scene(after: 3)
        scene.cancelsInPredicate = true
        do {
            _ = try await scene.resolve(requiringFresh: true)
            Issue.record("Expected cancellation")
        } catch is CancellationError {} catch { Issue.record("Unexpected outcome") }
        #expect(scene.requests == 1)
        #expect(scene.checked == [3])
    }

    @Test func failedRequestIsNotRetried() async {
        let scene = Scene(after: 3)
        scene.requestFails = true
        do {
            _ = try await scene.resolve(requiringFresh: true)
            Issue.record("Expected request failure")
        } catch is Scene.RequestError {} catch { Issue.record("Unexpected outcome") }
        #expect(scene.requests == 1)
    }
}
