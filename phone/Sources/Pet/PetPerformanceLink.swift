import Foundation
import CoreMotion

/// Sends the rendered source-frame pose and fresh local gravity on one clock.
/// No camera input, and no screen rotation used to imitate physical movement.
@MainActor
final class PetPerformanceLink {
    var onPrepare: ((String) -> Void)?
    var onPlay: ((String) -> Void)?
    var onStop: (() -> Void)?
    private let motion = CMMotionManager()
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var reader: Task<Void,Never>?
    private var ticker: Timer?
    private var sending = false
    private var baseline: (Double,Double)?
    private var performanceID = ""
    private var sequence = 0
    private var pose: (String,Double,Double,Double) = ("idle",0,0,0)
    private var lastPoseTime = 0.0
    private var pendingAction: String?
    private var active = false
    private var address = ""
    private var token = ""
    func setPose(_ activity: String, _ progress: Double, _ roll: Double, _ pitch: Double) {
        pose=(activity,progress,roll,pitch);lastPoseTime=ProcessInfo.processInfo.systemUptime
    }
    func setActive(_ value: Bool, address: String, token: String) {
        guard value != active else {return};active=value
        self.address=address;self.token=token
        if value { connect() } else { disconnect() }
    }
    func request(_ action: String) -> Bool {
        guard !address.isEmpty, !token.isEmpty else{return false}
        pendingAction=action
        return true
    }
    private func disconnect() {
        reader?.cancel();reader=nil;ticker?.invalidate();ticker=nil
        socket?.cancel(with:.goingAway,reason:nil);socket=nil;session?.invalidateAndCancel();session=nil
        motion.stopDeviceMotionUpdates();baseline=nil;performanceID="";sending=false
    }
    private func connect() {
        guard var parts=URLComponents(string:address),!token.isEmpty else{return}
        parts.port=18766;parts.path="/face"
        guard let url=parts.url else{return}
        motion.deviceMotionUpdateInterval=0.02;motion.startDeviceMotionUpdates()
        reader=Task { [weak self] in
            guard let self else{return}
            while !Task.isCancelled && active {
                var request=URLRequest(url:url);request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
                let session=URLSession(configuration:.ephemeral);self.session=session
                let link=session.webSocketTask(with:request);socket=link;link.resume()
                ticker=Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] _ in
                    Task { @MainActor in self?.sendSample() }
                }
                do {
                    while !Task.isCancelled {
                        let message=try await link.receive()
                        guard socket===link,active else{return}
                        let data:Data
                        switch message {case .data(let d): data=d;case .string(let s): data=Data(s.utf8);@unknown default:continue}
                        guard let obj=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],let op=obj["op"] as? String else{continue}
                        if op=="prepare",let id=obj["id"] as? String {
                            baseline=nil;performanceID=id;sequence=0;onStop?();onPrepare?(obj["action"] as? String ?? "happy")
                        } else if op=="play",obj["id"] as? String == performanceID,let action=obj["action"] as? String {
                            onPlay?(action)
                        } else if op=="stop" {performanceID="";onStop?()}
                    }
                } catch { if !Task.isCancelled {onStop?()} }
                ticker?.invalidate();ticker=nil
                link.cancel(with:.goingAway,reason:nil);session.invalidateAndCancel();baseline=nil;performanceID=""
                if socket===link {socket=nil;sending=false}
                try? await Task.sleep(for:.seconds(1))
            }
        }
    }
    private func sendSample() {
        guard let link=socket,!sending,let data=motion.deviceMotion else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard now-data.timestamp < 0.15 else{return}
        let g=data.gravity
        let roll=atan2(g.y,g.x)*180 / .pi
        let pitch=asin(max(-1,min(1,g.z)))*180 / .pi
        if baseline==nil {baseline=(roll,pitch)}
        func wrap(_ v:Double)->Double {atan2(sin(v * .pi/180),cos(v * .pi/180))*180 / .pi}
        let rendered=now-lastPoseTime<0.2
        sequence+=1
        let payload:[String:Any]=["type":"pose","id":performanceID,"seq":sequence,"time":now,
            "sampleTime":data.timestamp,"roll":wrap(roll-baseline!.0),"pitch":pitch-baseline!.1,
            "flat":abs(g.z)>0.8,"activity":rendered ? pose.0:"idle","progress":pose.1,
            "targetRoll":rendered ? pose.2:0,"targetPitch":rendered ? pose.3:0]
        guard let bytes=try? JSONSerialization.data(withJSONObject:payload) else{return}
        sending=true
        Task {
            do {
                try await link.send(.data(bytes))
                if let action=pendingAction, socket===link {
                    pendingAction=nil
                    let request=try JSONSerialization.data(withJSONObject:["type":"request","action":action])
                    try await link.send(.data(request))
                }
            } catch {link.cancel(with:.goingAway,reason:nil)}
            if socket===link {sending=false}
        }
    }
}
