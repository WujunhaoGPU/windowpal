import Foundation

// All timestamps are monotonic seconds, supplied explicitly so timing is testable.
final class RollStream {
    typealias Effect = NodSequence.Effect
    enum Phase: String { case idle, warmup, preflight, streaming, segmentStop, pause, observe, finished }
    private struct Leg {
        let nudge: Nudge
        let duration: Double
    }
    private(set) var phase: Phase = .idle
    private(set) var deadline: Double?
    private(set) var sequence: UInt16?
    private let legs: [Leg]
    private(set) var segmentIndex = 0
    var segmentCount: Int { legs.count }
    var segmentDuration: Double { legs[segmentIndex].duration }
    private var nudge: Nudge { legs[segmentIndex].nudge }
    private var drained = false
    private var acknowledged = false
    private var stopRequested = false
    private var cancelled = false
    private var failure: String?

    init(nudge: Nudge) {
        precondition(nudge.isRollCalibration)
        legs = [Leg(nudge: nudge, duration: 3)]
    }

    private init(legs: [Leg]) { self.legs = legs }

    static func tilt30() -> RollStream {
        RollStream(legs: [Leg(nudge: .rollSpeed30, duration: 3),
                          Leg(nudge: .rollSpeedBack30, duration: 6),
                          Leg(nudge: .rollSpeed30, duration: 3)])
    }

    func start() -> [Effect] {
        guard phase == .idle else { return [] }
        phase = .warmup
        return [.note("raw roll refreshed every 150ms; \(legs.count) segment(s), fixed per-segment deadlines after first complete submission; opposite sides and return are approximate"), .wait(0.75)]
    }

    func willSend(sequence: UInt16) {
        self.sequence = sequence
        drained = false
        acknowledged = false
    }

    func frameDrained(now: Double) -> [Effect] {
        guard !drained else { return [] }
        drained = true
        if phase == .streaming {
            if deadline == nil { deadline = now + segmentDuration }
            if stopRequested || cancelled || failure != nil || now >= deadline! {
                return stop()
            }
            return [.wait(min(0.15, deadline! - now))]
        }
        if phase == .preflight || phase == .segmentStop {
            return acknowledged ? afterZero() : [.wait(2)]
        }
        return []
    }

    func receive(_ packet: DUMLPacket) -> [Effect] {
        guard phase == .preflight || phase == .streaming || phase == .segmentStop,
              packet.isValid, packet.sequence == sequence,
              packet.senderType == 4, packet.senderIndex == 0,
              packet.receiverType == 2, packet.receiverIndex == 0,
              packet.cmdType & 0x80 != 0, packet.cmdSet == 4, packet.cmdID == 0x0C else { return [] }
        let note = Effect.note("ACK phase=\(phase.rawValue) segment=\(segmentIndex + 1)/\(segmentCount) seq=\(packet.sequence) payload=\(packet.payload.map { String(format: "%02x", $0) }.joined())")
        guard packet.payload == Data([0, 0]) else {
            failure = "Unknown/nonzero roll reply at seq \(packet.sequence)"
            if phase == .streaming { return [note] + stop() }
            return [note] + finish(3, failure!)
        }
        guard !acknowledged else { return [] }
        acknowledged = true
        if phase == .preflight || phase == .segmentStop {
            return [note] + (drained ? afterZero() : [])
        }
        // The fixed deadline and next refresh timer are never moved by an ACK.
        return [note]
    }

    func elapsed(now: Double) -> [Effect] {
        switch phase {
        case .warmup:
            phase = .preflight
            return [.send(nil)]
        case .streaming:
            if !acknowledged { failure = "Missing roll motion ACK for seq \(sequence.map(String.init) ?? "unknown"); stopping without another refresh" }
            if cancelled || failure != nil || stopRequested || (deadline.map { now >= $0 } ?? false) {
                return stop()
            }
            guard drained else { return [] }
            // Leave a full ACK interval for the last refresh. A fresh frame near
            // the hard deadline must not be rejected merely because it is still in flight.
            if let deadline, deadline - now <= 0.15 { return [.wait(deadline - now)] }
            return [.send(nudge)]
        case .pause:
            guard !cancelled, failure == nil else { return stop() }
            segmentIndex += 1
            deadline = nil
            stopRequested = false
            phase = .streaming
            return [.send(nudge)]
        case .preflight, .segmentStop:
            return finish(3, "Missing zero-speed ACK in \(phase.rawValue); stop is unconfirmed; no more roll frames sent")
        case .observe:
            return finish(cancelled ? 130 : failure == nil ? 0 : 3,
                          failure ?? (cancelled ? "Roll cancelled; zero-speed acknowledged" : "Roll stream ended; zero-speed acknowledged; actual angle requires telemetry and observation"))
        default: return []
        }
    }

    // Independent of the ordinary timer: writes/refreshes cannot extend the total run.
    func deadlineReached(now: Double, segment: Int? = nil) -> [Effect] {
        if let segment, segment != segmentIndex { return [] }
        guard phase == .streaming, let deadline, now >= deadline else { return [] }
        return elapsed(now: now)
    }

