import SpriteKit
import SwiftUI

@MainActor
private final class PetWindowModel: ObservableObject {
    let scene = PetScene(size: CGSize(width: 640, height: 280))
    @Published private(set) var status: PetSceneStatus
    private var walkRight = true

    init() {
        status = scene.status
        scene.scaleMode = .resizeFill
        scene.backgroundColor = .clear
        scene.onStatusChange = { [weak self] status in
            // SpriteKit can attach the scene during a SwiftUI view update.
            DispatchQueue.main.async { [weak self] in self?.status = status }
        }
    }

    func walk() {
        scene.requestPerformance(walkRight ? "walk-right" : "walk-left")
        walkRight.toggle()
    }

    func receive(_ state: RobotState) {
        switch state {
        case .idle: scene.setExternalActivity(nil)
        case .working: scene.setExternalActivity(.think)
        case .happy: scene.setExternalActivity(.happy)
        case .attention: scene.setExternalActivity(.listen)
        case .error: scene.setExternalActivity(.think)
        }
    }
}

struct PetWindowView: View {
    @StateObject private var pet = PetWindowModel()
    @StateObject private var link = RobotConnection()
    @State private var camera = FrontCamera()
    @StateObject private var performanceLink = PetPerformanceLink()
    @State private var settings = ProcessInfo.processInfo.arguments.contains("--settings")
    @State private var actions = false
    @State private var openSettingsAfterMenu = false
    @State private var paused = false
    @State private var foreground = false
    @State private var cameraStatus = "未启动"
    @AppStorage("tracking") private var tracking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let trackingDisabledForLaunch = ProcessInfo.processInfo.environment["ROBOT_TRACKING"] == "0"

