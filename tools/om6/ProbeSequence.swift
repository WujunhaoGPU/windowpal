import Foundation

// One connection owns both halves. Timers are driven by the Swift process, not its parent.
// Opposite pitch pulses make a round trip; the first pulse's visible direction is unconfirmed.
final class NodSequence {
    enum Phase: String { case idle, warmup, preflight, outbound, stopOutbound, pause, returning, stopFinal, observe, finished }
    enum Effect: Equatable {
        case send(Nudge?)
        case wait(Double)
        case note(String)
        case finish(Int32, String)
    }
    private(set) var phase: Phase = .idle
    private(set) var sequence: UInt16?
    private var drained = false
    private var acknowledged = false
    private var cancelled = false
    private var failure: String?

    func start() -> [Effect] {
        guard phase == .idle else { return [] }
        phase = .warmup
        return [.note("opposite pitch round trip: raw+100/-100 for 600ms each, 400ms pause; first pulse's visible direction unconfirmed"), .wait(0.75)]
    }

    func willSend(sequence: UInt16) {
        self.sequence = sequence
        drained = false
        acknowledged = false
    }

    func frameDrained() -> [Effect] {
        guard !drained else { return [] }
        drained = true
        if phase == .outbound || phase == .returning {
            if cancelled || failure != nil { return sendStop(final: true) }
            // An ACK never extends this deadline, including an ACK that arrives late.
            return [.wait(0.60)]
        }
        if phase == .preflight || phase == .stopOutbound || phase == .stopFinal {
            return acknowledged ? afterZero() : [.wait(2)]
        }
        return []
    }

    func receive(_ packet: DUMLPacket) -> [Effect] {
        guard phase == .preflight || phase == .outbound || phase == .stopOutbound || phase == .returning || phase == .stopFinal,
              packet.isValid, packet.sequence == sequence,
              packet.senderType == 4, packet.senderIndex == 0,
              packet.receiverType == 2, packet.receiverIndex == 0,
              packet.cmdType & 0x80 != 0, packet.cmdSet == 4, packet.cmdID == 0x0C else { return [] }
        let note = Effect.note("ACK phase=\(phase.rawValue) seq=\(packet.sequence) payload=\(packet.payload.map { String(format: "%02x", $0) }.joined())")
        // The only observed successful reply on this OM 6 is exactly 00 00.
        guard packet.payload == Data([0, 0]) else {
            failure = "Unknown/nonzero reply in \(phase.rawValue); no further motion allowed"
            if phase == .outbound || phase == .returning {
                return [note] + (drained ? sendStop(final: true) : [])
            }
            return [note] + finish(3, failure!)
        }
        guard !acknowledged else { return [] }
        acknowledged = true
        if phase == .preflight || phase == .stopOutbound || phase == .stopFinal {
            return [note] + (drained ? afterZero() : [])
        }
        return [note]
    }

    func elapsed() -> [Effect] {
        switch phase {
        case .warmup:
            phase = .preflight
            return [.send(nil)]
        case .outbound, .returning:
            if !acknowledged { failure = "Missing motion ACK in \(phase.rawValue); stopping without continuing" }
            return sendStop(final: phase == .returning || cancelled || failure != nil)
        case .pause:
            guard !cancelled else { return sendStop(final: true) }
            phase = .returning
            return [.send(.pitchSpeedBack)]
        case .preflight, .stopOutbound, .stopFinal:
            return finish(3, "Missing zero-speed ACK in \(phase.rawValue); device stop is unconfirmed; no further motion sent")
        case .observe:
            return finish(cancelled ? 130 : failure == nil ? 0 : 3,
                          failure ?? (cancelled ? "Cancelled; zero-speed acknowledged, no return motion" : "Nod sequence finished; final zero-speed acknowledged; verify physical pose from observation"))
        default: return []
        }
    }

    func cancel() -> [Effect] {
        cancelled = true
        switch phase {
        case .idle, .warmup, .preflight:
            return finish(130, "Cancelled before motion")
        case .outbound, .returning:
            // Finish any partially submitted DUML frame before submitting zero speed.
            return drained ? sendStop(final: true) : []
        case .pause:
            return sendStop(final: true)
        case .observe:
            return finish(130, "Cancelled; zero-speed already acknowledged")
        default: return []
        }
    }

    private func sendStop(final: Bool) -> [Effect] {
        phase = final ? .stopFinal : .stopOutbound
        return [.send(nil)]
    }

    private func afterZero() -> [Effect] {
        if phase == .preflight {
            guard !cancelled else { return finish(130, "Cancelled before motion") }
            phase = .outbound
            return [.send(.pitchSpeed)]
        }
        if phase == .stopOutbound && !cancelled && failure == nil {
            phase = .pause
            return [.wait(0.40)]
        }
        phase = .observe
        return [.wait(1.25)]
    }

