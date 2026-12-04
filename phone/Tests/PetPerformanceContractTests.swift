import Foundation
@main enum PetPerformanceContractTests {
    struct Sample: Decodable {let id: String;let t: Double;let roll: Double;let pitch: Double}
    static func main() throws {
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let catalog=try PetPerformanceCatalog.load(root:root)
        let samples=try JSONDecoder().decode([Sample].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2])))
        for s in samples {
            let action=catalog.action(s.id)!
            precondition(abs(action.target("roll",seconds:s.t)-s.roll)<1e-8, "Swift/JS roll disagreement: \(s.id)")
            precondition(abs(action.target("pitch",seconds:s.t)-s.pitch)<1e-8,"Swift/JS pitch disagreement: \(s.id)")
        }
        print("\(samples.count) Swift/JS shared timeline samples match across \(catalog.actions.count) actions")
    }
}