    private var activityLabel: String { paused ? "已暂停" : pet.status.message }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SpriteView(scene: pet.scene, preferredFramesPerSecond: reduceMotion ? 12 : 30,
                       options: [.allowsTransparency])
                .ignoresSafeArea()
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("pet.stage")
                .accessibilityLabel("VPet 桌宠")
                .accessibilityValue(activityLabel)
                .accessibilityHint("轻点角色可以摸摸，轻点空白处打开互动菜单")
                .accessibilityAction { actions = true }
                .accessibilityAction(named: "打开互动菜单") { actions = true }
                .accessibilityAction(named: "摸摸") {
                    if !paused { pet.scene.requestPerformance("touch-head") }
                }
            if let error = pet.status.resourceError {
                VStack(spacing: 16) {
                    Text("角色素材暂时无法打开").font(.headline)
                    Text(error).font(.callout)
                    Button("打开菜单") { actions = true }
                }
                .padding(24).foregroundStyle(.white)
                .accessibilityIdentifier("pet.resourceError")
            }
        }
        .background(OrientationReader(onChange: camera.setOrientation))
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            let actionsBinding = $actions
            let foregroundBinding = $foreground
            let trackingBinding = $tracking
            let cameraStatusBinding = $cameraStatus
            let trackingDisabled = trackingDisabledForLaunch
            performanceLink.onFreeze = { [weak scene = pet.scene] in scene?.freezePerformance() }
            performanceLink.onPrepare = { [weak scene = pet.scene] action in scene?.preparePerformance(action) ?? false }
            performanceLink.onPositionContext = { [weak scene = pet.scene] in scene?.positionContext() ?? [:] }
            performanceLink.onEntryOffset = { [weak scene = pet.scene] action in scene?.entryOffsetMs(action) ?? 0 }
            performanceLink.onPlay = { [weak scene = pet.scene] action, entry in scene?.playPerformance(action, startAtMs: entry) }
            performanceLink.onStop = { [weak scene = pet.scene] in scene?.stopPerformance() }
            pet.scene.onPerformanceState = { [weak performanceLink] activity, progress, roll, pitch, state in
                performanceLink?.setPose(activity, progress, roll, pitch, state)
            }
            pet.scene.onRequestPerformance = { [weak performanceLink] action in performanceLink?.request(action) ?? false }
            pet.scene.onCancelPerformance = { [weak performanceLink] in performanceLink?.cancel() }
            pet.scene.onBackgroundTap = { actionsBinding.wrappedValue = true }
            camera.report = { [weak scene = pet.scene, weak connection = link] point in
                guard foregroundBinding.wrappedValue, trackingBinding.wrappedValue,
                      !trackingDisabled, let connection else { return }
                if connection.state != .working { scene?.setAttention(point) }
                connection.sendFace(point)
            }
            camera.reportStatus = { cameraStatusBinding.wrappedValue = $0 }
            pet.scene.setReducedMotion(reduceMotion)
            synchronizeActivity()
        }
        .onDisappear {
            pet.scene.onBackgroundTap = nil
            camera.report = nil
            camera.reportStatus = nil
            pet.scene.setActive(false)
            performanceLink.setActive(false, address: link.address, token: link.token)
            camera.setActive(false)
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            foreground = phase == .active
            UIApplication.shared.isIdleTimerDisabled = foreground
            if foreground { link.connect() } else { link.disconnect() }
            synchronizeActivity()
        }
        .onChange(of: reduceMotion) { _, value in pet.scene.setReducedMotion(value) }
        .onChange(of: paused) { _, _ in synchronizeActivity() }
        .onChange(of: settings) { _, _ in synchronizeActivity() }
        .onChange(of: actions) { _, open in
            if open { performanceLink.cancel() }
            synchronizeActivity()
        }
        .onChange(of: openSettingsAfterMenu) { _, _ in synchronizeActivity() }
        .onChange(of: tracking) { _, enabled in
            if !enabled || trackingDisabledForLaunch {
                pet.scene.setAttention(nil)
                link.sendFace(nil)
            }
            synchronizeActivity()
        }
        .onChange(of: link.state) { _, value in pet.receive(value) }
        .sheet(isPresented: $settings) {
            ConnectionSettings(link: link, tracking: $tracking, cameraStatus: cameraStatus)
        }
        .sheet(isPresented: $actions, onDismiss: {
            if openSettingsAfterMenu {
                settings = true
                openSettingsAfterMenu = false
            }
        }) {
            PetInteractionMenu(activityLabel: activityLabel, paused: paused,
                performances: pet.scene.performanceCatalog?.actions.filter { $0.hidden != true } ?? [],
                linkStatus: performanceLink.status,
                perform: { name in
                    paused = false; pet.scene.requestPerformance(name); actions = false
                }, stop: { performanceLink.cancel(emergency: true); pet.scene.stopPerformance(); actions = false }, select: { activity in
                paused = false
                if activity == .touch { pet.scene.requestPerformance("touch-head") }
                else { performanceLink.cancel(); pet.scene.setActivity(activity) }
                actions = false
            }, walk: {
                paused = false
                pet.walk()
                actions = false
            }, togglePause: {
                paused.toggle()
                actions = false
            }, openSettings: {
                openSettingsAfterMenu = true
                actions = false
            })
        }
    }

    private func synchronizeActivity() {
        let stageActive = foreground && !paused && !settings && !actions && !openSettingsAfterMenu
        pet.scene.setActive(stageActive)
        performanceLink.setActive(foreground && !settings, address: link.address, token: link.token)
        camera.setActive(stageActive && tracking && !trackingDisabledForLaunch)
    }
}

private struct PetInteractionMenu: View {
    let activityLabel: String
    let paused: Bool
    let performances: [PetPerformance]
    let linkStatus: String
    let perform: (String) -> Void
    let stop: () -> Void
    let select: (PetActivity) -> Void
    let walk: () -> Void
    let togglePause: () -> Void
    let openSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    private let choices: [(PetActivity, String, String)] = [
        (.idle, "待机", "sun.max"), (.sleep, "睡觉", "moon"),
        (.think, "思考", "ellipsis.bubble")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { select(.touch) } label: {
                        Label("摸摸", systemImage: "hand.draw").frame(minHeight: 44)
                    }.accessibilityIdentifier("pet.touch")
                    Button(action: walk) {
                        Label("四处走走", systemImage: "figure.walk").frame(minHeight: 44)
                    }.accessibilityIdentifier("pet.walk")
                    ForEach(choices, id: \.0) { activity, title, symbol in
                        Button { select(activity) } label: {
                            Label(title, systemImage: symbol).frame(minHeight: 44)
                        }.accessibilityIdentifier("pet.action." + activity.rawValue)
                    }
                } header: {
                    Text(activityLabel).accessibilityIdentifier("pet.status")
                }
                Section("完整演示") {
                    Text(linkStatus).foregroundStyle(.secondary)
                    Button("全部动作依次演示") { perform("all") }.accessibilityIdentifier("pet.performance.all")
                    Button("立即停止", role: .destructive, action: stop).accessibilityIdentifier("pet.performance.stop")
                }
                ForEach(Array(Set(performances.map(\.group))).sorted(), id: \.self) { group in
                    Section([0:"串联演示",1:"左右爬墙",2:"顶部攀爬",3:"下落站稳",4:"走路与快走",5:"躲藏与探出",6:"跳绳",7:"蹲坐与起身",8:"打扫",9:"玩水与泡泡",10:"触摸回应",11:"提起与放下",12:"开心与音乐"][group] ?? "互动") {
                        ForEach(performances.filter { $0.group == group }, id: \.id) { action in
                            Button(action.label) { perform(action.id) }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("pet.performance." + action.id)
                        }
                    }
                }
                Section {
                    Button(action: togglePause) {
                        Label(paused ? "继续活动" : "暂停活动", systemImage: paused ? "play.fill" : "pause.fill")
                            .frame(minHeight: 44)
                    }.accessibilityIdentifier("pet.pause")
                    Button(action: openSettings) {
                        Label("连接设置", systemImage: "gearshape").frame(minHeight: 44)
                    }.accessibilityIdentifier("pet.settings")
                }
            }
            .navigationTitle("一起做点什么").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("停止", role: .destructive, action: stop).accessibilityIdentifier("pet.stop")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("回到窗口") { dismiss() }.accessibilityIdentifier("pet.dismiss")
                }
            }
        }
    }
}

