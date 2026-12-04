import Foundation
@main struct TelemetryPollerTests {
    static func main() {
        let p=TelemetryPoller(),builder=DUMLPacketBuilder(),parser=DUMLPacketParser()
        let q=p.next(now:0)!
        precondition(q.name=="position")
        p.sent(q,sequence:0,now:0)
        precondition(p.next(now:0.6)==nil)
        let wrong=builder.build(senderType:4,receiverType:2,cmdType:0x80,cmdSet:4,cmdID:0x0c,payload:Data([0,0]))
        precondition(p.receive(parser.feed(wrong)[0],now:0.2)==nil)
        builder.resetSequence()
        let correct=builder.build(senderType:4,receiverType:2,cmdType:0x80,cmdSet:4,cmdID:2,payload:Data(repeating:0,count:6))
        precondition(p.receive(parser.feed(correct)[0],now:0.3)=="position")
        precondition(p.next(now:0.4)==nil)
        let second=p.next(now:0.5)!
        p.sent(second,sequence:1,now:0.5)
        precondition(p.expire(now:1.6).count==1)
        precondition(p.next(now:1.6)?.name != second.name)
        precondition(p.expire(now:2).isEmpty)
        let allowed:Set<UInt8>=[2,0x45,0x27,6,0x1c,0x57,0x36]
        precondition(TelemetryPoller.queries.allSatisfy{allowed.contains($0.command)})
        print("Telemetry poller: matching, timeout, backoff, rate cap and read allowlist passed; no BLE opened.")
    }
}
