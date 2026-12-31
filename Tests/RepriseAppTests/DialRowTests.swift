import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct DialRowTests {
    private final class Token {}
    private final class Log {
        var opened: [String] = [], windows: [String] = [], workspaces: [UUID] = [], changes: [String] = []
        var reloads = 0, isPressed = true, isPending = false
        var point = CGPoint.zero
        /// Extra apps linked to the third workspace, and what a change does to it.
        var gamma: [String] = []
    }

    private struct Rig {
        let dial: DialController, log: Log, ids: [UUID]
        @MainActor func move(_ x: CGFloat, _ y: CGFloat) {
            let origin = dial.originForTesting
            log.point = CGPoint(x: origin.x + x, y: origin.y - y)
            dial.tickForTesting()
        }
        @MainActor func move(_ point: CGPoint) { move(point.x, point.y) }
        @MainActor func press(_ point: CGPoint) -> Bool {
            move(point)
            return dial.press(at: point)
        }
    }

    /// Four sectors: Alfa up, Beta right, Gamma down, Delta left. Every workspace but Gamma has A, B and a pinned C.
    private func rig(held: Bool = false, apps: Int = 4) throws -> Rig {
        let book = try ProjectBook(names: ["Alfa", "Beta", "Gamma", "Delta"])
        let log = Log(), ids = book.projects.map(\.id)
        let make = { () -> [DialItem] in
            book.projects.map { project in
                var windows = project.id == ids[2] ? log.gamma.map { DialWindow(app: $0, bundleID: "test.\($0)", handle: Token()) }
                    : ["A", "B", "C"].map { DialWindow(app: $0, bundleID: "test.\($0)", handle: Token()) }
                if project.id != ids[2] { windows[2].pinned = true }
                return DialItem(project: project, windows: windows)
            }
        }
        let row = (0..<apps).map { index -> DialApp in
            let name = String(UnicodeScalar(UInt8(65 + index)))
            return DialApp(key: "test.\(name.lowercased())", name: name, bundleID: "test.\(name)", dimmed: index == 3,
                           refusal: index == 2 ? .pinned : nil)
        }
        let dial = DialController(pointer: { log.point }, pressed: { log.isPressed })
        let links = DialLinks(apps: row, open: { log.opened.append($0.name) }, change: { change in
            func name(_ id: UUID) -> String { book.projects.first { $0.id == id }!.name }
            switch change {
            case .linkApp(let app, let id):
                log.changes.append("\(app.name)+\(name(id))")
                if id == ids[2] { log.gamma.append(app.name) }
            case .linkWindow(let window, let id): log.changes.append("\(window.app)=\(name(id))")
            case .unlinkWindow(let window, let id): log.changes.append("\(window.app)-\(name(id))")
            case .unlinkApp(let app, let id): log.changes.append("\(app.name)/\(name(id))")
            }
            return DialReply(text: "Klart", pending: log.isPending)
        }, reload: { log.reloads += 1; return (make(), row.reversed()) })
        dial.prepareForTesting(make(), active: ids[0], held: held, mode: .switchProject, onRecall: nil,
                               onWindow: { log.windows.append($1.app) }, links: links, onSelect: { log.workspaces.append($0) })
        return Rig(dial: dial, log: log, ids: ids)
    }

    private let gamma = CGPoint(x: 220, y: 370), beta = CGPoint(x: 370, y: 220), outside = CGPoint(x: 220, y: 900)

    // MARK: Pointer

    @Test func aClickInTheRowOpensTheAppAndClosesTheDial() throws {
        let rig = try rig()
        let point = try #require(rig.dial.rowPointForTesting(1))
        #expect(rig.press(point) && rig.log.opened.isEmpty)
        // A small movement is still a click.
        rig.move(point.x + 5, point.y + 5)
        #expect(rig.dial.lift() && rig.log.opened == ["B"] && rig.dial.stateForTesting == nil && rig.log.changes.isEmpty)
    }

    @Test func releasingTheKeyOverTheRowOpensTheApp() throws {
        let rig = try rig(held: true)
        rig.move(try #require(rig.dial.rowPointForTesting(0)))
        #expect(rig.dial.rowForTesting.hot == 0)
        rig.dial.release()
        #expect(rig.log.opened == ["A"] && rig.log.workspaces.isEmpty)
    }

    /// The hint names a gesture that works from the same view: the app is dragged from the row to the empty
    /// workspace, and is linked there.
    @Test func anEmptyWorkspaceSaysHowItGetsItsFirstAppAndTheGestureWorks() throws {
        let rig = try rig()
        // Alfa is in view and has apps.
        #expect(rig.dial.hubForTesting?.hints.isEmpty == true)
        rig.move(gamma)
        #expect(rig.dial.stateForTesting?.candidate == 2)
        let empty = try #require(rig.dial.hubForTesting)
        #expect(empty.name == "Gamma" && empty.detail == "Inga fönster")
        #expect(empty.hints == ["Dra en app till arbetsytan", "Dra hit en app"])
        // During the drag the middle names the target and the pointer says what letting go would do.
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(0))))
        rig.move(220, 0)
        rig.move(gamma)
        #expect(rig.dial.gripForTesting?.drop == .link(2))
        let dragging = try #require(rig.dial.hubForTesting)
        #expect(dragging.caption == "KOPPLA TILL" && dragging.hints.isEmpty)
        #expect(rig.dial.lift() && rig.log.changes == ["A+Gamma"])
        // Linked, so the hint has done its work.
        let linked = try #require(rig.dial.hubForTesting)
        #expect(linked.name == "Gamma" && linked.detail == "1 fönster" && linked.hints.isEmpty)
    }

    @Test func theHintForAnEmptyWorkspaceNeedsTheRowToDragFrom() throws {
        var book = try ProjectBook(names: ["Alfa", "Beta", "Gamma"])
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: ["https://example.test/one"], chat: nil, document: nil)
        try book.setOptions(options, for: book.projects[2].id)
        let items = book.projects.enumerated().map { index, project in
            DialItem(project: project, windows: index == 0 ? [DialWindow(app: "Editor")] : [], snapshot: true)
        }
        func view(_ steps: Int, mode: DialMode = .switchProject, row: Bool = true, linking: Bool = false,
                  recall: Bool = true) -> KransView {
            var state = Krans(ids: items.map(\.id), active: book.active, diameter: 440, opening: .zero, windows: [1, 0, 0])
            for _ in 0..<steps { state.step(backwards: false) }
            return KransView(items: items, active: book.active, state: state, mode: mode, allowsRecall: recall,
                             isLinking: linking, canLinkApps: row, select: { _ in }, changePage: {}, cancel: {})
        }
        // Beta is empty: the hint for its first app comes before the hint for R.
        let beta = view(2)
        try #require(beta.state.candidate == 1)
        #expect(beta.linkHint == "Dra en app till arbetsytan" && beta.recallHint == "R · Granska arbetsyta")
        #expect(beta.hubHint?.texts == KransView.linkHints && beta.hubHint?.spoken == KransView.linkHintSpoken)
        #expect(beta.hub?.detail == "Inga kopplingar" && beta.hub?.hints == KransView.linkHints)
        // Without the row there is nothing to drag, and the hint would name something that does not work.
        #expect(view(2, row: false).linkHint == nil && view(2, row: false).hubHint?.texts == KransView.recallHints)
        #expect(view(2, linking: true).linkHint == nil)
        #expect(view(2, mode: .moveWindow).linkHint == nil && view(2, mode: .recallProject).linkHint == nil)
        // A workspace with a link or with saved resources is not empty.
        #expect(view(1).linkHint == nil && view(3).linkHint == nil)
        #expect(view(3).hubHint?.texts == KransView.recallHints)
        for text in KransView.linkHints + [KransView.linkHintSpoken] { #expect(!text.lowercased().contains("projekt")) }
        // The whole hint on a full ring and the short one on the smallest. Neither is ever cut.
        let content = try #require(beta.hub)
        #expect(DialHub.fit(content, diameter: RingGeometry.preferred).line(.hint)?.text == "Dra en app till arbetsytan")
        let small = try #require(DialHub.fit(content, diameter: RingGeometry.smallest).line(.hint))
        #expect(small.text == "Dra hit en app" && small.whole)
    }

    @Test func severalAppsCanBeDroppedInARow() throws {
        let rig = try rig(held: true)
        for index in [0, 1] {
            #expect(rig.press(try #require(rig.dial.rowPointForTesting(index))))
            rig.move(220, 0)
            #expect(rig.dial.gripForTesting?.isDrag == true)
            rig.move(gamma)
            #expect(rig.dial.gripForTesting?.drop == .link(2) && rig.dial.stateForTesting?.candidate == 2)
            // The shortcut key means nothing during a drag, nor afterwards.
            rig.dial.release()
            #expect(!rig.dial.isHeld && rig.log.workspaces.isEmpty && rig.dial.stateForTesting != nil)
            #expect(rig.dial.lift())
            rig.dial.release()
            #expect(rig.dial.stateForTesting?.open == 2 && rig.dial.rowForTesting.message == "Klart")
            #expect(rig.dial.itemsForTesting[2].windows.count == index + 1)
        }
        #expect(rig.log.changes == ["A+Gamma", "B+Gamma"] && rig.log.workspaces.isEmpty && rig.log.opened.isEmpty)
        // The row keeps its order although the reload answers in another one.
        #expect(rig.dial.rowForTesting.apps.map(\.name) == ["A", "B", "C", "D"])
    }

    @Test func droppedElsewhereNothingHappens() throws {
        let rig = try rig()
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(0))))
        for point in [gamma, CGPoint(x: 220, y: 220), outside] { rig.move(point) }
        #expect(rig.dial.lift() && rig.log.changes.isEmpty && rig.dial.stateForTesting != nil && rig.log.opened.isEmpty)
    }

    @Test func anAppDraggedOutOfTheFanIsUnlinked() throws {
        let rig = try rig()
        rig.move(beta)
        let icon = try #require(rig.dial.stateForTesting?.fan(of: 1).position(of: 1))
        #expect(rig.press(icon) && rig.log.windows.isEmpty)
        rig.move(outside)
        #expect(rig.dial.gripForTesting?.drop == .unlink(1))
        #expect(rig.dial.lift() && rig.log.changes == ["B-Beta"] && rig.dial.stateForTesting?.open == 1)
    }

    @Test func droppedOnAnotherWorkspaceItIsLinkedThereAsWell() throws {
        let rig = try rig()
        rig.move(beta)
        #expect(rig.press(try #require(rig.dial.stateForTesting?.fan(of: 1).position(of: 0))))
        rig.move(outside)
        rig.move(gamma)
        #expect(rig.dial.lift() && rig.log.changes == ["A=Gamma"])
    }

    @Test func aClickInTheFanStillChoosesTheWindow() throws {
        let rig = try rig()
        rig.move(beta)
        #expect(rig.press(try #require(rig.dial.stateForTesting?.fan(of: 1).position(of: 0))))
        #expect(rig.dial.lift() && rig.log.windows == ["A"] && rig.log.changes.isEmpty)
    }

    @Test func aPinnedAppCannotBeDraggedAndSaysWhy() throws {
        let rig = try rig()
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(2))))
        rig.move(gamma)
        #expect(rig.dial.gripForTesting?.drop == .nothing)
        #expect(rig.dial.lift() && rig.log.changes.isEmpty && rig.dial.rowForTesting.message == DialRefusal.pinned.text)
        rig.move(outside)
        rig.move(beta)
        #expect(rig.press(try #require(rig.dial.stateForTesting?.fan(of: 1).position(of: 2))))
        rig.move(outside)
        #expect(rig.dial.lift() && rig.log.changes.isEmpty)
    }

    @Test func escapeEndsTheDragBeforeTheDial() throws {
        let rig = try rig()
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(0))))
        rig.move(gamma)
        // Return, arrows and L do nothing meanwhile.
        for key in [enter, right, link] { rig.dial.key(key) }
        #expect(rig.dial.gripForTesting?.drop == .link(2))
        rig.dial.key(escape)
        #expect(rig.dial.gripForTesting == nil && rig.dial.stateForTesting != nil)
        #expect(!rig.dial.lift() && rig.log.changes.isEmpty)
        rig.dial.key(escape)
        #expect(rig.dial.stateForTesting == nil)
    }

    @Test func aLostReleaseChangesNothing() throws {
        let rig = try rig()
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(0))))
        rig.move(gamma)
        rig.log.isPressed = false
        for _ in 0..<10 { rig.dial.tickForTesting() }
        #expect(rig.dial.gripForTesting != nil)
        rig.dial.tickForTesting()
        #expect(rig.dial.gripForTesting == nil && rig.log.changes.isEmpty && rig.dial.stateForTesting != nil)
    }

    @Test func aResultDuringTheNextDragWaitsForItsEnd() throws {
        let rig = try rig()
        #expect(rig.press(try #require(rig.dial.rowPointForTesting(0))))
        rig.move(outside)
        rig.log.gamma = ["Ny"]
        rig.dial.report("Senare")
        #expect(rig.log.reloads == 0 && rig.dial.itemsForTesting[2].windows.isEmpty)
        #expect(rig.dial.lift())
        #expect(rig.log.reloads == 1 && rig.dial.itemsForTesting[2].windows.count == 1
            && rig.dial.rowForTesting.message == "Senare")
    }

    // MARK: Keyboard

    private let up: UInt16 = 126, down: UInt16 = 125, right: UInt16 = 124, left: UInt16 = 123, enter: UInt16 = 36
    private let escape: UInt16 = 53, link: UInt16 = 37, delete: UInt16 = 51

    @Test func theRowIsReachedBeyondTheFanAndLinksToTheHighlightedWorkspace() throws {
        let rig = try rig()
        for key in [right, right, up] { rig.dial.key(key) }
        #expect(rig.dial.stateForTesting?.window != nil && rig.dial.rowForTesting.hot == nil)
        rig.dial.key(up)
        #expect(rig.dial.rowForTesting.hot == 0 && rig.dial.stateForTesting?.candidate == 1)
        for key in [right, link, left, left, delete] { rig.dial.key(key) }
        #expect(rig.dial.rowForTesting.hot == 3 && rig.log.changes == ["B+Beta", "D/Beta"])
        // A pinned app says why.
        for key in [left, link, delete] { rig.dial.key(key) }
        #expect(rig.log.changes.count == 2 && rig.dial.rowForTesting.message == DialRefusal.pinned.text)
        rig.dial.key(down)
        #expect(rig.dial.rowForTesting.hot == nil)
        rig.dial.key(enter)
        #expect(rig.log.workspaces == [rig.ids[1]])
    }

    @Test func aWorkspaceWithoutAppsLeadsStraightToTheRowAndReturnOpens() throws {
        let rig = try rig()
        for key in [right, right, right, up, right, enter] { rig.dial.key(key) }
        #expect(rig.log.opened == ["B"] && rig.dial.stateForTesting == nil && rig.log.workspaces.isEmpty)
    }

    @Test func deleteInTheFanUnlinksTheWindow() throws {
        let rig = try rig()
        for key in [right, right, delete, up, delete] { rig.dial.key(key) }
        #expect(rig.log.changes.count == 1 && rig.log.changes[0].hasSuffix("-Beta"))
        rig.dial.key(delete, isRepeat: true)
        #expect(rig.log.changes.count == 1)
    }

    @Test func twoRowsAreReachedWithTheArrows() throws {
        let rig = try rig(apps: 20)
        for key in [right, up, up] { rig.dial.key(key) }
        #expect(rig.dial.rowForTesting.hot == 10)
        rig.dial.key(up)
        #expect(rig.dial.rowForTesting.hot == 0)
        for key in [up, right, down] { rig.dial.key(key) }
        #expect(rig.dial.rowForTesting.hot == 11)
        rig.dial.key(down)
        #expect(rig.dial.rowForTesting.hot == nil)
    }

    // MARK: Models

    @Test func eachAppIsListedOnceWithItsState() {
        let apps = DialApp.arranged([
            DialApp(key: "b", name: "Örn"), DialApp(key: "a", name: "alfa", dimmed: true), DialApp(key: "a", name: "alfa"),
            DialApp(key: "pid:7", name: "Edge", refusal: .project), DialApp(key: "edge", name: "Edge")
        ])
        #expect(apps.map(\.key) == ["a", "edge", "pid:7", "b"] && apps[0].dimmed == false)
        #expect(DialApp.key(appKey: .legacy("Com.Edge"), pid: 7, isolated: [7]) == "pid:7")
        #expect(DialApp.key(appKey: .legacy("Com.Edge"), pid: 8, isolated: [7]) == "com.edge")
        #expect(DialApp.key(appKey: nil, pid: 8, isolated: []) == "pid:8")
    }

    @Test func theRowMarksOnlyTheLinkedCopy() throws {
        let project = try ProjectBook(names: ["Alfa", "Beta"]).projects[0]
        let one = AppKey(bundleID: "test.app", location: "/Applications/One.app")
        let two = AppKey(bundleID: "test.app", location: "/Applications/Two.app")
        let window = DialWindow(app: "Editor", bundleID: one.bundleID, handle: Token(), appKey: one)
        let item = DialItem(project: project, windows: [window])
        let row = DialApp.arranged([two, one].map { key in
            DialApp(key: DialApp.key(appKey: key, pid: 8, isolated: []), name: "Editor", bundleID: key.bundleID, appKey: key)
        })
        #expect(row.map(\.key) == [one.dialKey, two.dialKey])
        #expect(row.map { $0.isLinked(to: item) } == [true, false])
    }

    @Test func theRowNamesStateAndLinkInWords() throws {
        let project = try #require(try ProjectBook(names: ["Alfa", "Beta"]).projects.first)
        var own = DialWindow(app: "Edge", bundleID: "com.edge", handle: Token())
        let ordinary = DialApp(key: "com.edge", name: "Edge")
        #expect(ordinary.isLinked(to: DialItem(project: project, windows: [own])) && own.refusal == nil)
        // A project's own Edge is not the ordinary one.
        own.ownKey = "pid:7"
        let item = DialItem(project: project, windows: [own, DialWindow(app: "Text", bundleID: "Test.Text")])
        #expect(!ordinary.isLinked(to: item) && own.refusal == .project)
        #expect(DialApp(key: "pid:7", name: "Edge").isLinked(to: item))
        let text = DialApp(key: "test.text", name: "Text", dimmed: true)
        #expect(text.caption(in: item) == "Text · inget fönster · kopplad till Alfa")
        #expect(text.announcement(1, of: 3, in: item) == "Text, utan fönster, kopplad till Alfa, 2 av 3")
        #expect(ordinary.caption(in: item) == "Edge")
    }

    @Test func theHintSaysWhatLettingGoWouldDo() {
        let hint = { DialGrip.hint($0, refusal: $1, linked: $2, workspace: "Alfa").text }
        #expect(hint(.unlink(0), nil, false) == "Koppla loss" && hint(.link(0), nil, false) == "Koppla till Alfa")
        #expect(hint(.link(0), nil, true) == "Redan kopplad till Alfa" && hint(.link(0), .project, false) == DialRefusal.project.text)
        #expect(hint(.nothing, nil, false) == "Dra till en arbetsyta")
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(DialGhost.origin(at: CGPoint(x: 990, y: 400), in: screen).x == 670)
        #expect(DialGhost.origin(at: CGPoint(x: 400, y: 400), in: screen) == CGPoint(x: 374, y: 371))
    }

    /// The reported fault: the hint was one line cut in its middle, so that a long workspace name lost its middle
    /// and a refusal lost the word that says which window it is about.
    @Test func theHintAtThePointerKeepsEveryWord() {
        #expect(DialGhostView.room == 228)
        let names = ["Alfa", "Studio", "Kvartalsrapport och budgetuppföljning Q4", "Kund Norra regionen 2026 uppföljning",
                     "Systemadministration och drift – nätverk", "Å ä ö é 12 34 56 78 90 ab cd ef gh ij kl"]
        var texts = [DialRefusal.pinned, .project].map { DialGrip.hint(.nothing, refusal: $0, linked: false, workspace: nil).text }
        texts += [DialGrip.hint(.nothing, refusal: nil, linked: false, workspace: nil).text,
                  DialGrip.hint(.unlink(0), refusal: nil, linked: false, workspace: nil).text]
        for name in names {
            #expect(name.count <= ProjectBook.maximumNameLength)
            texts += [false, true].map { DialGrip.hint(.link(0), refusal: nil, linked: $0, workspace: name).text }
        }
        for text in texts {
            let label = DialGhostView.label(text)
            #expect(label.whole && label.lines.joined(separator: " ") == text, "\(label.lines)")
            #expect(label.lines.count <= 2 && label.size >= DialGhostView.textSize - DialText.near, "\(label.lines)")
            for line in label.lines {
                #expect(DialText.width(line, DialText.font(label.size)) <= DialGhostView.room, "\(line)")
                #expect(!line.contains("…") && !line.hasSuffix("-"), "\(line)")
            }
            // Two lines and the space around them stand inside the panel that follows the pointer.
            #expect(CGFloat(label.lines.count) * DialText.lineHeight(label.size) + 12 <= DialGhostView.size.height)
        }
        #expect(DialGhostView.label("Koppla loss") == DialLabel(lines: ["Koppla loss"], size: 13, whole: true))
        // The word that the old hint lost is whole on one of the lines.
        #expect(DialGhostView.label(DialRefusal.project.text).lines.contains { $0.contains("Edge-fönster") })
        #expect(DialGhostView.label(DialRefusal.pinned.text).lines == ["Fäst på alla arbetsytor.", "Lossa fästet först."])
        #expect(DialGhostView.label("Koppla till Kvartalsrapport och budgetuppföljning Q4").lines
            == ["Koppla till Kvartalsrapport", "och budgetuppföljning Q4"])
        // One word that no line holds is divided or shortened, never drawn outside the panel.
        let word = DialGhostView.label("Koppla till " + String(repeating: "Kvartalsrapport", count: 3).prefix(40))
        #expect(word.lines.count == 2)
        for line in word.lines { #expect(DialText.width(line, DialText.font(word.size)) <= DialGhostView.room) }
    }

    // MARK: Links

    private final class Pane { var minimized = false }

    @Test func aLinkToAnotherWorkspaceChangesNothingInViewUntilTheSwitch() throws {
        let group = WindowGroup<Pane>(), a = UUID(), b = UUID(), c = UUID(), pane = Pane(), loose = Pane()
        group.bind(pane, to: b)
        var writes = 0
        let go = { (id: UUID) in
            try group.transition(to: id, read: { $0.minimized }, write: { $0.minimized = $1; writes += 1 }, commit: {})
        }
        try go(a)
        #expect(pane.minimized && writes == 1)
        // In the Dock on behalf of Reprise, since its workspace is not in view.
        for window in [pane, loose, pane, loose] {
            try Desktop.linkAway(window, to: c, active: a, zone: nil, group: group)
        }
        #expect(writes == 1 && group.isMember(pane, of: b) && group.isMember(pane, of: c) && group.owner(of: loose) == c)
        try go(c)
        #expect(!pane.minimized && !loose.minimized && writes == 2)
        // Only a workspace that is not in view accepts a window in the Dock.
        try go(a)
        #expect(throws: WindowGroup<Pane>.Failure.self) { try group.setShared(pane, with: a, true, in: b) }
    }

    @Test func unlinkingElsewhereLeavesTheWindowForTheUserToGetBack() throws {
        let group = WindowGroup<Pane>(), a = UUID(), b = UUID(), c = UUID(), pane = Pane(), shown = Pane()
        group.bind(pane, to: b)
        try group.setShared(pane, with: c, true, in: b)
        group.bind(shown, to: c)
        try group.transition(to: a, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        try Desktop.unlinkAway(pane, from: c, group: group)
        #expect(pane.minimized && group.owner(of: pane) == b)
        try Desktop.unlinkAway(pane, from: b, group: group)
        #expect(pane.minimized && group.owner(of: pane) == nil && group.isTracked(pane))
        #expect(throws: Desktop.Problem.self) { try Desktop.unlinkAway(pane, from: b, group: group) }
        let left = group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 })
        #expect(left == 0 && !pane.minimized)
        // One hidden with its app has no debt of its own, but has to be remembered all the same.
        try Desktop.unlinkAway(shown, from: c, group: group)
        #expect(group.isTracked(shown) && group.owner(of: shown) == nil)
    }
}
