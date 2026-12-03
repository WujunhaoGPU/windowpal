import SpriteKit
import UIKit

/// Transparent VPet stage. Screen geometry, touch and animation stay on the phone.
/// There are deliberately no camera, microphone, network, or motor side effects.
@MainActor
final class PetScene: SKScene {
    private(set) var status = PetSceneStatus()
    var onStatusChange: ((PetSceneStatus) -> Void)? {
        didSet { onStatusChange?(status) }
    }
    var onBackgroundTap: (() -> Void)?
    var onPerformancePose: ((String, Double, Double, Double) -> Void)?

    private let player = PetAnimationPlayer()
    private let actor = SKNode()
    private let sprite = SKSpriteNode()
    private let failureLabel = SKLabelNode(fontNamed: "PingFangSC-Regular")
    private var catalog: PetAssetCatalog?
    private var resourceRoot: URL?
    private var activity: PetActivity = .idle
    private var active = true
    private var reducedMotion = false
    private var lastUpdate: TimeInterval?
    private var elapsedActivity: TimeInterval = 0
    private var renderedRevision: UInt64?
    private var nextIdleDecision: TimeInterval = 8
    private var idleElapsed: TimeInterval = 0
    private var activityWasAutonomous = false
    private var externalActivity: PetActivity?
    private var manualActivityActive = false
    private enum ClimbStage { case approaching, climbing }
    private var climbStage: ClimbStage?
    private var climbOnRight = false
    private var hasPlacedActor = false
    private var sceneIsConfigured = false
    private var loadError: String?
    private var attentionPoint: CGPoint?
    private let autonomyEnabled = ProcessInfo.processInfo.environment["ROBOT_PET_AUTONOMY"] != "0"
    private var memoryObserver: NSObjectProtocol?

