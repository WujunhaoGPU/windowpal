import Foundation
import CoreBluetooth
import Darwin

// A single BLE owner. stdin speed commands expire locally even if the parent stalls.
final class Servo: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let observerOnly: Bool
    let telemetry = TelemetryPoller()
    var lastRSSI = 0.0
    let target: UUID
    var central: CBCentralManager!
    var device: CBPeripheral?
    var writer: CBCharacteristic?
    var batteryCharacteristic: CBCharacteristic?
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
    var stopRequestID: String?
    var lastIndex = -1
    var connectedAt = ProcessInfo.processInfo.systemUptime
    var now: Double { ProcessInfo.processInfo.systemUptime }
    init(_ id: UUID, observerOnly: Bool = false) { target = id; self.observerOnly = observerOnly }
    func emit(_ type: String, _ extra: [String: Any] = [:]) {
        var obj = extra; obj["type"] = type; obj["time"] = now
        obj["id"] = type == "stopped" ? (stopRequestID ?? generation) : generation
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
        if observerOnly && o["op"] as? String != "shutdown" { emit("observer-rejected"); return }
        if ["arm", "speed", "renew"].contains(o["op"] as? String ?? "") {
            // Bound time spent in the parent pipe or main queue as well as the
            // local monotonic watchdog. Stops are never discarded as stale.
            let wallMs = Date().timeIntervalSince1970 * 1000
            guard let until = o["validUntilUnixMs"] as? Double, until.isFinite,
                  until > wallMs, until - wallMs <= 300 else { return }
        }
        switch o["op"] as? String {
        case "arm":
            guard ready, !faulted, stopped, acknowledged, let id = o["id"] as? String, !id.isEmpty else { emit("rejected"); return }
            let duration = min(90.0, max(1.0, (o["durationMs"] as? Double ?? 20000) / 1000))
            generation=id; stopRequestID=nil; lastIndex = -1; armed=true; expires=now+0.25; runDeadline=now+duration; emit("armed",["id":id])
        case "renew":
            // Renewal is permitted only while a held pet owns a stationary lease.
            guard armed, !faulted, stopped, acknowledged,
                  o["id"] as? String == generation else { return }
            runDeadline=now+min(30,max(1,(o["durationMs"] as? Double ?? 30000)/1000))
            emit("renewed")
        case "speed":
            guard armed, !faulted, o["id"] as? String == generation,
                  let index=o["seq"] as? Int,index>lastIndex,
                  let roll=o["roll"] as? Double,let pitch=o["pitch"] as? Double,
                  roll.isFinite,pitch.isFinite,abs(roll)<=800,abs(pitch)<=400 else { return }
            lastIndex=index;desired=(roll,pitch);expires=now+0.25
        case "stop": stopRequestID=o["id"] as? String;armed=false;desired=(0,0);expires=0; if stopped && acknowledged && pending.isEmpty { emit("stopped") }
        case "shutdown": shutdown()
        default: break
        }
    }
    func shutdown() {
        guard !quitting else { return };quitting=true;armed=false;desired=(0,0)
        if observerOnly { central.stopScan(); if let device { central.cancelPeripheralConnection(device) }; exit(0) }
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { self.emit("exit",["stopConfirmed":self.stopped && self.acknowledged]);exit(self.stopped && self.acknowledged ? 0:3) }
    }
    func tick() {
        guard ready else {
            if now-connectedAt>15 { emit("error",["message":"BLE connection timeout"]);exit(3) };return
        }
        telemetry.expire(now: now).forEach { emit("telemetry-query", $0) }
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
        if stopped && v.roll==0 && v.pitch==0 && acknowledged { pollTelemetry(); return }
        send(v.roll,v.pitch)
    }
    func pollTelemetry() {
        guard !quitting, !faulted, !armed, let p=device, let w=writer, p.canSendWriteWithoutResponse else { return }
        if now-lastRSSI>5 { lastRSSI=now; p.readRSSI(); if let b=batteryCharacteristic,b.properties.contains(.read) { p.readValue(for:b) } }
        guard let query=telemetry.next(now:now) else { return }
        let data=builder.build(receiverType:query.receiver,cmdType:0x40,cmdSet:query.set,cmdID:query.command)
        let seq=UInt16(data[6]) | UInt16(data[7])<<8
        telemetry.sent(query,sequence:seq,now:now)
        // Empty read queries are 13 bytes: one write, no movement ACK ownership.
        p.writeValue(data,for:w,type:.withoutResponse)
        emit("telemetry-query",["name":query.name,"state":"requested","seq":Int(seq)])
    }
    func peripheral(_ p:CBPeripheral,didReadRSSI RSSI:NSNumber,error:Error?) {
        if error==nil { emit("telemetry-rssi",["dbm":RSSI.intValue]) }
    }
    func send(_ roll:Double,_ pitch:Double) {
        guard !observerOnly else { return }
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
    func centralManager(_ c:CBCentralManager,didConnect p:CBPeripheral) {p.discoverServices([CBUUID(string:"FFF0"),CBUUID(string:"180F")])}
    func centralManager(_ c:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {emit("error",["message":"BLE disconnected"]);exit(3)}
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        for service in p.services ?? [] {
            if service.uuid==CBUUID(string:"FFF0") { p.discoverCharacteristics([CBUUID(string:"FFF4"),CBUUID(string:"FFF5")],for:service) }
            if service.uuid==CBUUID(string:"180F") { p.discoverCharacteristics([CBUUID(string:"2A19")],for:service) }
        }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        if s.uuid==CBUUID(string:"180F") {
            batteryCharacteristic=s.characteristics?.first(where:{$0.uuid==CBUUID(string:"2A19")})
            if let b=batteryCharacteristic,b.properties.contains(.read) { p.readValue(for:b) };return
        }
        guard let w=s.characteristics?.first(where:{$0.uuid==CBUUID(string:"FFF5")}),w.properties.contains(.writeWithoutResponse),let n=s.characteristics?.first(where:{$0.uuid==CBUUID(string:"FFF4")}) else {emit("error",["message":"Required GATT missing"]);exit(3)}
        writer=w;p.setNotifyValue(true,for:n)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        guard error==nil,c.isNotifying,!ready else{return};ready=true;if observerOnly { emit("telemetry-ready") } else { send(0,0) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p:CBPeripheral) {drain()}
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        guard let bytes=c.value,error==nil else{return}
        if c.uuid==CBUUID(string:"2A19") {
            if bytes.count==1,let percent=bytes.first,percent<=100 { emit("telemetry-battery",["percent":Int(percent)]) };return
        }
        for packet in parser.feed(bytes) where packet.isValid {
            if [UInt8(4),5,14].contains(packet.cmdSet) {
                var event:[String:Any] = ["set":Int(packet.cmdSet),"command":Int(packet.cmdID),"seq":Int(packet.sequence),"sender":Int(packet.senderType),"senderIndex":Int(packet.senderIndex),"receiver":Int(packet.receiverType),"flags":Int(packet.cmdType),"length":packet.payload.count,"payload":packet.payload.prefix(128).map { String(format:"%02x",$0) }.joined()]
                if let name=telemetry.receive(packet,now:now) { event["query"]=name }
                emit("telemetry-packet",event)
            }
            if packet.cmdSet==4 && packet.cmdID==0x0C && packet.sequence==sequence && packet.senderType==4 && packet.receiverType==2 && packet.cmdType & 0x80 != 0 {
                guard packet.payload==Data([0,0]) else {faulted=true;armed=false;desired=(0,0);emit("error",["message":"Rejected ACK"]);continue}
                acknowledged=true;emit(stopped ? "stopped":"ack",["seq":Int(packet.sequence)])
            }
        }
    }
}
@main struct ServoMain {
    static func main() {
        guard [2,3].contains(CommandLine.arguments.count),let id=UUID(uuidString:CommandLine.arguments[1]),CommandLine.arguments.count==2 || CommandLine.arguments[2]=="--observe" else{exit(64)}
        let path=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("om6-desk-motion.lock").path
        let fd=open(path,O_RDWR|O_CREAT,0o600)
        guard fd>=0,flock(fd,LOCK_EX|LOCK_NB)==0 else{exit(2)}
        let servo=Servo(id,observerOnly:CommandLine.arguments.contains("--observe"));servo.start();withExtendedLifetime(servo){RunLoop.main.run()}
    }
}