private struct ConnectionSettings: View {
    @ObservedObject var link: RobotConnection
    @Binding var tracking: Bool
    let cameraStatus: String
    @State private var address: String
    @State private var token: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(link: RobotConnection, tracking: Binding<Bool>, cameraStatus: String) {
        self.link = link
        self._tracking = tracking
        self.cameraStatus = cameraStatus
        _address = State(initialValue: link.address)
        _token = State(initialValue: link.token)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac 连接") {
                    TextField("WebSocket 地址", text: $address)
                        .textContentType(.URL).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("WebSocket 地址")
                    SecureField("配对令牌", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    LabeledContent("连接状态", value: link.status)
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Toggle("使用前置摄像头", isOn: $tracking)
                    LabeledContent("相机", value: cameraStatus)
                } header: { Text("前摄检测") } footer: {
                    Text("仅在手机本地检测人脸位置，不上传画面。独立眼神动作和云台跟随将在后续接入。")
                }
                Section("角色来源") {
                    Link("VPet · 虚拟桌宠模拟器", destination: URL(string: "https://github.com/LorisYounger/VPet")!)
                    Text("使用 VPet 原版角色动画。感谢作者和画师；素材来源及授权随应用保留。")
                        .font(.footnote).foregroundStyle(.secondary)
                    NavigationLink("素材授权说明") { PetCreditsView() }
                }
            }
            .navigationTitle("连接设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("连接") {
                        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard RobotConnection.url(address) != nil else {
                            error = "请输入以 ws:// 或 wss:// 开头、以 /face 结尾的 Mac 地址。"
                            return
                        }
                        guard !token.isEmpty else { error = "请输入 Mac 上的配对令牌。"; return }
                        if link.configure(address: address, token: token) { dismiss() }
                        else { error = "无法保存配对令牌，请重试。" }
                    }
                }
            }
        }
    }
}

private struct PetCreditsView: View {
    private var credits: String {
        let root = Bundle.main.resourceURL?.appendingPathComponent("VPet")
        for name in ["ATTRIBUTION.md", "LICENSE.md", "LICENSE.txt", "SOURCE.md"] {
            if let url = root?.appendingPathComponent(name), let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        }
        return "角色与原始动画来自 LorisYounger/VPet。代码 Apache-2.0；动画使用遵循 VPet README 的独立授权条款。来源：https://github.com/LorisYounger/VPet"
    }
    var body: some View {
        ScrollView {
            Text(credits).font(.callout).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
        }
        .navigationTitle("素材授权说明").navigationBarTitleDisplayMode(.inline)
    }
}

private struct OrientationReader: UIViewRepresentable {
    let onChange: (UIInterfaceOrientation) -> Void
    func makeUIView(context: Context) -> OrientationView {
        let view = OrientationView()
        view.onChange = onChange
        return view
    }
    func updateUIView(_ uiView: OrientationView, context: Context) {}
    final class OrientationView: UIView {
        var onChange: ((UIInterfaceOrientation) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            if let direction = window?.windowScene?.interfaceOrientation { onChange?(direction) }
        }
    }
}
