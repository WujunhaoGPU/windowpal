import Foundation
import SpriteKit

@main
@MainActor
enum PetSceneTransitionTests {
    static func main() {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let scene = PetScene(size: CGSize(width: 800, height: 400), resourceRoot: root)
        scene.didMove(to: SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 400)))
        precondition(scene.performanceCatalog != nil)
        var progress = 0.0
        scene.onPerformanceState = { _, time, _, _, _ in progress = time }
        func finish(_ action: String) {
            scene.playPerformance(action)
            scene.update(1)
            let duration = scene.performanceCatalog!.action(action)!.durationMs / 1000
            for i in 1...Int(ceil(duration * 20) + 2) { scene.update(1 + Double(i) / 20) }
            scene.stopPerformance()
        }
        for side in ["right", "left"] {
            finish("walk-\(side)")
            for action in scene.performanceCatalog!.actions where action.approach?.anchor == "\(side)-ground" {
                let name = action.id
                precondition(scene.entryOffsetMs(name) == action.approach!.endMs, name)
            }
            let other = side == "right" ? "left" : "right"
            precondition(scene.entryOffsetMs("hide-\(other)") == 0)
            scene.playPerformance("hide-\(side)")
            precondition(progress == scene.performanceCatalog!.action("hide-\(side)")!.approach!.endMs / 1000)
            scene.stopPerformance()
        }
        for side in ["left", "right"] {
            finish("walk-\(side)")
            let start = scene.positionContext()["originX"]!
            precondition((side == "left" && start < 400) || (side == "right" && start > 400))
            scene.playPerformance("walk-center")
            scene.update(1)
            for i in 1...31 { scene.update(1 + Double(i) / 20) }
            let halfway = scene.positionContext()["originX"]!
            precondition(abs(halfway - 400) < abs(start - 400), "Center walk must approach center")
            for i in 32...70 { scene.update(1 + Double(i) / 20) }
            precondition(abs(scene.positionContext()["originX"]! - 400) < 0.01)
            scene.stopPerformance()
        }
        finish("walk-right")
        scene.playPerformance("climb-right")
        scene.update(1)
        for i in 1...40 { scene.update(1 + Double(i) / 20) }
        precondition(scene.entryOffsetMs("hide-right") == 0, "A high wall position is not ground arrival")
        print("PetScene transition checks passed: both edges, six approach families, opposite edge, immediate hide entry, height distinction")
    }
}
