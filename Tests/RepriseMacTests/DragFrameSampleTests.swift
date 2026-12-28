import ApplicationServices
import Foundation
import Testing
@testable import RepriseMac

@MainActor
@Suite struct DragFrameSampleTests {
    private let role: AnyObject = kAXWindowRole as NSString
    private let null: AnyObject = kCFNull

    private func position(_ x: CGFloat = -120.5, _ y: CGFloat = 48.25) throws -> AnyObject {
        var point = CGPoint(x: x, y: y)
        let value: AXValue? = AXValueCreate(.cgPoint, &point)
        return try #require(value)
    }

    private func size(_ width: CGFloat = 640.75, _ height: CGFloat = 480.5) throws -> AnyObject {
        var size = CGSize(width: width, height: height)
        let value: AXValue? = AXValueCreate(.cgSize, &size)
        return try #require(value)
    }

    private func slotError(_ error: AXError) throws -> AnyObject {
        var code = error
        let value: AXValue? = AXValueCreate(.axError, &code)
        return try #require(value)
    }

    private func missingSlots() throws -> [AnyObject] {
        [null, try slotError(.noValue), try slotError(.cannotComplete)]
    }

    /// Slots that are invalid for either geometry attribute.
    private func badSlots() throws -> [AnyObject] {
        let errors: [AXError] = [.attributeUnsupported, .invalidUIElement, .failure, .apiDisabled, .success]
        let wrongType: [AnyObject] = ["bad" as NSString, NSNumber(value: 42), NSValue(point: .zero)]
        return wrongType + (try errors.map(slotError))
    }

    private func badPositions() throws -> [AnyObject] {
        let numbers: [CGFloat] = [.nan, .infinity, -.infinity]
        let points = try numbers.flatMap { [try position($0, 0), try position(0, $0)] }
        return try badSlots() + points + [try size()]
    }

    private func badSizes() throws -> [AnyObject] {
        let numbers: [CGFloat] = [.nan, .infinity, -.infinity, 0, -1]
        let sizes = try numbers.flatMap { [try size($0, 100), try size(100, $0)] }
        return try badSlots() + sizes + [try position()]
    }

    private func decode(_ values: [AnyObject]) throws -> CGRect? {
        try DragFrameSample.decode(status: .success, values: values as CFArray)
    }

    private func expectThrows(
        _ values: [AnyObject]?, status: AXError = .success,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let array: CFArray? = values.map { $0 as CFArray }
        #expect(throws: (any Error).self, "status \(status.rawValue), \(String(describing: values))",
                sourceLocation: sourceLocation) {
            _ = try DragFrameSample.decode(status: status, values: array)
        }
    }

    @Test func requestsExactOrderedAttributes() {
        let expected: [String] = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute]
        #expect(DragFrameSample.attributes == expected)
    }

    @Test func returnsUnflippedRectangle() throws {
        let frame = try decode([role, try position(), try size()])
        #expect(frame == CGRect(x: -120.5, y: 48.25, width: 640.75, height: 480.5))
    }

    @Test func rejectsFailedBatchEvenWithRetryableSlots() throws {
        let statuses: [AXError] = [
            .cannotComplete, .noValue, .failure, .attributeUnsupported, .invalidUIElement, .apiDisabled,
        ]
        for status in statuses {
            expectThrows([role, try position(), try size()], status: status)
            expectThrows([role, null, null], status: status)
            expectThrows(nil, status: status)
        }
    }

    @Test func rejectsWrongShape() throws {
        let (point, extent) = (try position(), try size())
        expectThrows(nil)
        let shapes: [[AnyObject]] = [
            [], [role], [role, point], [role, point, extent, null],
            [role, role, extent], [role, point, point], [role, extent, extent], [role, extent, point],
        ]
        for values in shapes { expectThrows(values) }
    }

    @Test func rejectsInvalidRoleEvenWhenGeometryIsMissing() throws {
        let names = ["", "axwindow", "AXWindow ", "AXWindow\n", kAXButtonRole, "AXUnknown"]
        var roles: [AnyObject] = names.map { $0 as NSString }
        roles += try badSlots()
        roles += try missingSlots()
        roles.append(try position())
        for badRole in roles {
            expectThrows([badRole, try position(), try size()])
            expectThrows([badRole, null, null])
        }
    }

    @Test func rejectsInvalidGeometry() throws {
        for bad in try badPositions() { expectThrows([role, bad, try size()]) }
        for bad in try badSizes() { expectThrows([role, try position(), bad]) }
    }

    @Test func rejectsOverflowAndEdgesRoundedBackToTheOrigin() throws {
        let huge = CGFloat.greatestFiniteMagnitude
        for distance in [1, huge] {
            expectThrows([role, try position(huge, 0), try size(distance, 20)])
            expectThrows([role, try position(0, huge), try size(20, distance)])
        }
    }

    @Test func returnsNilWhenEitherOrBothGeometrySlotsAreMissing() throws {
        for missing in try missingSlots() {
            let withoutPosition = try decode([role, missing, try size()])
            let withoutSize = try decode([role, try position(), missing])
            #expect(withoutPosition == nil)
            #expect(withoutSize == nil)
            for other in try missingSlots() {
                let withoutBoth = try decode([role, missing, other])
                #expect(withoutBoth == nil)
            }
        }
    }

    @Test func missingSlotNeverHidesInvalidSibling() throws {
        for missing in try missingSlots() {
            for bad in try badPositions() { expectThrows([role, bad, missing]) }
            for bad in try badSizes() { expectThrows([role, missing, bad]) }
        }
    }
}
