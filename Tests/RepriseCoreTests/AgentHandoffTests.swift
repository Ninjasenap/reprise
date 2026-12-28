import Foundation
import Testing
@testable import RepriseCore

struct AgentHandoffTests {
    private struct Exported: Decodable {
        struct Project: Decodable { let id: UUID; let name: String; let layout: String; let rows: Int; let heights: String; let zoneCount: Int }
        struct Window: Decodable { let id: UUID; let label: String }
        let version: Int
        let token: UUID
        let expires: Int
        let projects: [Project]
        let windows: [Window]
    }

    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let project = UUID()
    private let windows = [AgentHandoff.Window(id: UUID(), label: "Rapport"),
                           AgentHandoff.Window(id: UUID(), label: "Källor")]

    private func handoff() throws -> AgentHandoff {
        let template = try ZoneTemplate(name: "Private Template", widths: [26, 37, 37], rows: 2)
        return try AgentHandoff(workspaces: [
            .init(id: project, name: "Synthetic A", template: template),
            .init(id: UUID(), name: "Synthetic B", template: .preset(.halves))
        ], windows: windows, now: now)
    }

    private func exported(_ value: AgentHandoff) throws -> Exported {
        try JSONDecoder().decode(Exported.self, from: value.context())
    }

    private func reply(token: UUID, project: UUID, windows: String, version: String = "1", extra: String = "") -> Data {
        Data(#"{"version":\#(version),"token":"\#(token)","project":"\#(project)","windows":[\#(windows)]\#(extra)}"#.utf8)
    }

    private func item(_ id: UUID, _ zone: Int) -> String { #"{"id":"\#(id)","zone":\#(zone)}"# }

    @Test func exportsMinimalContextWithTemporaryProjectIDs() throws {
        let value = try handoff()
        let context = try exported(value)
        #expect(context.version == 1)
        #expect(context.token == value.token)
        #expect(context.expires == 1_000_900)
        #expect(context.projects.map(\.name) == ["Synthetic A", "Synthetic B"])
        #expect(context.projects.map(\.layout) == ["26/37/37", "50/50"])
        #expect(context.projects.map(\.rows) == [2, 1])
        #expect(context.projects.map(\.heights) == ["50/50|50/50|50/50", "100|100"])
        #expect(context.projects.map(\.zoneCount) == [6, 2])
        #expect(context.windows.map(\.label) == ["Rapport", "Källor"])
        let text = try value.prompt()
        #expect(!text.contains(project.uuidString))
        #expect(!text.contains("Private Template"))
        #expect(text.contains(value.token.uuidString))
    }

    @Test func resolvesTemporaryIDsAndZones() throws {
        let value = try handoff()
        let context = try exported(value)
        let data = reply(token: value.token, project: context.projects[0].id,
                         windows: item(windows[1].id, 6) + "," + item(windows[0].id, 1))
        let plan = try value.plan(data, now: now)
        #expect(plan.workspace.id == project)
        #expect(plan.assignments.map(\.window) == [windows[1].id, windows[0].id])
        #expect(plan.assignments.map(\.zone) == [5, 0])
    }

    @Test func rejectsMalformedOrOutOfScopeReplies() throws {
        let value = try handoff()
        let context = try exported(value)
        let first = context.projects[0].id, second = context.projects[1].id
        let good = item(windows[0].id, 1)
        let rejected = [
            Data(), Data("[]".utf8),
            reply(token: value.token, project: first, windows: good, version: "2"),
            reply(token: value.token, project: project, windows: good),
            reply(token: value.token, project: first, windows: item(UUID(), 1)),
            reply(token: value.token, project: first, windows: item(windows[0].id, 0)),
            reply(token: value.token, project: first, windows: item(windows[0].id, 7)),
            reply(token: value.token, project: second, windows: item(windows[0].id, 3)),
            reply(token: value.token, project: first, windows: good + "," + item(windows[0].id, 2)),
            reply(token: value.token, project: first, windows: good + "," + item(windows[1].id, 1)),
            reply(token: value.token, project: first, windows: good, extra: #","command":"open""#),
            reply(token: value.token, project: first, windows: good, extra: #","version":1"#),
            reply(token: value.token, project: first, windows: good)
                + Data(repeating: 32, count: AgentHandoff.maximumBytes)
        ]
        for data in rejected {
            #expect(throws: AgentHandoff.Failure.invalid) { try value.plan(data, now: now) }
        }
    }

    private func layout(_ widths: String, _ heights: String) -> String {
        #","layout":{"widths":"\#(widths)","heights":"\#(heights)"}"#
    }

    @Test func independentSplitsUseTheirExactZoneCount() throws {
        let template = try ZoneTemplate(name: "Private Template", widths: [26, 37, 37],
                                        heights: [[30, 70], [100], [20, 30, 50]])
        let value = try AgentHandoff(workspaces: [.init(id: project, name: "Synthetic A", template: template)],
                                     windows: windows, now: now)
        let context = try exported(value).projects[0]
        #expect(context.heights == "30/70|100|20/30/50")
        #expect(context.rows == 3)
        #expect(context.zoneCount == 6)
        #expect(try value.prompt().contains("hoppa över kolumner som saknar den raden"))

        // The last zone is the third one in the last column. A full 3 by 3 grid would have nine.
        let plan = try value.plan(reply(token: value.token, project: context.id,
                                        windows: item(windows[0].id, 6)), now: now)
        #expect(plan.workspace.template == template)
        #expect(plan.layout == nil)
        #expect(plan.assignments.map(\.zone) == [5])
        #expect(template.columnIndices[5] == 2)
        #expect(throws: AgentHandoff.Failure.invalid) {
            try value.plan(reply(token: value.token, project: context.id,
                                 windows: item(windows[0].id, 7)), now: now)
        }
    }

    @Test func switchOnlyPlansWorkWithAndWithoutCaptures() throws {
        let empty = try AgentHandoff(workspaces: [
            .init(id: project, name: "Synthetic A", template: .preset(.halves))
        ], windows: [], now: now)
        for value in [try handoff(), empty] {
            let first = try exported(value).projects[0].id
            let plan = try value.plan(reply(token: value.token, project: first, windows: ""), now: now)
            #expect(plan.workspace.id == project)
            #expect(plan.assignments.isEmpty)
            // A layout without windows would have no effect.
            #expect(throws: AgentHandoff.Failure.invalid) {
                try value.plan(reply(token: value.token, project: first, windows: "",
                                     extra: layout("40/60", "100|100")), now: now)
            }
        }
        let first = try exported(empty).projects[0].id
        #expect(throws: AgentHandoff.Failure.invalid) {
            try empty.plan(reply(token: empty.token, project: first, windows: item(windows[0].id, 1)), now: now)
        }
        let text = try empty.prompt()
        #expect(text.contains(#""windows":[]}"#))
        #expect(!text.contains(#""layout":{"#))
    }

    @Test func proposedLayoutReplacesTheZoneLimitForOnePlan() throws {
        let value = try handoff()
        let second = try exported(value).projects[1].id
        let extra = layout("40/60", "30/70|20/30/50")
        let plan = try value.plan(reply(token: value.token, project: second,
                                        windows: item(windows[0].id, 5), extra: extra), now: now)
        #expect(plan.layout?.widths == [40, 60])
        #expect(plan.layout?.heights == [[30, 70], [20, 30, 50]])
        #expect(plan.workspace.template == .preset(.halves))
        #expect(plan.assignments.map(\.zone) == [4])
        #expect(throws: AgentHandoff.Failure.invalid) {
            try value.plan(reply(token: value.token, project: second,
                                 windows: item(windows[0].id, 6), extra: extra), now: now)
        }
        // The saved percentages keep the saved layout.
        let same = try value.plan(reply(token: value.token, project: second, windows: item(windows[0].id, 1),
                                        extra: layout("50/50", "100|100")), now: now)
        #expect(same.layout == nil)
    }

