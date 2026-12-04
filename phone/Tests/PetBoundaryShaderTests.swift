import Foundation
import SpriteKit

@main
@MainActor
enum PetBoundaryShaderTests {
    static func main() {
        let scene = PetScene(size: CGSize(width: 800, height: 400), resourceRoot: URL(fileURLWithPath: CommandLine.arguments[1]))
        scene.didMove(to: SKView(frame: CGRect(x: 0, y: 0, width: 800, height: 400)))
        func sprites(_ node: SKNode) -> [SKSpriteNode] {
            (node as? SKSpriteNode).map { [$0] } ?? node.children.flatMap { sprites($0) }
        }
        for action in ["bubbles", "clean", "bubbles", "water", "bubbles", "happy"] {
            scene.playPerformance(action)
            let rendered = sprites(scene).filter { $0.texture != nil }
            precondition(rendered.count == 1)
            precondition((rendered[0].shader != nil) == (action == "bubbles"), "Shader leaked across action: \(action)")
            scene.stopPerformance()
            precondition(sprites(scene).allSatisfy { $0.shader == nil }, "Cancel must restore ordinary rendering")
        }
        print("Bubble shader stays local to source bubble frames; clean, water, happy and cancellation restore normal rendering")
    }
}
