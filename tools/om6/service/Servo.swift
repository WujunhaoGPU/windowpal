import Foundation
import CoreBluetooth
import Darwin

// A single BLE owner. stdin speed commands expire locally even if the parent stalls.
final class Servo: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let target: UUID
    var central: CBCentralManager!
    var device: CBPeripheral?
    var writer: CBCharacteristic?
    let builder = DUMLPacketBuilder()
    let parser = DUMLPacketParser()
    var pending: [Data] = []
    var sequence: UInt16?
    var sentAt = 0.0
    var acknowledged = true
    var ready = false
    var stopped = true
    var desired = (roll: 0.0, pitch: 0.0)
    var expires = 0.0
    var runDeadline = 0.0
    var armed = false
    var quitting = false
    var faulted = false
    var timer: Timer?
    var signals: [DispatchSourceSignal] = []
    var generation = ""
    var lastIndex = -1
    var connectedAt = ProcessInfo.processInfo.systemUptime
    var now: Double { ProcessInfo.processInfo.systemUptime }
    init(_ id: UUID) { target = id }
    func emit(_ type: String, _ extra: [String: Any] = [:]) {
        var obj = extra; obj["type"] = type; obj["time"] = now
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            FileHandle.standardOutput.write(data + Data([10]))
        }
    }
    func start() {
        for sig in [SIGINT,SIGTERM,SIGHUP] {
            signal(sig,SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal:sig,queue:.main)
            s.setEventHandler { self.shutdown() }; s.resume(); signals.append(s)
        }
        DispatchQueue.global().async {
            while let line = readLine() {
                guard let data = line.data(using:.utf8), let obj = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { continue }
                DispatchQueue.main.async { self.command(obj) }
            }
            DispatchQueue.main.async { self.shutdown() }
        }
        central = CBCentralManager(delegate:self,queue:.main)
        timer = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { _ in self.tick() }
    }
    func command(_ o: [String:Any]) {
        switch o["op"] as? String {
        case "arm":
            guard ready, !faulted, stopped, acknowledged, let id = o["id"] as? String, !id.isEmpty else { emit("rejected"); return }
            generation=id; lastIndex = -1; armed=true; expires=now+0.25; runDeadline=now+20; emit("armed",["id":id])
        case "speed":
            guard armed, !faulted, o["id"] as? String == generation,
                  let index=o["seq"] as? Int,index>lastIndex,
                  let roll=o["roll"] as? Double,let pitch=o["pitch"] as? Double,
                  roll.isFinite,pitch.isFinite,abs(roll)<=800,abs(pitch)<=400 else { return }
            lastIndex=index;desired=(roll,pitch);expires=now+0.25
        case "stop": armed=false;desired=(0,0);expires=0; if stopped && acknowledged && pending.isEmpty { emit("stopped") }
        case "shutdown": shutdown()
        default: break
        }
    }
    func shutdown() {
        guard !quitting else { return };quitting=true;armed=false;desired=(0,0)
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { self.emit("exit",["stopConfirmed":self.stopped && self.acknowledged]);exit(self.stopped && self.acknowledged ? 0:3) }
    }
    func tick() {
        guard ready else {
            if now-connectedAt>15 { emit("error",["message":"BLE connection timeout"]);exit(3) };return
        }
        if !pending.isEmpty {
            if now-sentAt>2 { emit("error",["message":"BLE flow stalled; stop unconfirmed"]);exit(3) }
            if now-sentAt>0.5 { faulted=true;armed=false;desired=(0,0);emit("error",["message":"BLE flow stalled"]) }
            drain(); return
        }
        if !acknowledged {
            guard now-sentAt>0.25 else { return }
            if stopped { emit("error",["message":"Stop ACK missing"]);exit(3) }
            faulted=true;armed=false;desired=(0,0);emit("error",["message":"Motion ACK missing; stopping"])
        }
        if armed && (now>expires || now>runDeadline) {
            armed=false;desired=(0,0);emit("expired")
        }
        let v = armed && !quitting && !faulted ? desired : (roll:0.0,pitch:0.0)
        if stopped && v.roll==0 && v.pitch==0 && acknowledged { return }
        send(v.roll,v.pitch)
    }
    func send(_ roll:Double,_ pitch:Double) {
        guard pending.isEmpty else { return }
        let cmd=GimbalCommand.rotate(mode:.speed,yaw:0,pitch:pitch,roll:roll)
        let data=builder.build(cmdType:0x40,cmdSet:cmd.cmdSet,cmdID:cmd.cmdID,payload:cmd.payload)
        sequence=UInt16(data[6]) | UInt16(data[7])<<8
        pending=chunks(data);sentAt=now;acknowledged=false;stopped=roll==0 && pitch==0
        emit("sent",["seq":Int(sequence!),"roll":roll,"pitch":pitch]);drain()
    }
    func drain() {
        guard let p=device,let w=writer else { return }
        while !pending.isEmpty && p.canSendWriteWithoutResponse { p.writeValue(pending.removeFirst(),for:w,type:.withoutResponse) }
    }
    func centralManagerDidUpdateState(_ c:CBCentralManager) {
        emit("bluetooth",["state":c.state.rawValue])
        guard c.state == .poweredOn else { return }
        if let p=c.retrievePeripherals(withIdentifiers:[target]).first { connect(p) }
        else { c.scanForPeripherals(withServices:nil) }
    }
    func connect(_ p:CBPeripheral) { guard device==nil else{return};device=p;p.delegate=self;central.stopScan();central.connect(p) }
    func centralManager(_ c:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi:NSNumber) { if p.identifier==target {connect(p)} }
    func centralManager(_ c:CBCentralManager,didConnect p:CBPeripheral) {p.discoverServices([CBUUID(string:"FFF0")])}
    func centralManager(_ c:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {emit("error",["message":"BLE disconnected"]);exit(3)}
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) { guard let s=p.services?.first(where:{$0.uuid==CBUUID(string:"FFF0")}) else{return};p.discoverCharacteristics([CBUUID(string:"FFF4"),CBUUID(string:"FFF5")],for:s) }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard let w=s.characteristics?.first(where:{$0.uuid==CBUUID(string:"FFF5")}),w.properties.contains(.writeWithoutResponse),let n=s.characteristics?.first(where:{$0.uuid==CBUUID(string:"FFF4")}) else {emit("error",["message":"Required GATT missing"]);exit(3)}
        writer=w;p.setNotifyValue(true,for:n)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        guard error==nil,c.isNotifying,!ready else{return};ready=true;send(0,0)
    }
    func peripheralIsReady(toSendWriteWithoutResponse p:CBPeripheral) {drain()}
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        guard let bytes=c.value,error==nil else{return}
        for packet in parser.feed(bytes) where packet.isValid {
            if packet.cmdSet==4 && packet.cmdID==0x0C && packet.sequence==sequence && packet.senderType==4 && packet.receiverType==2 && packet.cmdType & 0x80 != 0 {
                guard packet.payload==Data([0,0]) else {faulted=true;armed=false;desired=(0,0);emit("error",["message":"Rejected ACK"]);continue}
                acknowledged=true;emit(stopped ? "stopped":"ack",["seq":Int(packet.sequence)])
            }
        }
    }
}
@main struct ServoMain {
    static func main() {
        guard CommandLine.arguments.count==2,let id=UUID(uuidString:CommandLine.arguments[1]) else{exit(64)}
        let path=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("om6-desk-motion.lock").path
        let fd=open(path,O_RDWR|O_CREAT,0o600)
        guard fd>=0,flock(fd,LOCK_EX|LOCK_NB)==0 else{exit(2)}
        let servo=Servo(id);servo.start();withExtendedLifetime(servo){RunLoop.main.run()}
    }
}
