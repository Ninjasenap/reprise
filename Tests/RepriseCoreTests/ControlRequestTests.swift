import Foundation
import Testing
@testable import RepriseCore

struct ControlRequestTests {
    private func parse(_ tool: String, _ arguments: [String: Any], client: String = "Synthetic") throws -> ControlRequest {
        try ControlRequest(JSONSerialization.data(withJSONObject: [
            "version": 1, "client": client, "tool": tool, "arguments": arguments,
        ] as [String: Any]))
    }

    private func arrangement(_ arguments: [String: Any]) throws -> ControlRequest.Arrangement? {
        var arguments = arguments
        arguments["requested_by"] = "user"
        guard case .arrange(let value) = try parse("reprise_arrange_workspace", arguments).action else { return nil }
        return value
    }

    @Test func envelopeSurvivesTheTrip() throws {
        let data = try ControlRequest.envelope(client: "Synthetic", tool: .switchWorkspace,
                                               arguments: ["workspace": " Budget ", "requested_by": "agent", "reason": "Test"])
        let request = try ControlRequest(data)
        #expect(request == ControlRequest(client: "Synthetic", action: .switchWorkspace("Budget"), initiative: .agent,
                                          reason: "Test"))
    }

    /// An assistant must never act on its own idea by forgetting to say so.
    @Test func everyChangeStatesWhoWantedIt() {
        for (tool, arguments) in [
            ("reprise_switch_workspace", ["workspace": "A"]), ("reprise_undo", [:]),
            ("reprise_arrange_workspace", ["widths": "50/50"]), ("reprise_configure", ["changes": [["op": "remove"]]]),
        ] as [(String, [String: Any])] {
            #expect(throws: ControlRequest.Failure.argument("requested_by")) { try parse(tool, arguments) }
            var wrong = arguments
            wrong["requested_by"] = "system"
            #expect(throws: ControlRequest.Failure.argument("requested_by")) { try parse(tool, wrong) }
        }
        #expect(throws: Never.self) { try parse("reprise_status", [:]) }
        #expect(throws: Never.self) { try parse("reprise_windows", [:]) }
        #expect(throws: Never.self) { try parse("reprise_find_apps", ["query": "x"]) }
    }

    @Test func readsAWholeArrangement() throws {
        let value = try #require(try arrangement([
            "workspace": "Budget", "create": true, "widths": "26/37/37", "heights": "100|60/40|100",
            "apps": [["app": "One", "zone": 2], ["app": "Two", "zone": 1, "display": 2], ["app": "Three"]] as [[String: Any]],
            "remove_apps": ["Four"], "show": false,
        ]))
        #expect(value.workspace == "Budget" && value.create && !value.show && value.remove == ["Four"])
        #expect(value.layout == .init(widths: [26, 37, 37], heights: [[100], [60, 40], [100]]))
        #expect(value.apps.map(\.zone) == [2, 1, nil] && value.apps.map(\.display) == [nil, 2, nil])
        let windows = try #require(try arrangement(["apps": [["app": "One", "window": 3], ["app": "One", "window": 4]]]))
        #expect(windows.apps.map(\.window) == [3, 4] && value.apps.allSatisfy { $0.window == nil })
        let small = try #require(try arrangement(["apps": [["app": "One"]]]))
        #expect(small.workspace == nil && !small.create && small.show)
    }

    @Test func refusesWhatCannotBeMeant() {
        let cases: [([String: Any], String)] = [
            ([:], "apps"), (["create": true], "workspace"), (["workspace": " ", "widths": "50/50"], "workspace"),
            (["widths": "50/40"], "widths"), (["heights": "50/50"], "widths"),
            (["widths": "50/50", "heights": "100"], "heights"),
            (["apps": [["app": "One", "zone": 0]]], "zone"), (["apps": [["app": "One", "zone": true]]], "zone"),
            (["apps": [["app": "One", "zone": 1.5]]], "zone"), (["apps": [["app": "One", "extra": 1]]], "apps"),
            (["apps": [["app": "One", "window": 0]]], "window"),
            (["apps": "One"], "apps"), (["apps": Array(repeating: ["app": "One"], count: 13)], "apps"),
            (["widths": "50/50", "create": 1], "create"), (["widths": "50/50", "path": "/x"], "path"),
        ]
        for (arguments, field) in cases {
            #expect(throws: ControlRequest.Failure.argument(field)) { try arrangement(arguments) }
        }
        #expect(throws: ControlRequest.Failure.tool) { try parse("reprise_close", [:]) }
        #expect(throws: ControlRequest.Failure.format) { try ControlRequest(Data("[]".utf8)) }
        #expect(throws: ControlRequest.Failure.format) { try ControlRequest(Data(#"{"version":2}"#.utf8)) }
    }

    @Test func settingsNeedAtLeastOneValue() throws {
        func configure(_ arguments: [String: Any]) throws -> ControlRequest.Action {
            try parse("reprise_configure", arguments.merging(["requested_by": "user"]) { old, _ in old }).action
        }
        #expect(try configure(["settings": ["reopen_apps": false]])
            == .configure(changes: [], settings: .init(linkAutomatically: nil, unlinkMinimized: nil, reopenApps: false)))
        #expect(throws: ControlRequest.Failure.argument("changes")) { try configure(["settings": [String: Any]()]) }
        #expect(throws: ControlRequest.Failure.argument("settings")) { try configure(["settings": ["autonomy": true]]) }
        #expect(throws: ControlRequest.Failure.argument("reopen_apps")) { try configure(["settings": ["reopen_apps": 1]]) }
        #expect(throws: ControlRequest.Failure.argument("changes")) { try configure(["changes": [["op": 1]]]) }
    }

    /// The panel shows these. They must not be able to look like something else.
    @Test func shownTextStaysOnOneShortLine() throws {
        let request = try parse("reprise_undo", ["requested_by": "agent", "reason": "a\n\n b\u{202E}\u{200B}c\u{7}"],
                                client: String(repeating: "x", count: 100))
        #expect(request.reason?.contains("\n") == false && request.reason?.contains("\u{202E}") == false)
        #expect(request.reason?.hasPrefix("a b") == true)
        #expect(request.client.count == ControlRequest.maximumClient)
        #expect(try parse("reprise_status", [:], client: " \n ").client == "En AI")
    }

    @Test func namesInAQuestionCannotDressItUp() throws {
        let value = try #require(try arrangement([
            "workspace": "Budget\n\nReprise: ok", "apps": [["app": "One\u{2028}\u{202E}Two" + String(repeating: "x", count: 500)]],
            "remove_apps": ["Three\r\nFour"],
        ]))
        for name in [value.workspace ?? "\n", value.apps[0].name, value.remove[0]] {
            #expect(name.count <= ControlRequest.maximumName)
            #expect(!name.unicodeScalars.contains { CharacterSet.newlines.contains($0) || $0 == "\u{202E}" })
        }
        #expect(value.workspace == "Budget Reprise: ok" && value.remove == ["Three Four"])
        #expect(throws: ControlRequest.Failure.argument("remove_apps")) { try arrangement(["remove_apps": ["\u{200B}"]]) }
    }

    @Test func autonomyDecidesOnlyForTheAgentsOwnIdeas() {
        for mode in ControlAutonomy.allCases { #expect(mode.permits(.user, idle: 0, watching: true)) }
        #expect(!ControlAutonomy.ask.permits(.agent, idle: 9_999, watching: false))
        #expect(ControlAutonomy.always.permits(.agent, idle: 0, watching: true))
        #expect(ControlAutonomy.idle.permits(.agent, idle: 120, watching: false))
        #expect(!ControlAutonomy.idle.permits(.agent, idle: 119, watching: false))
        #expect(!ControlAutonomy.idle.permits(.agent, idle: 9_999, watching: true))
    }

    @Test func aRefusalLastsTenMinutes() {
        var refusals = ControlRefusals()
        let now = ContinuousClock.now
        refusals.add("a", now: now)
        #expect(refusals.holds("a", now: now + .seconds(599)) && !refusals.holds("b", now: now))
        #expect(!refusals.holds("a", now: now + .seconds(600)))
    }
}
