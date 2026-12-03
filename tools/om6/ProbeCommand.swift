import Foundation

enum Nudge: String, CaseIterable {
    case yaw, pitch
    case yawBack = "yaw-back"
    case pitchBack = "pitch-back"
    case yaw30 = "yaw-30"
    case speedPulse = "speed-pulse"
    case pitchSpeed = "pitch-speed"
    case pitchSpeedBack = "pitch-speed-back"
    case rollSpeed30 = "roll-speed-30"
    case rollSpeedBack30 = "roll-speed-back-30"

    var isRollCalibration: Bool { self == .rollSpeed30 || self == .rollSpeedBack30 }
    var isSpeed: Bool { self == .speedPulse || self == .pitchSpeed || self == .pitchSpeedBack || isRollCalibration }

    // OM Research's Web Bluetooth client encodes seconds * 10 (100 ms units).
    var duration: UInt8 { self == .yaw30 ? 20 : 6 }

    var degrees: (yaw: Double, pitch: Double) {
        switch self {
        case .yaw: return (3, 0)
        case .yawBack: return (-3, 0)
        case .pitch: return (0, 3)
        case .pitchBack: return (0, -3)
        case .yaw30: return (30, 0)
        case .speedPulse, .pitchSpeed, .pitchSpeedBack, .rollSpeed30, .rollSpeedBack30: return (0, 0)
        }
    }
}

enum Action: Equatable {
    case scan
    case monitor(UUID)
    case move(UUID, Nudge)
    case stop(UUID)
    case nod(UUID)
    case tilt30(UUID)

    static func parse(_ args: [String]) -> Self? {
        if args == ["scan"] { return .scan }
        guard args.count >= 2, let id = UUID(uuidString: args[1]) else { return nil }
        if args.count == 2, args[0] == "monitor" { return .monitor(id) }
        if args.count == 2, args[0] == "stop" { return .stop(id) }
        if args.count == 2, args[0] == "nod" { return .nod(id) }
        if args.count == 2, args[0] == "tilt-30" { return .tilt30(id) }
        guard args.count == 3, args[0] == "move", let nudge = Nudge(rawValue: args[2]) else { return nil }
        return .move(id, nudge)
    }

    var target: UUID? {
        switch self {
        case .scan: return nil
        case .move(let id, _), .stop(let id), .monitor(let id), .nod(let id), .tilt30(let id): return id
        }
    }

    var stopDelay: Double {
        guard case .move(_, let nudge) = self else { return 0 }
        if nudge.isRollCalibration { return 3.0 }
        if nudge.isSpeed { return 0.25 }
        return Double(nudge.duration) / 10 + 0.15
    }

    var requiresWithoutResponse: Bool {
        switch self {
        case .nod, .tilt30: return true
        case .move(_, let nudge): return nudge.isSpeed
        default: return false
        }
    }
}

func isOM6(_ name: String?) -> Bool {
    guard let name else { return false }
    return name.range(of: #"(?i)\b(?:OM\s*6G?|OSMO\s*MOBILE\s*6)(?![A-Za-z0-9])"#,
                      options: .regularExpression) != nil
}

// Build locally against the pinned GimbalController checkout.
func frame(_ nudge: Nudge?, builder: DUMLPacketBuilder) -> Data {
    let command: (cmdSet: UInt8, cmdID: UInt8, payload: Data)
    if let nudge {
        if nudge.isSpeed {
            // Raw speed units, not verified degrees/second. The trial owns its stop timer:
            // 250 ms for yaw/pitch calibration, 3000 ms for roll calibration,
            // 600 ms per half for the nod sequence. Roll's actual angle is unverified.
            command = GimbalCommand.rotate(mode: .speed, yaw: nudge == .speedPulse ? 100 : 0,
                                           pitch: nudge == .pitchSpeed ? 100 : nudge == .pitchSpeedBack ? -100 : 0,
                                           roll: nudge == .rollSpeed30 ? 100 : nudge == .rollSpeedBack30 ? -100 : 0)
        } else {
            let angle = nudge.degrees
            command = GimbalCommand.rotate(mode: .relativeAngle, yaw: angle.yaw, pitch: angle.pitch, roll: 0, time: nudge.duration)
        }
    } else {
        command = GimbalCommand.rotate(mode: .speed, yaw: 0, pitch: 0, roll: 0)
    }
    // Request a command response, matching ControlAnything's tested motion frames.
    return builder.build(cmdType: 0x40, cmdSet: command.cmdSet, cmdID: command.cmdID, payload: command.payload)
}