    func cancel() -> [Effect] {
        cancelled = true
        switch phase {
        case .idle, .warmup, .preflight: return finish(130, "Cancelled before roll motion")
        case .streaming, .pause: return stop()
        case .observe: return finish(130, "Roll cancelled; zero-speed already acknowledged")
        default: return []
        }
    }

    private func stop() -> [Effect] {
        stopRequested = true
        // Do not replace the trailing CRC byte of a frame blocked by BLE flow control.
        guard drained else { return [] }
        phase = .segmentStop
        return [.send(nil)]
    }

    private func afterZero() -> [Effect] {
        if phase == .preflight {
            guard !cancelled else { return finish(130, "Cancelled before roll motion") }
            phase = .streaming
            return [.send(nudge)]
        }
        if !cancelled && failure == nil && segmentIndex + 1 < legs.count {
            phase = .pause
            return [.wait(0.4)]
        }
        phase = .observe
        return [.wait(1.25)]
    }

    private func finish(_ code: Int32, _ message: String) -> [Effect] {
        phase = .finished
        return [.finish(code, message)]
    }
}

func checkRollStream() {
    func ack(_ seq: UInt16, result: [UInt8] = [0, 0]) -> DUMLPacket {
        var bytes = DUMLPacketBuilder().build(senderType: 4, receiverType: 2, cmdType: 0x80,
                                             cmdSet: 4, cmdID: 0x0C, payload: Data(result))
        bytes[6] = UInt8(seq & 0xff); bytes[7] = UInt8(seq >> 8)
        let crc = CRC16.compute(Array(bytes.dropLast(2)))
        bytes[bytes.count - 2] = UInt8(crc & 0xff); bytes[bytes.count - 1] = UInt8(crc >> 8)
        return DUMLPacketParser().feed(bytes)[0]
    }
    func ready(_ nudge: Nudge = .rollSpeed30) -> RollStream {
        let s = RollStream(nudge: nudge)
        _ = s.start(); precondition(s.elapsed(now: 100) == [.send(nil)])
        s.willSend(sequence: 1); precondition(s.frameDrained(now: 100) == [.wait(2)])
        precondition(s.receive(ack(0)).isEmpty)
        precondition(s.receive(ack(1)).contains(.send(nudge)))
        s.willSend(sequence: 2)
        precondition(s.frameDrained(now: 100) == [.wait(0.15)] && s.deadline == 103)
        return s
    }
    let good = ready()
    precondition(good.receive(ack(2)).allSatisfy { if case .note = $0 { return true }; return false })
    precondition(good.elapsed(now: 100.15) == [.send(.rollSpeed30)])
    good.willSend(sequence: 3); _ = good.frameDrained(now: 100.16); _ = good.receive(ack(3))
    precondition(good.deadline == 103) // Refresh completion never moves the deadline.
    precondition(good.deadlineReached(now: 102.999).isEmpty)
    precondition(good.deadlineReached(now: 103) == [.send(nil)])
    good.willSend(sequence: 4); _ = good.frameDrained(now: 103)
    precondition(good.receive(ack(4)).contains(.wait(1.25)))
    guard case .finish(0, _) = good.elapsed(now: 104.25).last else { preconditionFailure("Successful stream failed") }

    let missing = ready()
    precondition(missing.elapsed(now: 100.15) == [.send(nil)] && missing.phase == .segmentStop)
    missing.willSend(sequence: 3); _ = missing.frameDrained(now: 100.15); _ = missing.receive(ack(3))
    guard case .finish(3, _) = missing.elapsed(now: 101.40).last else { preconditionFailure("Missing motion ACK did not fail") }

    let late = ready(.rollSpeedBack30)
    _ = late.receive(ack(2))
    precondition(late.elapsed(now: 104) == [.send(nil)]) // Late timer cannot send one extra motion.

    let boundary = ready()
    _ = boundary.receive(ack(2))
    let remaining = boundary.elapsed(now: 102.90)
    guard case .wait(let duration) = remaining.first else { preconditionFailure("Refreshed inside final ACK window") }
    precondition(abs(duration - 0.10) < 0.000001 && boundary.deadline == 103)
    precondition(boundary.deadlineReached(now: 103) == [.send(nil)])
    boundary.willSend(sequence: 3); _ = boundary.frameDrained(now: 103); _ = boundary.receive(ack(3))
    guard case .finish(0, _) = boundary.elapsed(now: 104.25).last else { preconditionFailure("Final ACK window reported a false failure") }

    let partial = ready()
    _ = partial.receive(ack(2)); _ = partial.elapsed(now: 100.15); partial.willSend(sequence: 3)
    precondition(partial.deadlineReached(now: 103).isEmpty) // Preserve half-frame boundary.
    precondition(partial.frameDrained(now: 103.1) == [.send(nil)] && partial.phase == .segmentStop)
    precondition(partial.deadline == 103)

    let cancelled = ready()
    precondition(cancelled.cancel() == [.send(nil)])
    cancelled.willSend(sequence: 3); _ = cancelled.frameDrained(now: 100.1); _ = cancelled.receive(ack(3))
    guard case .finish(130, _) = cancelled.elapsed(now: 101.35).last else { preconditionFailure("Cancel did not stop") }

    let rejected = ready()
    precondition(rejected.receive(ack(2, result: [1, 0])).contains(.send(nil)))
    let noStop = ready(); _ = noStop.cancel(); noStop.willSend(sequence: 3); _ = noStop.frameDrained(now: 100)
    guard case .finish(3, _) = noStop.elapsed(now: 102).last else { preconditionFailure("Missing stop ACK succeeded") }
    let before = RollStream(nudge: .rollSpeed30); _ = before.start()
    guard case .finish(130, _) = before.cancel().last else { preconditionFailure("Early cancel moved") }

    func beginTilt() -> RollStream {
        let s = RollStream.tilt30()
        _ = s.start(); _ = s.elapsed(now: 100); s.willSend(sequence: 1)
        _ = s.frameDrained(now: 100)
        precondition(s.receive(ack(1)).contains(.send(.rollSpeed30)))
        s.willSend(sequence: 2); _ = s.frameDrained(now: 100)
        precondition(s.segmentIndex == 0 && s.segmentCount == 3 && s.deadline == 103)
        return s
    }
    func firstPause(_ s: RollStream) {
        _ = s.receive(ack(2))
        precondition(s.deadlineReached(now: 103, segment: 0) == [.send(nil)])
        s.willSend(sequence: 3); _ = s.frameDrained(now: 103)
        precondition(s.receive(ack(3)).contains(.wait(0.4)) && s.phase == .pause)
    }
    let tilt = beginTilt()
    firstPause(tilt)
    precondition(tilt.elapsed(now: 103.4) == [.send(.rollSpeedBack30)])
    precondition(tilt.segmentIndex == 1 && tilt.deadline == nil)
    tilt.willSend(sequence: 4); _ = tilt.frameDrained(now: 103.4); _ = tilt.receive(ack(4))
    precondition(abs(tilt.deadline! - 109.4) < 0.000001)
    // A queued callback from the previous segment is harmless, even at a much later time.
    precondition(tilt.deadlineReached(now: 120, segment: 0).isEmpty && tilt.phase == .streaming)
    guard case .wait(let tail) = tilt.elapsed(now: 109.3).first else { preconditionFailure("Second segment refreshed inside last ACK interval") }
    precondition(abs(tail - 0.1) < 0.000001)
    precondition(tilt.deadlineReached(now: 109.4, segment: 1) == [.send(nil)])
    tilt.willSend(sequence: 5); _ = tilt.frameDrained(now: 109.4)
    precondition(tilt.receive(ack(5)).contains(.wait(0.4)))
    precondition(tilt.elapsed(now: 109.8) == [.send(.rollSpeed30)] && tilt.segmentIndex == 2)
    tilt.willSend(sequence: 6); _ = tilt.frameDrained(now: 109.8); _ = tilt.receive(ack(6))
    precondition(abs(tilt.deadline! - 112.8) < 0.000001)
    precondition(tilt.deadlineReached(now: 120, segment: 1).isEmpty)
    precondition(tilt.deadlineReached(now: 112.8, segment: 2) == [.send(nil)])
    tilt.willSend(sequence: 7); _ = tilt.frameDrained(now: 112.8)
    precondition(tilt.receive(ack(7)).contains(.wait(1.25)))
    guard case .finish(0, _) = tilt.elapsed(now: 114.05).last else { preconditionFailure("Three-segment tilt did not finish") }

    let paused = beginTilt(); firstPause(paused)
    precondition(paused.cancel() == [.send(nil)])
    paused.willSend(sequence: 4); _ = paused.frameDrained(now: 103.1)
    precondition(paused.receive(ack(4)).contains(.wait(1.25)) && paused.phase == .observe)
    guard case .finish(130, _) = paused.elapsed(now: 104.35).last else { preconditionFailure("Pause cancellation resumed next segment") }
    precondition(paused.segmentIndex == 0)

    let noContinue = beginTilt()
    precondition(noContinue.elapsed(now: 100.15) == [.send(nil)])
    noContinue.willSend(sequence: 3); _ = noContinue.frameDrained(now: 100.15)
    precondition(noContinue.receive(ack(3)).contains(.wait(1.25)) && noContinue.phase == .observe)
    guard case .finish(3, _) = noContinue.elapsed(now: 101.4).last else { preconditionFailure("Missing motion ACK continued another segment") }
    precondition(noContinue.segmentIndex == 0)

    let missingSegmentStop = beginTilt(); _ = missingSegmentStop.receive(ack(2))
    _ = missingSegmentStop.deadlineReached(now: 103, segment: 0)
    missingSegmentStop.willSend(sequence: 3); _ = missingSegmentStop.frameDrained(now: 103)
    guard case .finish(3, _) = missingSegmentStop.elapsed(now: 105).last else { preconditionFailure("Missing segment stop ACK continued") }
    precondition(missingSegmentStop.segmentIndex == 0)
}
