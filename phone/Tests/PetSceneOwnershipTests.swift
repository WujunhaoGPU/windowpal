import Foundation
import SpriteKit

/// Standalone iOS-simulator executable; exercises the actual PetScene public API.
@main
enum PetSceneOwnershipTests {
    @MainActor
    static func main() {
        let scene = PetScene(size: CGSize(width: 800, height: 400))
        scene.setExternalActivity(.happy)
        scene.setActivity(.sleep)
        scene.setActive(false)
        scene.setExternalActivity(nil)
        precondition(scene.status.activity == .sleep, "Background disconnect cancelled manual sleep")
        scene.setActive(true)
        scene.setExternalActivity(.think)
        precondition(scene.status.activity == .sleep, "Reconnect cancelled manual sleep")
        scene.setAttention(CGPoint(x: 0, y: 0))
        precondition(scene.status.activity == .sleep, "Presence update cancelled manual sleep")
        scene.setActivity(.happy)
        precondition(scene.status.activity == .happy, "A new user action must replace manual sleep")
        scene.setExternalActivity(.listen)
        precondition(scene.status.activity == .happy, "External state interrupted a finite manual action")
        scene.setActivity(.idle)
        scene.setExternalActivity(nil)
        scene.setExternalActivity(.think)
        precondition(scene.status.activity == .think, "External state did not resume after manual release")
        print("PetScene: manual sleep survives background/reconnect; new user action replaces it; external state resumes after release")
    }
}