    @Test func rejectsMalformedProposedLayouts() throws {
        let value = try handoff()
        let first = try exported(value).projects[0].id
        let rejected = [
            layout("40/50", "100|100"), layout("5/95", "100|100"), layout("100", "100"),
            layout("40,60", "100|100"), layout("40 / 60", "100|100"),
            layout("40/60", "100"), layout("40/60", "100|100|100"), layout("40/60", "100;100"),
            layout("40/60", "30/60|100"), layout("40/60", "30 / 70|100"), layout("40/60", "5/95|100"),
            #","layout":null"#, #","layout":"40/60""#, #","layout":{}"#,
            #","layout":{"widths":"40/60"}"#,
            #","layout":{"widths":[40,60],"heights":[[100],[100]]}"#,
            #","layout":{"widths":"40/60","heights":"100|100","name":"Ny"}"#,
            #","layout":{"widths":"40/60","widths":"40/60","heights":"100|100"}"#,
            layout("40/60", "100|100") + layout("40/60", "100|100")
        ]
        for extra in rejected {
            #expect(throws: AgentHandoff.Failure.invalid, "\(extra)") {
                try value.plan(reply(token: value.token, project: first,
                                     windows: item(windows[0].id, 1), extra: extra), now: now)
            }
        }
    }

    @Test func rejectsAnotherTokenAndExpiry() throws {
        let value = try handoff()
        let first = try exported(value).projects[0].id
        let good = item(windows[0].id, 1)
        #expect(throws: AgentHandoff.Failure.stale) {
            try value.plan(reply(token: UUID(), project: first, windows: good), now: now)
        }
        let data = reply(token: value.token, project: first, windows: good)
        #expect(throws: Never.self) { try value.plan(data, now: now.addingTimeInterval(899)) }
        for offset in [-1, 900] as [TimeInterval] {
            #expect(throws: AgentHandoff.Failure.expired) {
                try value.plan(data, now: now.addingTimeInterval(offset))
            }
        }
    }

    @Test func validatesLabels() {
        #expect(AgentHandoff.label("  Rapport ") == "Rapport")
        #expect(AgentHandoff.label(String(repeating: "a", count: 40)) != nil)
        for raw in ["", "   ", "a\nb", "a\u{202E}b", "\u{200B}", String(repeating: "a", count: 41)] {
            #expect(AgentHandoff.label(raw) == nil)
        }
    }
}
