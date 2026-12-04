import Foundation

// Read-only allowlist, not a command-space scanner. Names describe published
// protocol intent, not proven OM6 support. Unknown payloads remain raw.
final class TelemetryPoller {
    struct Query {
        let name: String
        let set: UInt8
        let command: UInt8
        let receiver: UInt8
        let interval: Double
    }
    static let queries: [Query] = [
        .init(name:"position",set:4,command:0x02,receiver:4,interval:1),
        .init(name:"temperature",set:4,command:0x45,receiver:4,interval:5),
        .init(name:"abnormal",set:4,command:0x27,receiver:4,interval:5),
        .init(name:"battery",set:5,command:0x06,receiver:4,interval:10),
        .init(name:"gimbal-type",set:4,command:0x1c,receiver:4,interval:60),
        .init(name:"stick",set:4,command:0x57,receiver:4,interval:2),
        .init(name:"handle",set:4,command:0x36,receiver:4,interval:10)
    ]
    private var due: [String:Double] = [:]
    private var failures: [String:Int] = [:]
    private var pending: (Query,UInt16,Double)?
    private var lastSent = -Double.infinity
    func next(now:Double) -> Query? {
        guard pending == nil, now-lastSent >= 0.5 else { return nil }
        return Self.queries.filter { now >= (due[$0.name] ?? 0) }
            .min { (due[$0.name] ?? 0) < (due[$1.name] ?? 0) }
    }
    func sent(_ query:Query,sequence:UInt16,now:Double) {
        pending=(query,sequence,now);lastSent=now;due[query.name]=now+query.interval
    }
    func receive(_ packet:DUMLPacket,now:Double) -> String? {
        guard packet.isValid, let (q,seq,at)=pending, now-at<=1,
              packet.sequence==seq,packet.cmdSet==q.set,packet.cmdID==q.command,
              packet.senderType==q.receiver,packet.senderIndex==0,
              packet.receiverType==2,packet.receiverIndex==0,packet.cmdType & 0x80 != 0 else { return nil }
        pending=nil;failures[q.name]=0;return q.name
    }
    func expire(now:Double) -> [[String:Any]] {
        guard let (q,_,at)=pending,now-at>1 else { return [] }
        pending=nil;let n=(failures[q.name] ?? 0)+1;failures[q.name]=n
        due[q.name]=now+min(120,5*pow(2,Double(min(n,5))))
        return [["name":q.name,"state":"unanswered","attempts":n]]
    }
}
