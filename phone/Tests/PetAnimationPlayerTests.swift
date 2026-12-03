import Foundation

@main
enum PetAnimationPlayerTests {
    static func main() throws {
        let frame: (Double, String) -> PetFrame = { duration, name in
            PetFrame(texture: name + ".png", durationMs: duration,
                     sourceSize: PetVector(1_000, 1_000), trimOffset: PetVector(0, 0))
        }
        let variable = PetAnimationSequence(id: "idle", clips: [
            PetClip(id: "idle", phase: .single, loop: true,
                    frames: [frame(100, "a"), frame(300, "b"), frame(200, "c")])
        ])
        let player = PetAnimationPlayer()
        player.play(variable, repeating: true)
        player.advance(by: 0.099)
        precondition(player.frame?.texture == "a.png")
        player.advance(by: 0.001)
        precondition(player.frame?.texture == "b.png", "Variable frame duration boundary")
        player.advance(by: 0.3)
        precondition(player.frame?.texture == "c.png")
        player.advance(by: 0.2)
        precondition(player.frame?.texture == "a.png", "Loop returns to the first frame")
        player.advance(by: 60_000.15)
        precondition(player.frame?.texture == "b.png", "Large elapsed intervals must not iterate every loop")

        let phased = PetAnimationSequence(id: "pat", clips: [
            PetClip(id: "pat", phase: .start, loop: false, frames: [frame(100, "start")]),
            PetClip(id: "pat", phase: .loop, loop: true, frames: [frame(200, "loop")]),
            PetClip(id: "pat", phase: .end, loop: false, frames: [frame(300, "end")])
        ])
        player.play(phased, repeating: false)
        player.advance(by: 0.1)
        precondition(player.phase == .loop)
        player.advance(by: 0.2)
        precondition(player.phase == .end)
        player.advance(by: 0.3)
        precondition(player.state == .finished && player.frame?.texture == "end.png")

        player.play(phased, repeating: true)
        player.advance(by: 0.15)
        player.requestFinish()
        player.advance(by: 0.15)
        precondition(player.phase == .end, "Finishing must exit Loop through End")
        player.advance(by: 0.3)
        precondition(player.state == .finished)

        let nonLoopingBody = PetAnimationSequence(id: "once", clips: [
            PetClip(id: "once", phase: .loop, loop: false, frames: [frame(100, "body")]),
            PetClip(id: "once", phase: .end, loop: false, frames: [frame(100, "end")])
        ])
        player.play(nonLoopingBody, repeating: true)
        player.advance(by: 10)
        precondition(player.state == .finished, "A Loop phase must respect loop=false")

        player.play(variable, repeating: true)
        player.advance(by: 15)
        precondition(player.state == .playing, "Held external states may repeat beyond one animation cycle")

        player.play(phased, repeating: true)
        player.requestFinish()
        player.advance(by: 0.1)
        precondition(player.phase == .end, "Finish during Start skips the repeating body")
        let generation = player.generation
        player.cancel()
        player.advance(by: 1_000)
        precondition(player.state == .cancelled && player.frame == nil && player.generation > generation)
        player.play(variable, repeating: false)
        player.advance(by: .infinity)
        player.advance(by: -.infinity)
        player.advance(by: -.nan)
        precondition(player.frame?.texture == "a.png", "Invalid clock input is ignored")

        if CommandLine.arguments.count > 1 {
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
            let manifest = try JSONDecoder().decode(PetManifest.self, from: Data(contentsOf: url))
            try manifest.validate()
            let grouped = Dictionary(grouping: manifest.clips, by: \.id)
            for (id, clips) in grouped {
                player.play(PetAnimationSequence(id: id, clips: clips), repeating: false)
                player.advance(by: clips.reduce(0) { $0 + $1.duration } + 0.1)
                precondition(player.state == .finished, "Actual action \(id) must terminate")
            }
            print("Validated \(manifest.clips.count) clips across \(grouped.count) real actions")
        }
        print("PetAnimationPlayer: variable timing, phases, finish, cancel, large gaps, invalid clocks passed")
    }
}
