import Foundation
import CoreMotion
import UIKit
import Combine

/// One authenticated session, one active lease, and one in-flight pose packet.
/// Pose timestamps and rendered animation progress share the phone monotonic clock.
@MainActor
final class PetPerformanceLink: ObservableObject {
    var onPrepare: ((String) -> Bool)?
    var onFreeze: (() -> Void)?
    var onPositionContext: (() -> [String: Double])?
    private var positionContext: [String: Double] = [:]
    var onEntryOffset: ((String) -> Double)?
    var onPlay: ((String, Double) -> Void)?
    private var entryOffsetMs = 0.0
    var onStop: (() -> Void)?
    @Published private(set) var status = "联动未连接"
    @Published private(set) var ready = false
    private let motion = CMMotionManager()
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var reader: Task<Void,Never>?
    private var ticker: Timer?
    private var sending = false
    private var baseline: (Double,Double)?
    private var performanceID = ""
    private var sequence = 0
    private var pose: (String,Double,Double,Double,String) = ("idle",0,0,0,"idle")
    private var lastPoseTime = 0.0
    private var lastServerMessage = 0.0
    private var pendingAction: (String,String,Double)?
    private var latestRequestID: String?
    private var active = false
    private var address = ""
    private var token = ""
    private let revision: String
    init() {
        if let root = Bundle.main.resourceURL?.appendingPathComponent("VPet"),
           let catalog = try? PetPerformanceCatalog.load(root: root) { revision = catalog.revision }
        else { revision = "" }
    }
    func setPose(_ activity: String, _ progress: Double, _ roll: Double, _ pitch: Double, _ state: String = "playing") {
        pose=(activity,progress,roll,pitch,state);lastPoseTime=ProcessInfo.processInfo.systemUptime
    }
    func setActive(_ value: Bool, address: String, token: String) {
        let changed = address != self.address || token != self.token
        self.address=address;self.token=token
        guard value != active || changed else { return }
        active=value
        self.address=address;self.token=token
        disconnect()
        if value { connect() }
    }
    /// A configured live link owns the action even while it is reconnecting.
    /// Never silently substitute a picture-only success after a rejected request.
    func request(_ action: String) -> Bool {
        if ProcessInfo.processInfo.environment["ROBOT_OFFLINE"] == "1" { return false }
        guard !address.isEmpty, !token.isEmpty else { return false }
        let requestID=UUID().uuidString
        latestRequestID=requestID
        pendingAction=(action,requestID,ProcessInfo.processInfo.systemUptime)
        status = "正在准备联动"
        return true
    }
    func cancel(emergency: Bool = false) {
        pendingAction=nil;latestRequestID=nil
        sendControl(["type":emergency ? "emergency-stop" : "cancel", "id":performanceID])
        onStop?()
    }
    private func sendControl(_ object: [String:Any]) {
        guard let link=socket, let bytes=try? JSONSerialization.data(withJSONObject:object) else{return}
        Task { try? await link.send(.data(bytes)) }
    }
    private func disconnect() {
        pendingAction=nil;latestRequestID=nil;ready=false
        reader?.cancel();reader=nil;ticker?.invalidate();ticker=nil
        socket?.cancel(with:.goingAway,reason:nil);socket=nil;session?.invalidateAndCancel();session=nil
        motion.stopDeviceMotionUpdates();baseline=nil;performanceID="";sending=false
        onStop?();status="联动未连接"
    }
    private func connect() {
        guard ProcessInfo.processInfo.environment["ROBOT_OFFLINE"] != "1",
              var parts=URLComponents(string:address),["ws","wss"].contains(parts.scheme),
              !token.isEmpty else{return}
        parts.port=18766;parts.path="/face"
        guard let url=parts.url else{return}
        motion.deviceMotionUpdateInterval=0.02;motion.startDeviceMotionUpdates()
        reader=Task { [weak self] in
            guard let self else{return}
            while !Task.isCancelled && active {
                var request=URLRequest(url:url,timeoutInterval:5);request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
                let session=URLSession(configuration:.ephemeral);self.session=session
                let link=session.webSocketTask(with:request);socket=link;link.maximumMessageSize=8192;link.resume()
                lastServerMessage=ProcessInfo.processInfo.systemUptime
                ticker=Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] _ in
                    Task { @MainActor in self?.sendSample() }
                }
                do {
                    while !Task.isCancelled {
                        let message=try await link.receive()
                        guard socket===link,active else{return}
                        let data:Data
                        switch message {case .data(let d):data=d;case .string(let s):data=Data(s.utf8);@unknown default:continue}
                        guard let obj=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],let op=obj["op"] as? String else{continue}
                        lastServerMessage=ProcessInfo.processInfo.systemUptime
                        if op=="hello" || op=="heartbeat" {
                            guard obj["revision"] as? String == revision else {
                                status="手机与 Mac 动作版本不同";onStop?();link.cancel(with:.policyViolation,reason:nil);break
                            }
                            ready=true
                            if op=="heartbeat",let phase=obj["phase"] as? String {
                                let labels=["idle":"联动就绪","connecting":"正在连接 OM6","preparing":"正在准备动作","calibrating":"正在标定","calibrationObserve":"正在标定","settling":"正在收稳","playing":"联动中","returning":"正在回正","stopping":"正在停止","fault":"联动已停止，请检查 Mac"]
                                status=labels[phase] ?? "正在准备联动"
                            }
                        } else if op=="prepare",let id=obj["id"] as? String,let action=obj["action"] as? String {
                            guard obj["revision"] as? String == revision else { sendControl(["type":"unavailable","id":id,"reason":"catalog mismatch"]);continue }
                            // No delayed callback may retain the previous generation.
                            onFreeze?()
                            pose=("idle",0,0,0,"idle");lastPoseTime=ProcessInfo.processInfo.systemUptime
                            performanceID=id;sequence=0;baseline=nil;entryOffsetMs=onEntryOffset?(action) ?? 0
                            positionContext=onPositionContext?() ?? [:]
                            guard onPrepare?(action)==true else {sendControl(["type":"unavailable","id":id,"reason":"missing phone animation"]);continue}
                        } else if op=="play",obj["id"] as? String == performanceID,let action=obj["action"] as? String {
                            guard let entry = obj["entryOffsetMs"] as? Double, abs(entry-entryOffsetMs) < 0.001 else { sendControl(["type":"unavailable","id":performanceID,"reason":"entry mismatch"]); continue }
                            onPlay?(action,entry)
                        } else if (op=="stop" || op=="cancel"),obj["id"] as? String == performanceID {
                            if obj["keepPose"] as? Bool == true { onFreeze?() } else { onStop?() }
                            if op=="stop" {performanceID=""}
                        } else if op=="request-result",obj["requestID"] as? String == latestRequestID,
                                  obj["accepted"] as? Bool == false {
                            status="联动尚未就绪，请检查连接";onStop?()
                        }
                    }
                } catch { if !Task.isCancelled {status="联动断开，正在重连";onStop?()} }
                ticker?.invalidate();ticker=nil
                link.cancel(with:.goingAway,reason:nil);session.invalidateAndCancel();baseline=nil;performanceID="";ready=false;pendingAction=nil
                if socket===link {socket=nil;sending=false}
                try? await Task.sleep(for:.seconds(1))
            }
        }
    }
    private func sendSample() {
        guard let link=socket,!sending else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastServerMessage>1.5 {onStop?();link.cancel(with:.goingAway,reason:nil);return}
        if let pending=pendingAction,now-pending.2>3 {pendingAction=nil;status="联动请求超时";onStop?()}
        guard ready,let data=motion.deviceMotion,now-data.timestamp<0.15 else{return}
        let g=data.gravity
        let roll=atan2(g.y,g.x)*180 / .pi
        let pitch=asin(max(-1,min(1,g.z)))*180 / .pi
        if baseline==nil {baseline=(roll,pitch)}
        func wrap(_ v:Double)->Double {atan2(sin(v * .pi/180),cos(v * .pi/180))*180 / .pi}
        sequence+=1
        let orientation = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first
        let orientationName = orientation == .landscapeLeft ? "landscapeLeft" : orientation == .landscapeRight ? "landscapeRight" : "unknown"
        let payload:[String:Any]=["type":"pose","id":performanceID,"seq":sequence,"time":now,
            "positionContext":positionContext,"entryOffsetMs":entryOffsetMs,"revision":revision,"sampleTime":data.timestamp,"roll":wrap(roll-baseline!.0),"pitch":pitch-baseline!.1,
            "gravity":["x":g.x,"y":g.y,"z":g.z],"orientation":orientationName,
            "flat":abs(g.z)>0.8,"activity":pose.0,"progress":pose.1,"state":pose.4,
            "renderAge":max(0,now-lastPoseTime),"targetRoll":pose.2,"targetPitch":pose.3]
        guard let bytes=try? JSONSerialization.data(withJSONObject:payload) else{return}
        sending=true
        Task {
            do {
                try await link.send(.data(bytes))
                if let pending=pendingAction,socket===link {
                    pendingAction=nil
                    let request=try JSONSerialization.data(withJSONObject:["type":"request","action":pending.0,"requestID":pending.1])
                    try await link.send(.data(request))
                }
            } catch {link.cancel(with:.goingAway,reason:nil)}
            if socket===link {sending=false}
        }
    }
}
