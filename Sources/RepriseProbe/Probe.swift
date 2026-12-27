import Foundation

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw ProbeError(reason) }
}

@main
struct RepriseProbe {
    @MainActor static func main() async {
        do {
            switch CommandLine.arguments.dropFirst().first {
            case "fixture-controller":
                try await WindowFixture.control()
            case "windows":
                try WindowFixture.run()
            case "switch":
                try SwitchFixture.run()
            case "placement":
                try PlacementFixture.run()
            case "edge":
                try await EdgeProbe.run()
            default:
                print("Usage: reprise-probe windows | switch | placement | edge")
                exit(64)
            }
        } catch {
            print("Probe failed: \(error)")
            exit(1)
        }
    }
}
