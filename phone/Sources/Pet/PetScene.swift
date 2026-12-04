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
    var onRequestPerformance: ((String) -> Bool)?
    var onCancelPerformance: (() -> Void)?
    var onPerformanceState: ((String, Double, Double, Double, String) -> Void)?
    private(set) var performanceCatalog: PetPerformanceCatalog?
    private var performanceAction: PetPerformance?
    private var performanceElapsed = 0.0
    private var performanceOrigin = CGPoint.zero
    private var performanceFrame: PetFrame?
    private var performanceTexture: String?
    private var performanceEvents = Set<String>()
    private var performanceRemote = false
    private var performanceReserved = false
    private var localSuite: [String] = []
    private var dragPoint: CGPoint?
    private var pressedAt = 0.0
    private var pressedPoint: CGPoint?
    private var pressedRegion = "head"
    private var dragged = false
    private var dropX: CGFloat = 0.5
    var onPerformancePose: ((String, Double, Double, Double) -> Void)?

    private let player = PetAnimationPlayer()
    private let actor = SKNode()
    private let sprite = SKSpriteNode()
    // Source bubbles are baked into a fixed canvas. Fade only its top strip;
    // preserve opaque character pixels and leave feet / floor contact untouched.
    private lazy var bubbleEdgeShader = SKShader(source: """
        void main() {
            vec4 color = SKDefaultShading();
            float edge = smoothstep(0.0, 0.065, 1.0 - v_tex_coord.y);
            float opaqueCharacter = smoothstep(0.90, 0.99, color.a);
            // Overlapping bubbles can be opaque too. The outermost six source
            // pixels must always reach zero; the character begins below this strip.
            float border = smoothstep(0.0, 0.006, 1.0 - v_tex_coord.y);
            gl_FragColor = color * min(border, mix(edge, 1.0, opaqueCharacter));
        }
        """)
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
                if let catalog { performanceCatalog = try PetPerformanceCatalog.load(root: catalog.rootURL) }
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
        #if DEBUG
        if ProcessInfo.processInfo.environment["ROBOT_OFFLINE"] == "1",
           let action = ProcessInfo.processInfo.environment["ROBOT_TEST_PERFORMANCE"] {
            // Wait until the view has installed its offline connection callbacks.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self else { return }
                self.playPerformance(action, remote: true)
                if let time = ProcessInfo.processInfo.environment["ROBOT_TEST_TIME"], let seconds = Double(time), seconds.isFinite {
                    self.performanceElapsed = max(0, seconds); self.renderPerformance(); self.isPaused = true
                }
            }
        }
        #endif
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

    @discardableResult
    func preparePerformance(_ name: String) -> Bool {
        guard let action = performanceCatalog?.action(name), let catalog else { return false }
        for stage in action.stages {
            guard let clip = catalog.sequence(named: stage.asset)?.clip(stage.phase) else { return false }
            // Warm only the first source frame of each stage; the texture cache
            // remains bounded and the full pack is never decoded at once.
            if let frame = clip.frames.first { _ = try? catalog.texture(for: frame) }
        }
        return true
    }

    func requestPerformance(_ name: String) {
        if onRequestPerformance?(name) == true {
            performanceReserved = true; manualActivityActive = true; idleElapsed = 0
            return
        }
        if name == "all", let catalog = performanceCatalog {
            localSuite = catalog.all
            if !localSuite.isEmpty { playPerformance(localSuite.removeFirst(), remote: false) }
        } else { localSuite = []; playPerformance(name, remote: false) }
    }

    func positionContext() -> [String: Double] {
        ["width": Double(size.width), "height": Double(canvasHeight), "originX": Double(actor.position.x), "dropX": Double(dropX)]
    }

    func entryOffsetMs(_ name: String) -> Double {
        guard let approach = performanceCatalog?.action(name)?.approach else { return 0 }
        let destination = anchor(approach.anchor)
        // Same contact anchor, including height: being above the edge is not arrival.
        let tolerance = max(3, canvasHeight * 0.025)
        return hypot(actor.position.x-destination.x, actor.position.y-destination.y) <= tolerance ? approach.endMs : 0
    }

    func playPerformance(_ name: String, remote: Bool = true, startAtMs: Double? = nil) {
        guard preparePerformance(name), let action = performanceCatalog?.action(name) else { return }
        manualActivityActive = true
        performanceOrigin = actor.position
        performanceElapsed = (startAtMs ?? entryOffsetMs(name)) / 1000
        performanceEvents = Set(action.events.filter { $0.atMs < performanceElapsed * 1000 }.map { $0.id })
        performanceFrame = nil; performanceTexture = nil
        performanceRemote = remote
        performanceReserved = false
        performanceAction = action
        children.filter { $0.name == "edge-effect" }.forEach { $0.removeFromParent() }
        manualActivityActive = true; player.cancel(); lastUpdate = nil
        renderPerformance()
    }

    func freezePerformance() {
        performanceFrame = performanceFrame ?? player.frame
        performanceAction = nil; performanceReserved = true
        player.cancel(); manualActivityActive = true
        children.filter { $0.name == "edge-effect" }.forEach { $0.removeFromParent() }
    }

    func stopPerformance() {
        #if DEBUG
        // The offline snapshot launch has no live lease. Ignore the connection
        // object's initial reset while inspecting a fixed native source frame.
        if ProcessInfo.processInfo.environment["ROBOT_OFFLINE"] == "1",
           ProcessInfo.processInfo.environment["ROBOT_TEST_TIME"] != nil { return }
        #endif
        pressedPoint = nil; dragged = false
        guard performanceAction != nil || performanceFrame != nil || performanceReserved else { return }
        performanceReserved = false
        performanceAction = nil; performanceFrame = nil; performanceTexture = nil
        performanceEvents = []; localSuite = []
        children.filter { $0.name == "edge-effect" }.forEach { $0.removeFromParent() }
        setActivity(.idle)
    }

    func setActivity(_ activity: PetActivity) {
        if performanceAction != nil || performanceReserved {
            performanceReserved = false
            performanceAction = nil; performanceFrame = nil; performanceTexture = nil
            onCancelPerformance?()
        }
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
        if pressedPoint != nil, !dragged, ProcessInfo.processInfo.systemUptime - pressedAt >= 0.4 { beginDrag() }
        if performanceAction != nil {
            performanceElapsed += interval
            renderPerformance()
            return
        }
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
        } else if activity == .idle, !manualActivityActive, autonomyEnabled, attentionPoint == nil, externalActivity == nil {
            idleElapsed += interval
            if idleElapsed >= nextIdleDecision { chooseIdleActivity() }
        }
        onPerformancePose?(activity.rawValue, elapsedActivity, 0, 0)
        onPerformanceState?(activity.rawValue, elapsedActivity, 0, 0, "idle")
        publishStatus()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        // Pausing animation must leave the menu reachable.
        guard active else { onBackgroundTap?(); return }
        let point = touch.location(in: actor)
        guard loadError == nil, touchIsOnPet(point) else { onBackgroundTap?(); return }
        pressedAt = ProcessInfo.processInfo.systemUptime
        pressedPoint = touch.location(in: self); dragged = false
        let scale = canvasHeight / 1000
        let sourceY = (970 - point.y / scale) / 2
        pressedRegion = sourceY < 200 ? "head" : "body"
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let start = pressedPoint else { return }
        let p = touch.location(in: self)
        if !dragged, hypot(p.x-start.x, p.y-start.y) > 12 { beginDrag() }
        if dragged {
            dragPoint = CGPoint(x: min(size.width, max(0, p.x)), y: min(size.height, max(0, p.y)))
            dropX = min(0.8, max(0.2, p.x / max(1, size.width)))
            renderPerformance()
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard pressedPoint != nil else { return }
        pressedPoint = nil
        if dragged {
            dragged = false
            requestPerformance("put-down")
        } else { requestPerformance(pressedRegion == "head" ? "touch-head" : "touch-body") }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressedPoint = nil; dragged = false; onCancelPerformance?(); stopPerformance()
    }
    private func beginDrag() {
        guard let pressedPoint, !dragged else { return }
        dragged = true; dragPoint = pressedPoint
        dropX = min(0.8, max(0.2, pressedPoint.x / max(1, size.width)))
        // The director acquires a stationary lease. No gesture positions go to BLE.
        requestPerformance("drag")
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
        if performanceAction != nil { renderPerformance(); return }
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
        guard let frame = performanceFrame ?? player.frame, let pixelSize = catalog?.pixelSize(for: frame) else { return }
        sprite.shader = frame.texture.hasPrefix("textures/bubbles/") ? bubbleEdgeShader : nil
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
        guard let frame = performanceFrame ?? player.frame else { return false }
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
        let choice = options.randomElement() ?? .think
        if [.walkLeft, .walkRight, .happy].contains(choice) {
            requestPerformance(choice == .walkLeft ? "walk-left" : choice == .walkRight ? "walk-right" : "happy")
        } else { start(choice, autonomous: true) }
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
            message: loadError != nil ? "角色素材暂时不可用" : !active ? "已暂停" : catalog == nil ? "正在准备角色" : performanceAction?.label ?? activity.label,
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

extension PetScene {
    private func anchor(_ name: String) -> CGPoint {
        if name == "current" { return performanceOrigin }
        guard let data = performanceCatalog?.anchors[name] else { return performanceOrigin }
        let scale = canvasHeight / 1000
        var x = CGFloat(data[0]) * size.width, y = CGFloat(data[1]) * size.height
        if name == "drag", let dragPoint { x = dragPoint.x; y = dragPoint.y }
        if name == "drop-ground" { x = dropX * size.width }
        return CGPoint(x: x - (CGFloat(data[2])-500)*scale,
                       y: y - (970-CGFloat(data[3]))*scale)
    }
    private func renderPerformance() {
        guard let action = performanceAction, let catalog else { return }
        let ms = min(action.durationMs, performanceElapsed * 1000)
        guard let stage = action.stages.last(where: { ms >= $0.atMs }) else { return }
        let asset = action.id == "walk-center" && performanceOrigin.x > size.width / 2 ? "walk-left" : stage.asset
        guard let clip = catalog.sequence(named: asset)?.clip(stage.phase) else { return }
        let holding = action.id == "drag" && dragged
        let local = holding ? max(0, performanceElapsed*1000-stage.atMs)
                            : min(stage.durationMs - 0.0001, max(0, ms-stage.atMs))
        let clipMs = clip.duration * 1000
        var remaining = local.truncatingRemainder(dividingBy: clipMs)
        var frame = clip.frames.last!
        for candidate in clip.frames {
            if remaining < candidate.durationMs { frame = candidate; break }
            remaining -= candidate.durationMs
        }
        var u = min(1, max(0, (ms-stage.atMs)/stage.durationMs))
        if stage.easing == "smooth" { u = u*u*(3-2*u) }
        if stage.easing == "fall" { u *= u }
        let a = anchor(stage.start), b = anchor(stage.end)
        actor.position = CGPoint(x: a.x+(b.x-a.x)*u, y: a.y+(b.y-a.y)*u)
        if let baseline = stage.floorBaseline, baseline.count == 2 {
            actor.position.y += CGFloat(baseline[0]+(baseline[1]-baseline[0])*u-970) * canvasHeight/1000
        }
        performanceFrame = frame
        if performanceTexture != frame.texture {
            do { sprite.texture = try catalog.texture(for: frame); performanceTexture = frame.texture }
            catch { fail(error); onCancelPerformance?(); return }
        }
        sprite.isHidden = false; layoutSprite()
        for event in action.events where event.atMs <= ms && !performanceEvents.contains(event.id) {
            performanceEvents.insert(event.id)
            if ms-event.atMs < 150 { showBoundaryEffect(event) }
        }
        let finished = ms >= action.durationMs && !holding
        onPerformanceState?(action.id, ms/1000, action.target("roll", seconds: ms/1000),
                            action.target("pitch", seconds: ms/1000), finished ? "finished" : holding && ms >= action.durationMs ? "holding" : "playing")
        if finished && !performanceRemote {
            if !localSuite.isEmpty { playPerformance(localSuite.removeFirst(), remote: false) }
            else { stopPerformance() }
        }
        publishStatus()
    }
    private func showBoundaryEffect(_ event: PetPerformanceEvent) {
        guard event.kind == "edge-bubble" || event.kind == "glass-drop" else { return }
        let bubble = event.kind == "edge-bubble"
        // Boundary-only remnants: do not duplicate the bubbles/pool baked into PNGs.
        let radius: CGFloat = bubble ? 9 : 3
        let node = SKShapeNode(ellipseOf: CGSize(width: radius*2, height: bubble ? radius*2 : radius*3))
        node.name = "edge-effect"; node.zPosition = 10
        node.strokeColor = bubble ? .white.withAlphaComponent(0.6) : .cyan.withAlphaComponent(0.5)
        node.lineWidth = 1; node.fillColor = .clear
        let index = performanceEvents.count
        if bubble {
            // Continue above the PNG's bubble field, then burst on the window
            // edge. Do not draw another bubble over the baked-in source effects.
            node.position = CGPoint(x: actor.position.x + CGFloat((index%3)-1)*canvasHeight*0.2,
                                    y: min(size.height-20, actor.position.y + canvasHeight*0.99))
            addChild(node)
            let contact = CGPoint(x: min(size.width-10,max(10,node.position.x+24)), y: size.height-3)
            node.run(.sequence([.move(to: contact,duration: 0.55),
                .group([.scale(to:1.7,duration:0.2),.fadeOut(withDuration:0.2)]),.removeFromParent()]))
        } else {
            node.position = CGPoint(x: actor.position.x + CGFloat((index%3)-1)*30, y: 16)
            addChild(node)
            node.run(.sequence([.group([.moveBy(x:0,y:-13,duration:0.6),.fadeOut(withDuration:0.6)]),.removeFromParent()]))
        }
    }
}