func chunks(_ packet: Data) -> [Data] {
    stride(from: 0, to: packet.count, by: 20).map { offset in
        packet.subdata(in: offset..<min(offset + 20, packet.count))
    }
}

func offlineCheck() {
    // Check the complete payload independently of the upstream decoder.
    let expected: [(Nudge?, [UInt8])] = [
        (.yaw, [30, 0, 0, 0, 0, 0, 4, 6]),
        (.yawBack, [226, 255, 0, 0, 0, 0, 4, 6]),
        (.pitch, [0, 0, 0, 0, 30, 0, 4, 6]),
        (.pitchBack, [0, 0, 0, 0, 226, 255, 4, 6]),
        (.yaw30, [44, 1, 0, 0, 0, 0, 4, 20]),
        (.speedPulse, [100, 0, 0, 0, 0, 0, 128, 0]),
        (.pitchSpeed, [0, 0, 0, 0, 100, 0, 128, 0]),
        (.pitchSpeedBack, [0, 0, 0, 0, 156, 255, 128, 0]),
        (.rollSpeed30, [0, 0, 100, 0, 0, 0, 128, 0]),
        (.rollSpeedBack30, [0, 0, 156, 255, 0, 0, 128, 0]),
        (nil, [0, 0, 0, 0, 0, 0, 128, 0])
    ]
    let builder = DUMLPacketBuilder()
    for (index, pair) in expected.enumerated() {
        let parts = chunks(frame(pair.0, builder: builder))
        let parser = DUMLPacketParser()
        precondition(parts.map(\.count) == [20, 1] && parser.feed(parts[0]).isEmpty)
        let packets = parser.feed(parts[1])
        precondition(packets.count == 1)
        let packet = packets[0]
        precondition(packet.isValid && packet.sequence == index)
        precondition(packet.senderType == 2 && packet.receiverType == 4 && packet.cmdType == 0x40)
        precondition(packet.cmdSet == 4 && packet.cmdID == (pair.0 == nil || pair.0?.isSpeed == true ? 0x0C : 0x14))
        precondition(Array(packet.payload) == pair.1)
    }
    let id = UUID().uuidString
    precondition(isOM6("DJI OM 6-1234") && isOM6("OsmoMobile6_A") && !isOM6("OM60"))
    precondition(isOM6("OM6G-123ABC-2") && !isOM6("OM6Generic") && !isOM6("OM6G2"))
    precondition(!isOM6("DJI OM 4") && !isOM6(nil))
    precondition(Action.parse(["move", id, "yaw"]) == .move(UUID(uuidString: id)!, .yaw))
    precondition(Action.parse(["move", id, "yaw-30"]) == .move(UUID(uuidString: id)!, .yaw30))
    precondition(Action.parse(["monitor", id]) == .monitor(UUID(uuidString: id)!))
    precondition(Action.move(UUID(uuidString: id)!, .yaw).stopDelay == 0.75)
    precondition(Action.move(UUID(uuidString: id)!, .yaw30).stopDelay == 2.15)
    precondition(Action.move(UUID(uuidString: id)!, .speedPulse).stopDelay == 0.25)
    precondition(Action.move(UUID(uuidString: id)!, .pitchSpeed).stopDelay == 0.25)
    precondition(Action.move(UUID(uuidString: id)!, .pitchSpeedBack).stopDelay == 0.25)
    precondition(Action.move(UUID(uuidString: id)!, .rollSpeed30).stopDelay == 3.0)
    precondition(Action.move(UUID(uuidString: id)!, .rollSpeedBack30).stopDelay == 3.0)
    precondition(Action.parse(["move", id, "roll-speed-30"]) == .move(UUID(uuidString: id)!, .rollSpeed30))
    precondition(Action.parse(["move", id, "roll-speed-back-30"]) == .move(UUID(uuidString: id)!, .rollSpeedBack30))
    precondition(Action.move(UUID(uuidString: id)!, .rollSpeed30).requiresWithoutResponse)
    precondition(Action.move(UUID(uuidString: id)!, .rollSpeedBack30).requiresWithoutResponse)
    precondition(Action.parse(["nod", id]) == .nod(UUID(uuidString: id)!))
    precondition(Action.parse(["tilt-30", id]) == .tilt30(UUID(uuidString: id)!))
    precondition(Action.tilt30(UUID(uuidString: id)!).requiresWithoutResponse)
    precondition(Action.parse(["move", id, "90"]) == nil && Action.parse(["move", "all", "yaw"]) == nil)
    checkNodSequence()
    checkRollStream()
    print("PASS: payloads, CRCs, split writes, device/CLI filters, nod sequencing, and roll stream acknowledgement/cancellation/fixed-deadline checks passed offline.")
}