    private func finish(_ code: Int32, _ message: String) -> [Effect] {
        phase = .finished
        return [.finish(code, message)]
    }
}

// Deterministic checks use explicit timer advancement and real DUML parsing; no Bluetooth.
func checkNodSequence() {
    func ack(_ seq: UInt16, result: [UInt8] = [0, 0], receiver: UInt8 = 2) -> DUMLPacket {
        let builder = DUMLPacketBuilder()
        var bytes = builder.build(senderType: 4, receiverType: receiver, cmdType: 0x80,
                                  cmdSet: 4, cmdID: 0x0C, payload: Data(result))
        bytes[6] = UInt8(seq & 0xff)
        bytes[7] = UInt8(seq >> 8)
        let crc = CRC16.compute(Array(bytes.dropLast(2)))
        bytes[bytes.count - 2] = UInt8(crc & 0xff)
        bytes[bytes.count - 1] = UInt8(crc >> 8)
        return DUMLPacketParser().feed(bytes)[0]
    }
    func ready() -> NodSequence {
        let s = NodSequence()
        precondition(s.start().contains(.wait(0.75)))
        precondition(s.elapsed() == [.send(nil)])
        s.willSend(sequence: 1)
        precondition(s.frameDrained() == [.wait(2)])
        precondition(s.receive(ack(0)).isEmpty && s.receive(ack(1, receiver: 3)).isEmpty)
        precondition(s.receive(ack(1)).contains(.send(.pitchSpeed)))
        s.willSend(sequence: 2)
        precondition(s.frameDrained() == [.wait(0.60)])
        return s
    }
    let good = ready()
    precondition(!good.receive(ack(2)).contains(.wait(0.60))) // ACK cannot reset pulse timer.
    precondition(good.elapsed() == [.send(nil)] && good.phase == .stopOutbound)
    good.willSend(sequence: 3)
    precondition(good.receive(ack(3)).allSatisfy { if case .note = $0 { return true }; return false })
    precondition(good.frameDrained() == [.wait(0.40)] && good.phase == .pause)
    precondition(good.elapsed() == [.send(.pitchSpeedBack)])
    good.willSend(sequence: 4)
    precondition(good.frameDrained() == [.wait(0.60)])
    _ = good.receive(ack(4))
    precondition(good.elapsed() == [.send(nil)])
    good.willSend(sequence: 5)
    _ = good.frameDrained()
    precondition(good.receive(ack(5)).contains(.wait(1.25)))
    guard case .finish(0, _) = good.elapsed().last else { preconditionFailure("Successful sequence did not finish") }

    let noMoveACK = ready()
    precondition(noMoveACK.elapsed() == [.send(nil)] && noMoveACK.phase == .stopFinal)
    noMoveACK.willSend(sequence: 3)
    _ = noMoveACK.frameDrained()
    _ = noMoveACK.receive(ack(3))
    guard case .finish(3, _) = noMoveACK.elapsed().last else { preconditionFailure("Missing motion ACK allowed return") }

    let noStopACK = ready()
    _ = noStopACK.receive(ack(2)); _ = noStopACK.elapsed()
    noStopACK.willSend(sequence: 3); _ = noStopACK.frameDrained()
    guard case .finish(3, _) = noStopACK.elapsed().last else { preconditionFailure("Missing stop ACK allowed return") }

    let reject = ready()
    precondition(reject.receive(ack(2, result: [1, 0])).contains(.send(nil)))
    precondition(reject.phase == .stopFinal)

    let cancel = ready()
    precondition(cancel.cancel() == [.send(nil)] && cancel.phase == .stopFinal)
    cancel.willSend(sequence: 3); _ = cancel.frameDrained(); _ = cancel.receive(ack(3))
    guard case .finish(130, _) = cancel.elapsed().last else { preconditionFailure("Cancellation returned or succeeded") }

    let partial = NodSequence()
    _ = partial.start(); _ = partial.elapsed(); partial.willSend(sequence: 1)
    _ = partial.frameDrained(); _ = partial.receive(ack(1)); partial.willSend(sequence: 2)
    precondition(partial.cancel().isEmpty)
    precondition(partial.frameDrained() == [.send(nil)] && partial.phase == .stopFinal)

    let preflight = NodSequence()
    _ = preflight.start(); _ = preflight.elapsed(); preflight.willSend(sequence: 1); _ = preflight.frameDrained()
    guard case .finish(3, _) = preflight.elapsed().last else { preconditionFailure("Missing preflight ACK started motion") }
    let before = NodSequence(); _ = before.start()
    guard case .finish(130, _) = before.cancel().last else { preconditionFailure("Early cancellation failed") }
    precondition(before.elapsed().isEmpty)
}
