import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
private final class MenuHandle: MenuSnapshotWindow {
    let appName: String
    var applicationEnded = false
    var confirmedClosed = false
    private(set) var checks = 0
    var closed: Bool {
        checks += 1
        return confirmedClosed
    }

    init(_ name: String) { appName = name }
}

@MainActor
struct MenuSnapshotTests {
    private let group = WindowGroup<MenuHandle>()

    @Test func oneCheckPerHandleAcrossBothListsAndEveryPin() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let other = book.projects[1].id
        let first = MenuHandle("Editor"), second = MenuHandle("Editor"), pin = MenuHandle("Pin")
        let gone = MenuHandle("Gone"), lostPin = MenuHandle("Lost"), remote = MenuHandle("Other")
        group.bind(first, to: book.active)
        group.bind(second, to: book.active)
        group.bind(gone, to: book.active)
        group.bind(remote, to: other)
        group.bind(pin, to: other)
        group.bind(lostPin, to: other)
        try group.setPinned(pin, true, in: other)
        try group.setPinned(lostPin, true, in: other)
        group.touch(first)
        lostPin.confirmedClosed = true
        gone.confirmedClosed = true

        let handles = group.all
        let display = UUID().uuidString
        let (items, rows) = group.menuSnapshot(book: book, display: display, refresh: true)
        #expect(handles.count == 6 && handles.allSatisfy { $0.checks == 1 })
        #expect(group.owner(of: gone) == nil && group.owner(of: lostPin) == nil)
        #expect(group.owner(of: pin) == other && group.isPinned(pin))
        #expect(items.map(\.id) == book.projects.map(\.id))
        #expect(items.allSatisfy { $0.display == display && !$0.snapshot })
        #expect(items.map(\.apps) == [["Editor", "Editor", "Fäst · Pin"], ["Other", "Fäst · Pin"], ["Fäst · Pin"]])
        #expect(items.map(\.countLabel) == ["3 fönster", "2 fönster", "1 fönster"])
        #expect(rows.map(\.label) == ["Editor (1)", "Pin · Fäst på alla arbetsytor", "Editor (2)"])
        #expect(rows.map { ObjectIdentifier($0.handle) } == [first, pin, second].map(ObjectIdentifier.init))
    }

    @Test func rowsTellZonesPinsAndOtherWorkspacesInWordsAndSymbols() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        let beta = book.projects[1].id, gamma = book.projects[2].id
        let plain = MenuHandle("Plain"), shared = MenuHandle("Shared"), pin = MenuHandle("Pin")
        for window in [pin, shared, plain] { group.bind(window, to: book.active) }
        try group.setPinned(pin, true, in: book.active)
        try group.setShared(shared, with: beta, true, in: book.active)
        try group.setShared(shared, with: gamma, true, in: book.active)
        let zone = try #require(SharedZone(display: UUID().uuidString, template: ZoneTemplate(name: "Test", widths: [50, 50], rows: 1), index: 1))
        try group.setZone(zone, for: plain, in: book.active)
        // Another workspace's zone is not shown here.
        try group.setZone(zone, for: shared, in: beta)
        let rows = group.menuSnapshot(book: book, display: nil, refresh: true).windows
        #expect(rows.map(\.label) == ["Plain · Zon 2", "Shared · Delas med Beta och Gamma",
                                      "Pin · Fäst på alla arbetsytor"])
        #expect(Set(rows.map(\.symbol)).count == 3)
        #expect(rows.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil })
    }

    @Test func openingSkipsClosureChecksAndOmitsActionableRows() throws {
        let book = try ProjectBook(names: ["Alpha", "Beta"])
        let pending = MenuHandle("Pending"), ended = MenuHandle("Ended")
        group.bind(pending, to: book.active)
        group.bind(ended, to: book.active)
        try group.setPinned(ended, true, in: book.active)
        pending.confirmedClosed = true
        ended.applicationEnded = true

        let (items, rows) = group.menuSnapshot(book: book, display: nil, refresh: false)
        #expect(pending.checks == 0 && ended.checks == 0)
        #expect(group.all.count == 2 && group.isPinned(ended))
        #expect(rows.isEmpty)
        #expect(items.allSatisfy { $0.snapshot })
        #expect(items.map(\.apps) == [["Pending"], []])
        #expect(items.map(\.countLabel) == ["1 koppling", "Inga kopplingar"])
    }

    @Test func laterClosureOrDetachmentDoesNotReuseMenuMembership() throws {
        let book = try ProjectBook(names: ["Alpha"])
        let detached = MenuHandle("Duplicate"), closing = MenuHandle("Duplicate")
        group.bind(closing, to: book.active)
        group.bind(detached, to: book.active)
        let first = group.menuSnapshot(book: book, display: nil, refresh: true)
        let shown = try #require(first.windows.first?.handle)
        group.detach(shown)
        closing.confirmedClosed = true
        #expect(!group.visibleWindows(in: book.active).contains(where: { $0 === shown }))

        let refreshed = group.menuSnapshot(book: book, display: nil, refresh: true)
        #expect(refreshed.windows.isEmpty && refreshed.items.first?.countLabel == "Inga fönster")
        #expect(detached.checks == 1 && closing.checks == 2)
        #expect(group.all.isEmpty)
    }

    @Test func catalogueIsSampledOnceAfterPotentiallyBlockingChecks() throws {
        let before = try ProjectBook(names: ["Alpha", "Beta"])
        var after = before
        try after.select(before.projects[1].id)
        let first = MenuHandle("First"), second = MenuHandle("Second")
        group.bind(first, to: before.active)
        group.bind(second, to: after.active)
        var reads = 0
        func currentBook() -> ProjectBook {
            reads += 1
            return first.checks == 1 && second.checks == 1 ? after : before
        }

        let snapshot = group.menuSnapshot(book: currentBook(), display: nil, refresh: true)
        #expect(reads == 1)
        #expect(snapshot.windows.count == 1 && snapshot.windows.first?.handle === second)
        #expect(snapshot.items[1].apps == ["Second"])
    }

    @Test func standaloneDialKeepsRefreshChoiceAndReturnsNoHandles() throws {
        let book = try ProjectBook(names: ["Alpha"])
        let window = MenuHandle("Editor")
        group.bind(window, to: book.active)
        for refresh in [false, true] {
            let result = group.menuSnapshot(book: book, display: nil, refresh: refresh, includeLocal: false)
            #expect(result.windows.isEmpty)
            #expect(result.items.first?.apps == ["Editor"])
            #expect(result.items.first?.snapshot == !refresh)
            #expect(window.checks == (refresh ? 1 : 0))
        }
    }
}
