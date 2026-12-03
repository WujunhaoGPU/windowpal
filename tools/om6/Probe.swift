import CoreBluetooth
import Darwin
import Foundation

private let serviceID = CBUUID(string: "FFF0")
private let notifyID = CBUUID(string: "FFF4")
private let writeID = CBUUID(string: "FFF5")

private final class TrialLog {
    let file: FileHandle
    let clock = ISO8601DateFormatter()

    init() throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["OM6_LOG_DIRECTORY"] ?? ".runtime/om6")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("\(UUID().uuidString).log")
        try Data().write(to: path, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: path)
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        write("log \(path.path)")
    }

    func write(_ message: String) {
        let line = "\(clock.string(from: Date())) \(message)\n"
        let data = Data(line.utf8)
        file.write(data)
        FileHandle.standardOutput.write(data)
    }
}

private final class Probe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let action: Action
    let log: TrialLog
    let encoder = DUMLPacketBuilder()
    let decoder = DUMLPacketParser()

    private var central: CBCentralManager!
    private var device: CBPeripheral?
    private var writer: CBCharacteristic?
    private var writeType = CBCharacteristicWriteType.withResponse
    private var pending: [Data] = []
    private var waitingForResponse = false
    private var transmittingStop = false
    private var sentMotion = false
    private var cancelled = false
    private var discovered = Set<UUID>()
    private var signals: [DispatchSourceSignal] = []
    private var timeout: DispatchWorkItem?
    private var preflighting = false
    private var preflightAccepted = false
    private var preflightSequence: UInt16?
    private var subscriptionStarted = false
    private let nodSequence: NodSequence?
    private let rollStream: RollStream?
    private var rollDeadlineTimer: DispatchWorkItem?
    private var rollDeadlineSegment: Int?

    init(action: Action, log: TrialLog) {
        self.action = action
        self.log = log
        if case .nod = action { nodSequence = NodSequence() } else { nodSequence = nil }
        if case .move(_, let nudge) = action, nudge.isRollCalibration { rollStream = RollStream(nudge: nudge) }
        else if case .tilt30 = action { rollStream = RollStream.tilt30() }
        else { rollStream = nil }
    }

    func start() {
        // Start real-device sequences at 1, matching the two protocol references.
        _ = frame(nil, builder: encoder)
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in self?.interrupt() }
            source.resume()
            signals.append(source)
        }
        armTimeout(15, message: "Bluetooth did not become available")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if device != nil || central.isScanning { return }
            log.write("Scanning for an OM 6 advertisement for 10 seconds")
            // Some OM 6 advertisements omit their service list.
            central.scanForPeripherals(withServices: nil)
            timeout?.cancel()
            let end = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let message = self.action == .scan ? "Scan finished: \(self.discovered.count) OM 6 candidate(s)" : "Requested OM 6 was not seen"
                self.finish(self.action == .scan ? 0 : 3, message)
            }
            timeout = end
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: end)
            // A device held by macOS (for example its HID connection) may stop advertising.
            let connected = central.retrieveConnectedPeripherals(withServices: [serviceID, CBUUID(string: "1812")])
            for peripheral in connected {
                consider(peripheral, names: [peripheral.name], detail: "already connected to Mac")
            }
            if device == nil, let target = action.target {
                for peripheral in central.retrievePeripherals(withIdentifiers: [target]) {
                    consider(peripheral, names: [peripheral.name], detail: "cached identifier; connecting to verify GATT")
                }
            }
        case .unknown, .resetting: break
        case .unauthorized: finish(2, "Bluetooth access denied. Check macOS Privacy & Security → Bluetooth.")
        case .poweredOff: finish(2, "Bluetooth is off")
        case .unsupported: finish(2, "Bluetooth LE unavailable")
        @unknown default: finish(2, "Unknown Bluetooth state")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let names = [advertisementData[CBAdvertisementDataLocalNameKey] as? String, peripheral.name]
        consider(peripheral, names: names, detail: "\(RSSI) dBm")
    }

    private func consider(_ peripheral: CBPeripheral, names: [String?], detail: String) {
        guard device == nil else { return }
        guard let name = names.compactMap({ $0 }).first(where: { isOM6($0) }) else { return }
        let id = peripheral.identifier
        if discovered.insert(id).inserted {
            log.write("OM 6 candidate \(id.uuidString)  \(name)  \(detail)")
        }
        guard action.target == id else { return }
        central.stopScan()
        armTimeout(10, message: "Connection or GATT discovery timed out")
        device = peripheral
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        finish(3, "Connection failed: \(error?.localizedDescription ?? "unknown error")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        finish(3, "Disconnected; no further writes possible: \(error?.localizedDescription ?? "link closed")")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            finish(3, "FFF0 service unavailable: \(error?.localizedDescription ?? "missing service")")
        }
        peripheral.discoverCharacteristics([notifyID, writeID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        guard error == nil, let notify = chars.first(where: { $0.uuid == notifyID }),
              notify.properties.contains(.notify) || notify.properties.contains(.indicate),
              let write = chars.first(where: { $0.uuid == writeID }) else { finish(3, "Missing required FFF4/FFF5 characteristics") }
        if write.properties.contains(.writeWithoutResponse) { writeType = .withoutResponse }
        else if !write.properties.contains(.write) { finish(3, "FFF5 is not writable") }
        if action.requiresWithoutResponse, writeType != .withoutResponse {
            finish(3, "Speed pulse requires writeWithoutResponse so its stop timer cannot wait for a GATT response.")
        }
        guard peripheral.maximumWriteValueLength(for: writeType) >= 20 else { finish(3, "BLE write length below 20") }
        writer = write
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil && characteristic.isNotifying else { finish(3, "FFF4 subscription failed") }
        guard !subscriptionStarted else { return }
        subscriptionStarted = true
        switch action {
        case .scan: finish(3, "Unexpected connection while scanning")
        case .monitor:
            log.write("Read-only monitor ready for 120 seconds; no FFF5 commands will be sent")
            armTimeout(120, message: "Read-only monitor ended; no FFF5 commands sent.", code: 0)
        case .stop: send(nil)
        case .nod:
            if let nodSequence { apply(nodSequence.start()) }
        case .tilt30:
            if let rollStream { apply(rollStream.start()) }
        case .move:
            if let rollStream { apply(rollStream.start()); return }
            preflighting = true
            let warmup = DispatchWorkItem { [weak self] in self?.send(nil) }
            timeout?.cancel()
            timeout = warmup
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: warmup)
        }
    }

    private func send(_ nudge: Nudge?) {
        transmittingStop = nudge == nil && !preflighting
        if nudge != nil { sentMotion = true }
        let data = frame(nudge, builder: encoder)
        let sequence = UInt16(data[6]) | UInt16(data[7]) << 8
        nodSequence?.willSend(sequence: sequence)
        rollStream?.willSend(sequence: sequence)
        if preflighting { preflightSequence = UInt16(data[6]) | UInt16(data[7]) << 8 }
        pending = chunks(data)
        let bytes = data.map { String(format: "%02x", $0) }.joined(separator: " ")
        log.write("TX intent \(preflighting ? "preflight-zero" : nudge?.rawValue ?? "stop") [20+1]: \(bytes)")
        if nudge?.isRollCalibration == true {
            log.write("ROLL_SPEED raw=\(nudge == .rollSpeed30 ? 100 : -100) refresh=150ms segmentDuration=\(rollStream?.segmentDuration ?? action.stopDelay)s; actual angle requires measurement")
        }
        if let nodSequence { log.write("NOD phase=\(nodSequence.phase.rawValue) seq=\(sequence)") }
        if let rollStream { log.write("ROLL phase=\(rollStream.phase.rawValue) segment=\(rollStream.segmentIndex + 1)/\(rollStream.segmentCount) seq=\(sequence)") }
        armTimeout(3, message: "BLE write stalled. Device execution unknown.")
        drain()
    }

    private func drain() {
        guard let device, let writer, !waitingForResponse else { return }
        while !pending.isEmpty {
            if writeType == .withoutResponse && !device.canSendWriteWithoutResponse { return }
            let data = pending.removeFirst()
            waitingForResponse = writeType == .withResponse
            device.writeValue(data, for: writer, type: writeType)
            if waitingForResponse { return }
        }
        guard sentMotion || transmittingStop || preflighting else { return }
        if let nodSequence {
            apply(nodSequence.frameDrained())
            return
        }
        if let rollStream {
            let effects = rollStream.frameDrained(now: ProcessInfo.processInfo.systemUptime)
            armRollDeadlineIfNeeded()
            apply(effects)
            return
        }
        timeout?.cancel()
        if preflighting {
            armTimeout(2, message: "No matching zero-speed acknowledgement; no motion command sent.")
            startMotionIfReady()
        } else if transmittingStop {
            log.write("Zero-speed frame submitted to CoreBluetooth")
            // Keep notifications long enough to receive a post-stop attitude sample (~1 Hz).
            armTimeout(1.25, message: "Trial ended; confirm actual movement and stop by observation.", code: cancelled ? 130 : 0)
        } else {
            let stop = DispatchWorkItem { [weak self] in self?.send(nil) }
            timeout = stop
            DispatchQueue.main.asyncAfter(deadline: .now() + (cancelled ? 0 : action.stopDelay), execute: stop)
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if !pending.isEmpty { drain() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { finish(3, "GATT write failed: \(error.localizedDescription)") }
        waitingForResponse = false
        drain()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == notifyID, error == nil, let data = characteristic.value else { return }
        for packet in decoder.feed(data) where packet.isValid {
            log.write("RX flags=\(String(format: "0x%02X", packet.cmdType)) \(packet)")
            if let nodSequence {
                apply(nodSequence.receive(packet))
                continue
            }
            if let rollStream {
                apply(rollStream.receive(packet))
                continue
            }
            if preflighting, packet.sequence == preflightSequence,
               packet.senderType == 4, packet.senderIndex == 0,
               packet.receiverType == 2, packet.receiverIndex == 0,
               packet.cmdType & 0x80 != 0, packet.cmdSet == 4, packet.cmdID == 0x0C {
                guard !packet.payload.isEmpty, packet.payload.allSatisfy({ $0 == 0 }) else {
                    finish(3, "Zero-speed reply is not a known success; no motion command sent.")
                }
                preflightAccepted = true
                startMotionIfReady()
            }
        }
    }

    private func startMotionIfReady() {
        guard preflighting, preflightAccepted, pending.isEmpty, !waitingForResponse,
              !cancelled, case .move(_, let nudge) = action else { return }
        preflighting = false
        timeout?.cancel()
        log.write("Matched zero-speed acknowledgement; sending one motion command")
        send(nudge)
    }

    private func interrupt() {
        cancelled = true
        if let nodSequence {
            apply(nodSequence.cancel())
            return
        }
        if let rollStream {
            apply(rollStream.cancel())
            return
        }
        guard sentMotion || transmittingStop else { finish(130, "Cancelled before motion") }
        // Preserve the frame boundary if a chunk is still awaiting GATT flow control.
        if !transmittingStop && pending.isEmpty && !waitingForResponse {
            timeout?.cancel()
            send(nil)
        }
    }

    private func apply(_ effects: [NodSequence.Effect]) {
        for effect in effects {
            switch effect {
            case .send(let nudge): send(nudge)
            case .wait(let seconds):
                timeout?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    if let sequence = self.nodSequence { self.apply(sequence.elapsed()) }
                    else if let stream = self.rollStream { self.apply(stream.elapsed(now: ProcessInfo.processInfo.systemUptime)) }
                }
                timeout = item
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
            case .note(let message): log.write("\(rollStream == nil ? "NOD" : "ROLL") \(message)")
            case .finish(let code, let message): finish(code, message)
            }
        }
    }

    private func armRollDeadlineIfNeeded() {
        guard let stream = rollStream, let deadline = stream.deadline,
              rollDeadlineSegment != stream.segmentIndex else { return }
        let segment = stream.segmentIndex
        rollDeadlineTimer?.cancel()
        rollDeadlineSegment = segment
        log.write("ROLL fixed monotonic deadline=\(deadline) segment=\(segment + 1)/\(stream.segmentCount)")
        let item = DispatchWorkItem { [weak self] in
            guard let self, let stream = self.rollStream else { return }
            self.apply(stream.deadlineReached(now: ProcessInfo.processInfo.systemUptime, segment: segment))
        }
        rollDeadlineTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - ProcessInfo.processInfo.systemUptime), execute: item)
    }

    private func armTimeout(_ seconds: Double, message: String, code: Int32 = 3) {
        timeout?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.finish(code, message) }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finish(_ code: Int32, _ message: String) -> Never {
        timeout?.cancel()
        rollDeadlineTimer?.cancel()
        if central?.isScanning == true { central.stopScan() }
        if let device { central.cancelPeripheralConnection(device) }
        log.write(message)
        if let nodSequence { log.write("NOD_RESULT code=\(code) phase=\(nodSequence.phase.rawValue)") }
        if let rollStream { log.write("ROLL_RESULT code=\(code) phase=\(rollStream.phase.rawValue)") }
        exit(code)
    }
}

@main
struct Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["check"] { offlineCheck(); return }
        guard let action = Action.parse(args) else {
            FileHandle.standardError.write(Data("Usage: tools/om6/run check | scan | monitor UUID | move UUID yaw|yaw-back|pitch|pitch-back|yaw-30|speed-pulse|pitch-speed|pitch-speed-back|roll-speed-30|roll-speed-back-30 | nod UUID | tilt-30 UUID | stop UUID\n".utf8))
            exit(64)
        }
        if action.target != nil {
            let path = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("om6-desk-motion.lock").path
            let fd = open(path, O_RDWR | O_CREAT, 0o600)
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                FileHandle.standardError.write(Data("Another OM 6 trial is active or its lock is unavailable. Interrupt that trial first.\n".utf8))
                exit(2)
            }
            // The kernel releases the lock when this process exits.
        }
        do {
            let probe = try Probe(action: action, log: TrialLog())
            probe.start()
            withExtendedLifetime(probe) { RunLoop.main.run() }
        } catch {
            FileHandle.standardError.write(Data("Unable to open trial log: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
}