    private var groundY: CGFloat { 0 }
    private var canvasHeight: CGFloat { max(1, min(size.height * 0.82, size.width * 0.90)) }
    private var footBaseline: CGFloat {
        // Sleep B is a lying pose (source bottom 960–962 / 1000). A and C
        // contain standing/transition poses and keep the shared standing baseline.
        activity == .sleep && player.phase == .loop ? 0.962 : 0.97
    }
    private var canvasWidth: CGFloat {
        guard let frame = player.frame else { return canvasHeight }
        return canvasHeight * frame.sourceSize.x / frame.sourceSize.y
    }
    private var sideInset: CGFloat {
        // Sleeping stretches almost across the source canvas; upright poses do not.
        let proportion: CGFloat = activity == .sleep ? 0.49 : 0.25
        return min(size.width / 2, canvasWidth * proportion)
    }
    private var climbContactX: CGFloat {
        // VPet vup.lps: Left LocateLength=145, Right=185 in a 500-wide canvas.
        let contact = climbOnRight ? size.width - canvasWidth * 0.13 : canvasWidth * 0.21
        return min(max(0, contact), size.width)
    }
    private var climbStandingX: CGFloat {
        // A/C extend to x=160/840 in the 1000px canvas. Keep those standing
        // and release poses inside the screen; LocateLength applies only to B.
        climbOnRight ? size.width - canvasWidth * 0.35 : canvasWidth * 0.35
    }
    private var climbRise: CGFloat {
        max(0, min(40, size.height - groundY - canvasHeight * 0.97 - 12))
    }

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
    }

    convenience init(size: CGSize, resourceRoot: URL) {
        self.init(size: size)
        self.resourceRoot = resourceRoot
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        scaleMode = .resizeFill
        backgroundColor = .clear
    }

    override func didMove(to view: SKView) {
        view.isOpaque = false
        view.backgroundColor = .clear
        backgroundColor = .clear
        isUserInteractionEnabled = true
        lastUpdate = nil
        configureScene()
        if catalog == nil {
            do {
                catalog = try PetAssetCatalog(rootURL: resourceRoot)
                loadError = nil
                start(activity, autonomous: false, external: !manualActivityActive && activity == externalActivity)
            } catch {
                fail(error)
            }
        }
        layoutStage()
        if memoryObserver == nil {
            memoryObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.catalog?.purgeTextures() }
            }
        }
        isPaused = !active
        publishStatus()
    }

    override func willMove(from view: SKView) {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        memoryObserver = nil
        lastUpdate = nil
        catalog?.purgeTextures()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        let fraction = oldSize.width > 0 ? actor.position.x / oldSize.width : 0.5
        if hasPlacedActor { actor.position.x = size.width * fraction }
        layoutStage()
    }

    func preparePerformance(_ name: String) {
        guard let activity = PetActivity.parse(name), let catalog,
              let sequence = catalog.sequence(named: activity.assetID) else { return }
        // Decode the reusable cycle before the motor is armed, keeping the existing cache budget.
        let frames = (sequence.clip(.loop) ?? sequence.clip(.single))?.frames ?? []
        for frame in frames { _ = try? catalog.texture(for: frame) }
    }

    func setActivity(_ activity: PetActivity) {
        let chosen: PetActivity
        if reducedMotion && [.walkLeft, .walkRight, .climb].contains(activity) {
            chosen = .idle
        } else {
            chosen = activity
        }
        manualActivityActive = chosen != .idle
        start(chosen, autonomous: false)
    }

    func setActivity(_ rawValue: String) {
        guard let activity = PetActivity.parse(rawValue) else { return }
        setActivity(activity)
    }

    /// Keeps the latest Mac state pending while a user-owned action is running.
    func setExternalActivity(_ value: PetActivity?) {
        let next = value == .idle ? nil : value
        guard next != externalActivity else { return }
        externalActivity = next
        guard !manualActivityActive else { return }
        resumeBackgroundActivity()
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        // Rebase the next update rather than consuming time spent in the background.
        lastUpdate = nil
        isPaused = !value
        publishStatus()
    }

    func setReducedMotion(_ value: Bool) {
        guard reducedMotion != value else { return }
        reducedMotion = value
        if value && [.walkLeft, .walkRight, .climb].contains(activity) {
            resumeBackgroundActivity()
        }
        publishStatus()
    }

    /// A normalized [-1, 1] screen point, matching FrontCamera, not eye-gaze data.
    /// This initial asset set has no independent pupils, so attention selects a
    /// listening pose instead of moving the whole character to imitate eye motion.
    func setAttention(_ point: CGPoint?) {
        attentionPoint = point.flatMap {
            guard $0.x.isFinite, $0.y.isFinite else { return nil }
            return CGPoint(x: min(1, max(-1, $0.x)), y: min(1, max(-1, $0.y)))
        }
        guard externalActivity == nil, !manualActivityActive else { return }
        if attentionPoint != nil && activity == .idle { start(.listen, autonomous: false) }
        if attentionPoint == nil && activity == .listen { start(.idle, autonomous: false) }
    }

    func attention(_ point: CGPoint?) { setAttention(point) }

    override func update(_ currentTime: TimeInterval) {
        guard active, catalog != nil, loadError == nil else { lastUpdate = nil; return }
        guard let previous = lastUpdate else { lastUpdate = currentTime; return }
        lastUpdate = currentTime
        let interval = max(0, currentTime - previous)
        // A foreground stall is treated as a pause; never jump across the room on return.
        guard interval.isFinite, interval <= 0.5 else { return }
        elapsedActivity += interval
        player.advance(by: interval)
        moveActor(by: interval)
        if [.walkLeft, .walkRight].contains(activity), elapsedActivity >= 3 {
            player.requestFinish()
        }
        if activity == .sleep, activityWasAutonomous, elapsedActivity >= 10 {
            player.requestFinish()
        }
        if activity == .ropeSkipping, elapsedActivity >= 4.0 { player.requestFinish() }
        if activity == .happy, externalActivity == nil, elapsedActivity >= 4.0 { player.requestFinish() }
        renderFrameIfNeeded()
        guard loadError == nil else { return }
        if player.state == .finished {
            if climbStage == .approaching { beginClimbing() }
            else { resumeBackgroundActivity() }
        } else if activity == .idle, autonomyEnabled, attentionPoint == nil, externalActivity == nil {
            idleElapsed += interval
            if idleElapsed >= nextIdleDecision { chooseIdleActivity() }
        }
        let head = [0.0, 5.44, 10.4, 10.4, 5.44, 0, -2.27, -7.78, -9.42, -9.42, -9.42, -2.27, 0]
        let roll = activity == .happy && head.indices.contains(player.frameIndex) ? head[player.frameIndex] : 0
        var pitch = 0.0
        if activity == .ropeSkipping {
            let landings = [1.125,1.75,2.25,2.625,3.25,3.75,4.125,4.75,5.625]
            for landing in landings {
                let t = (elapsedActivity-landing)/0.3
                if t >= 0 && t <= 1 {
                    let u = t < 0.23 ? t/0.23 : (1-t)/0.77
                    pitch = max(pitch, 3*u*u*(3-2*u))
                }
            }
        }
        onPerformancePose?(activity.rawValue, elapsedActivity, roll, pitch)
        publishStatus()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: actor)
        guard loadError == nil, touchIsOnPet(point) else {
            onBackgroundTap?()
            return
        }
        guard active else { return }
        setActivity(.touch)
    }

    private func configureScene() {
        guard !sceneIsConfigured else { return }
        sceneIsConfigured = true
        sprite.anchorPoint = .zero
        actor.addChild(sprite)
        addChild(actor)
        failureLabel.fontSize = 16
        failureLabel.fontColor = UIColor.secondaryLabel
        failureLabel.numberOfLines = 2
        failureLabel.verticalAlignmentMode = .center
        failureLabel.isHidden = true
        addChild(failureLabel)
    }

    private func layoutStage() {
        guard sceneIsConfigured else { return }
        failureLabel.position = CGPoint(x: size.width / 2, y: size.height / 2)
        failureLabel.preferredMaxLayoutWidth = max(20, size.width - 40)
        if !hasPlacedActor {
            actor.position = CGPoint(x: size.width / 2, y: groundY)
            hasPlacedActor = true
        }
        actor.position.x = boundedX(actor.position.x)
        actor.position.y = groundY
        if climbStage == .climbing { updateClimbPose() }
        layoutSprite()
    }

    private func start(_ requested: PetActivity, autonomous: Bool, external: Bool = false) {
        activity = requested
        activityWasAutonomous = autonomous
        climbStage = nil
        elapsedActivity = 0
        idleElapsed = 0
        nextIdleDecision = Double.random(in: 7...12)
        player.cancel()
        renderedRevision = nil
        guard let catalog else { publishStatus(); return }
        do {
            if requested == .climb {
                climbOnRight = actor.position.x > size.width / 2
                climbStage = .approaching
            }
            let id = requested == .climb ? (climbOnRight ? "walk-right" : "walk-left") : requested.assetID
            let sequence = try catalog.sequenceOrIdle(named: id)
            if sequence.id == "idle" && id != "idle" {
                activity = .idle
                climbStage = nil
                manualActivityActive = false
            }
            let repeating = external || [.idle, .walkLeft, .walkRight, .sleep, .listen, .climb, .happy, .ropeSkipping].contains(activity)
            player.play(sequence, repeating: repeating)
            actor.position.x = boundedX(actor.position.x)
            actor.position.y = groundY
            sprite.isHidden = false
            renderFrameIfNeeded()
            publishStatus()
        } catch {
            fail(error)
        }
    }

    private func renderFrameIfNeeded() {
        guard renderedRevision != player.revision, let frame = player.frame, let catalog else { return }
        do {
            sprite.texture = try catalog.texture(for: frame)
            renderedRevision = player.revision
            layoutSprite()
        } catch { fail(error) }
    }

    private func layoutSprite() {
        guard let frame = player.frame, let pixelSize = catalog?.pixelSize(for: frame) else { return }
        let scale = canvasHeight / frame.sourceSize.y
        sprite.size = CGSize(width: pixelSize.width * scale, height: pixelSize.height * scale)
        // Fixed pose/phase baselines preserve the original canvas coordinates.
        // Do not center each frame by its alpha bounds: that makes feet and hands slide.
        let baseline = frame.sourceSize.y * footBaseline
        sprite.position = CGPoint(
            x: (-frame.sourceSize.x / 2 + frame.trimOffset.x) * scale,
            y: (baseline - frame.trimOffset.y - pixelSize.height) * scale
        )
    }

    private func boundedX(_ value: CGFloat) -> CGFloat {
        let left = climbStage != nil ? min(sideInset, canvasWidth * 0.21) : sideInset
        let right = climbStage != nil ? max(size.width - sideInset, size.width - canvasWidth * 0.13) : size.width - sideInset
        return min(max(value, left), max(left, right))
    }

    private func moveActor(by interval: TimeInterval) {
        guard !reducedMotion else { return }
        if climbStage == .climbing { updateClimbPose(); return }
        guard player.phase == .loop else { return }
        if climbStage == .approaching {
            let difference = climbStandingX - actor.position.x
            let travel = min(80, canvasHeight * 0.38) * interval
            if abs(difference) <= travel {
                actor.position.x = climbStandingX
                player.requestFinish()
            } else {
                actor.position.x += difference < 0 ? -travel : travel
            }
            return
        }
        if activity == .walkLeft || activity == .walkRight {
            let direction: CGFloat = activity == .walkLeft ? -1 : 1
            let destination = actor.position.x + direction * min(60, canvasHeight * 0.28) * interval
            actor.position.x = boundedX(destination)
            if actor.position.x != destination { player.requestFinish() }
        }
    }

    private func beginClimbing() {
        guard let sequence = catalog?.sequence(named: climbOnRight ? "climb-right" : "climb-left") else {
            resumeBackgroundActivity()
            return
        }
        climbStage = .climbing
        elapsedActivity = 0
        actor.position.x = climbStandingX
        player.play(sequence, repeating: false)
        renderedRevision = nil
        renderFrameIfNeeded()
    }

    private func updateClimbPose() {
        guard let clip = player.currentClip, clip.duration > 0 else { return }
        let progress = min(1, max(0, player.elapsedInClip / clip.duration))
        switch clip.phase {
        case .start:
            actor.position = CGPoint(x: climbStandingX, y: groundY)
        case .loop:
            // Approach/release while the wall-gripping pose is visible, so A/C
            // never inherit a contact coordinate that would cut off the face.
            let transition = min(0.15, clip.duration / 3)
            let approach = min(1, player.elapsedInClip / transition)
            let retreat = min(1, max(0, (player.elapsedInClip - clip.duration + transition) / transition))
            let contactWeight = min(approach, 1 - retreat)
            actor.position = CGPoint(x: climbStandingX + (climbContactX - climbStandingX) * contactWeight,
                                     y: groundY + climbRise * progress)
        case .end:
            // C releases the hands; gravity-like easing brings the feet to the floor.
            actor.position = CGPoint(x: climbStandingX,
                                     y: groundY + climbRise * (1 - progress * progress))
        case .single:
            actor.position.y = groundY
        }
    }

    private func resumeBackgroundActivity() {
        manualActivityActive = false
        if let externalActivity { start(externalActivity, autonomous: false, external: true) }
        else if attentionPoint != nil { start(.listen, autonomous: false) }
        else { start(.idle, autonomous: false) }
    }

    private func touchIsOnPet(_ point: CGPoint) -> Bool {
        guard let frame = player.frame else { return false }
        let logical = catalog?.manifest.coordinateSystem?.logicalSize ?? PetVector(500, 500)
        let scale = canvasHeight / frame.sourceSize.y
        guard scale > 0 else { return false }
        let sourceX = point.x / scale + frame.sourceSize.x / 2
        let sourceY = frame.sourceSize.y * footBaseline - point.y / scale
        let logicalPoint = CGPoint(x: sourceX * logical.x / frame.sourceSize.x,
                                   y: sourceY * logical.y / frame.sourceSize.y)
        if let regions = catalog?.manifest.hitRegions {
            return regions.values.contains { values in
                values.count == 4 && CGRect(x: values[0], y: values[1], width: values[2], height: values[3]).contains(logicalPoint)
            }
        }
        return CGRect(x: -canvasWidth * 0.25, y: 0, width: canvasWidth * 0.5, height: canvasHeight).contains(point)
    }

    private func chooseIdleActivity() {
        let options: [PetActivity] = reducedMotion ? [.think, .happy, .sleep] : [.walkLeft, .walkRight, .think, .happy, .sleep]
        start(options.randomElement() ?? .think, autonomous: true)
    }

    private func fail(_ error: Error) {
        loadError = error.localizedDescription
        player.cancel()
        sprite.isHidden = true
        failureLabel.text = "角色素材暂时不可用\n请检查角色资源包"
        failureLabel.isHidden = false
        publishStatus()
    }

    private func publishStatus() {
        let next = PetSceneStatus(
            state: loadError != nil ? .failed : !active ? .paused : catalog == nil ? .loading : .playing,
            activity: activity,
            message: loadError != nil ? "角色素材暂时不可用" : !active ? "已暂停" : catalog == nil ? "正在准备角色" : activity.label,
            phase: player.phase?.rawValue,
            isActive: active,
            isReducedMotion: reducedMotion,
            resourceError: loadError,
            loadedClipCount: catalog?.clipCount ?? 0
        )
        guard next != status else { return }
        status = next
        onStatusChange?(next)
    }
}
