import Foundation
import Testing
@testable import RepriseApp

/// In-memory only. These tests never construct the system store or the view.
@MainActor private final class FakeAnimationStore: WindowAnimationStore {
    var value: WindowAnimationPreference
    var savedPrevious: WindowAnimationPreference?
    var isManaged = false
    var acceptsSave = true
    /// One entry per write; writes succeed when the list is empty.
    var writeResults: [Bool] = []
    /// Reports success without storing the value.
    var ignoresWrites = false
    private(set) var writes: [WindowAnimationPreference] = []

    init(_ value: WindowAnimationPreference, saved: WindowAnimationPreference? = nil) {
        self.value = value
        savedPrevious = saved
    }

    func read() -> WindowAnimationPreference { value }

    func write(_ newValue: WindowAnimationPreference) -> Bool {
        writes.append(newValue)
        let succeeds = writeResults.isEmpty ? true : writeResults.removeFirst()
        if succeeds, !ignoresWrites { value = newValue }
        return succeeds
    }

    func savePrevious(_ newValue: WindowAnimationPreference?) -> Bool {
        guard acceptsSave else { return false }
        savedPrevious = newValue
        return true
    }
}

@MainActor @Suite struct AnimationSettingsTests {
    private func confirm(_ model: WindowAnimationModel, enable: Bool) throws {
        model.request(enable: enable)
        model.confirm(try #require(model.pending))
    }

    @Test(arguments: [WindowAnimationPreference.absent, .enabled])
    func roundTripRestoresExactPreviousState(previous: WindowAnimationPreference) throws {
        let store = FakeAnimationStore(previous)
        try confirm(WindowAnimationModel(store: store), enable: false)
        #expect(store.value == .disabled)
        #expect(store.savedPrevious == previous)

        // A new model stands in for a relaunch.
        let relaunched = WindowAnimationModel(store: store)
        try confirm(relaunched, enable: true)
        #expect(relaunched.outcome == .applied)
        #expect(relaunched.preference == previous)
        #expect(store.value == previous)
        #expect(store.savedPrevious == nil)
    }

    @Test func requestAndCancelNeverWrite() {
        let store = FakeAnimationStore(.absent)
        let model = WindowAnimationModel(store: store)
        model.request(enable: false)
        #expect(model.pending != nil)
        #expect(store.writes.isEmpty)
        #expect(store.savedPrevious == nil)
        model.cancel()
        #expect(model.pending == nil)
        #expect(store.writes.isEmpty)
    }

    @Test func confirmationSurvivesAlertDismissal() throws {
        let store = FakeAnimationStore(.enabled)
        let model = WindowAnimationModel(store: store)
        model.request(enable: false)
        let change = try #require(model.pending)
        model.cancel()
        model.confirm(change)
        #expect(store.value == .disabled)
    }

    @Test func enablesWhenDisabledOutsideReprise() throws {
        let store = FakeAnimationStore(.disabled)
        try confirm(WindowAnimationModel(store: store), enable: true)
        #expect(store.value == .enabled)
    }

    @Test func matchingRequestNeedsNoConfirmation() {
        let store = FakeAnimationStore(.disabled)
        let model = WindowAnimationModel(store: store)
        model.request(enable: false)
        #expect(model.pending == nil)
        #expect(store.writes.isEmpty)
    }

    @Test func refusesManagedAndUnsupportedValues() {
        let managed = FakeAnimationStore(.enabled)
        managed.isManaged = true
        let managedModel = WindowAnimationModel(store: managed)
        managedModel.request(enable: false)
        #expect(managedModel.outcome == .managed)
        #expect(managedModel.pending == nil)
        #expect(!managedModel.canChange)

        let unsupported = FakeAnimationStore(.unsupported)
        let unsupportedModel = WindowAnimationModel(store: unsupported)
        unsupportedModel.request(enable: false)
        #expect(unsupportedModel.outcome == .unsupported)
        #expect(!unsupportedModel.canChange)
        #expect(managed.writes.isEmpty && unsupported.writes.isEmpty)
    }

    @Test func refusesWhenValueChangesBeforeConfirmation() throws {
        let store = FakeAnimationStore(.absent)
        let model = WindowAnimationModel(store: store)
        model.request(enable: false)
        let change = try #require(model.pending)
        store.value = .enabled
        model.confirm(change)
        #expect(model.outcome == .changedElsewhere)
        #expect(model.preference == .enabled)
        #expect(store.writes.isEmpty)
    }

    @Test func refusesWhenPreviousValueCannotBeSaved() throws {
        let store = FakeAnimationStore(.enabled)
        store.acceptsSave = false
        let model = WindowAnimationModel(store: store)
        try confirm(model, enable: false)
        #expect(model.outcome == .saveFailed)
        #expect(store.writes.isEmpty)
    }

    @Test func failedWriteRollsBack() throws {
        let store = FakeAnimationStore(.absent)
        store.writeResults = [false, true]
        let model = WindowAnimationModel(store: store)
        try confirm(model, enable: false)
        #expect(model.outcome == .failedRestored)
        #expect(store.writes == [.disabled, .absent])
        #expect(store.value == .absent)
        #expect(store.savedPrevious == nil)
    }

    @Test func readbackMismatchIsNotSuccess() throws {
        let store = FakeAnimationStore(.enabled)
        store.ignoresWrites = true
        let model = WindowAnimationModel(store: store)
        try confirm(model, enable: false)
        #expect(model.outcome == .failedRestored)
        #expect(model.preference == .enabled)
    }

    @Test func failedRollbackKeepsPreviousValue() throws {
        let store = FakeAnimationStore(.absent)
        store.writeResults = [false, false]
        let model = WindowAnimationModel(store: store)
        try confirm(model, enable: false)
        #expect(model.outcome == .failedUnrestored)
        #expect(store.savedPrevious == .absent)
    }

    @Test func failedEnableKeepsRecordForRetry() throws {
        let store = FakeAnimationStore(.disabled, saved: .absent)
        store.writeResults = [false, true]
        let model = WindowAnimationModel(store: store)
        try confirm(model, enable: true)
        #expect(model.outcome == .failedRestored)
        #expect(store.value == .disabled)
        #expect(store.savedPrevious == .absent)
    }

    @Test(arguments: AnimationSettingsDestination.allCases)
    func navigationUsesFixedURLThenFallback(destination: AnimationSettingsDestination) {
        var opened: [String] = []
        var fallbacks = 0
        let accepted = destination.open(
            using: { opened.append($0.absoluteString); return true },
            fallback: { fallbacks += 1; return true }
        )
        #expect(accepted == .requested)
        #expect(opened == [destination.address])
        #expect(destination.address.hasPrefix("x-apple.systempreferences:com.apple."))
        #expect(fallbacks == 0)

        #expect(destination.open(using: { _ in false }, fallback: { true }) == .openedSettings)
        #expect(destination.open(using: { _ in false }, fallback: { false }) == .failed)
    }

    @Test func reduceMotionOpensItsOwnPaneWhereThereIsOne() {
        let destination = AnimationSettingsDestination.reduceMotion
        if #available(macOS 26, *) {
            #expect(destination.path == "Hjälpmedel → Rörelse")
            #expect(destination.address.hasSuffix("com.apple.Accessibility-Settings.extension?Motion"))
        } else {
            #expect(destination == .accessibilityDisplay)
            #expect(destination.address.hasSuffix("com.apple.Accessibility-Settings.extension?Seeing_Display"))
        }
    }
}
