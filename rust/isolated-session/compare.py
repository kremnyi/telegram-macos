from pathlib import Path
import subprocess
import sys
import tempfile

here = Path(__file__).resolve().parent
src = here.parents[1] / "packages/PlatformServices/Sources/PlatformServices"
service = (src / "IsolatedService.swift").read_text()


def section(start, end):
    return service[service.index(start):service.index(end, service.index(start))]


swift = (src / "IsolatedMessage.swift").read_text()
swift += section("public enum IsolatedRequestPriority", "public final class IsolatedRequestHandle")
swift += section("public enum IsolatedServiceError", "public struct IsolatedHelper")
swift += section("public struct IsolatedLimits", "final class UnavailableIsolatedService")
swift += (src / "IsolatedFrame.swift").read_text()
swift += (src / "IsolatedSession.swift").read_text()
swift += r"""
func operation(_ lane: UInt32?, _ progress: Bool) -> IsolatedOperation {
    IsolatedOperation(id: .echo, maximumRequestBytes: 4096, maximumReplyBytes: 8, timeLimit: 2,
        requestAttachments: .none, replyAttachments: .none, lane: lane, reportsProgress: progress,
        validateRequest: { _ in true }, validateReply: { _,_ in true })
}
func packet(_ kind: IsolatedFrame.Kind, _ g: UInt64, _ id: UInt64 = 0, _ detail: UInt32 = 0, _ data: Data = Data()) -> Data {
    IsolatedFrame(.init(kind:kind,generation:g,requestID:id,operation:.init(rawValue:id == 0 ? 0 : 1),detail:detail),payload:data).encoded
}
func code(_ error: IsolatedServiceError) -> UInt32 {
    switch error {
    case .unavailable: return 1
    case .unsupportedOperation: return 2
    case .invalidRequest: return 3
    case .overloaded: return 4
    case .cancelled: return 5
    case .deadlineExceeded: return 6
    case .timeLimitExceeded: return 7
    case .connectionLost: return 8
    case .crashed: return 9
    case .invalidReply: return 10
    case let .rejected(c): return 20+c.rawValue
    case .protocolViolation(.unexpectedFrame): return 31
    case .protocolViolation(.excessLength): return 32
    case .protocolViolation(.shortLength): return 33
    default: fatalError()
    }
}
let digits = Array("0123456789abcdef".utf8)
func hex(_ m:IsolatedMessage) -> String {
    var bytes = [UInt8]()
    for x in m.data { bytes.append(digits[Int(x>>4)]); bytes.append(digits[Int(x&15)]) }
    return String(decoding:bytes,as:UTF8.self)
}
func answer(_ seed:Int) -> String {
    var state = UInt64(seed)
    func roll(_ n:Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state >> 32) % n
    }
    var l = IsolatedLimits()
    l.maximumRequests=6; l.maximumBytes=24; l.requestLifetime=5; l.startupTime=2; l.maximumFailedStarts=2
    l.maximumLossesPerMinute=3; l.idleTime=1; l.userRequestsAheadOfBackground=2; l.refusesPausedRequests=seed%2==1
    var a = IsolatedSession(limits:l,concurrency:1+roll(3),waiting:roll(3),messages:.init(maximumBytes:8))
    var s = "", now = 0.0, lease:UInt64 = 0
    for i in 0..<16 {
        let action = i<3 ? 0 : i==3 ? 16 : roll(25), x = roll(65536)
        if i>=4 { now += [0.0,0.015625,0.125,0.25,1.0,3.0,61.0,0.0][roll(8)] }
        let g = a.generation, id = UInt64(1+x%5)
        switch action {
        case 0...5:
            let lane = UInt32((x>>5)%4), op = operation(lane<2 ? lane : nil, x&4 != 0)
            let timeout = [0.0,0.25,1.0,2.0,9.0,Double.infinity,Double.nan,-0.0][(x>>7)%8]
            let data = Data(repeating:UInt8(truncatingIfNeeded:x),count:(x>>10)%13)
            let key = a.submit(op,message:.init(data),timeout:timeout,priority:x&1==0 ? .user : .background,now:now)
            s += "Q\(key),"
        case 6,7: a.cancel(id,onlyWaiting:x&8 != 0,now:now)
        case 8: a.tick(now:now)
        case 9: lease=a.lease(now:now); s += "A\(lease),"
        case 10: a.post(.init(Data(repeating:7,count:x%10)),under:lease,now:now)
        case 11: a.giveUp(under:lease,now:now)
        case 12: a.release(lease,now:now)
        case 13: a.disconnect(generation:g,culprits:[id],now:now)
        case 14: a.endIfIdle(now:now)
        case 15: a.invalidate()
        default:
            let bytes:Data
            switch action {
            case 16: bytes=packet(.ready,g)
            case 17: bytes=packet(.message,g,0,0,Data([42]))
            case 18: bytes=packet(.progress,g,id,UInt32(x))
            case 19: bytes=packet(.failure,g,id,UInt32(1+x%5))
            case 20: bytes=Data([0,0,0,1])
            default: bytes=packet(.reply,g,id,0,Data(repeating:11,count:(x>>3)%10))
            }
            let epoch = x&128==0 && i != 3 ? g+1 : g, cut = bytes.count/2
            a.receive(.init(bytes.prefix(cut)),generation:epoch,now:now)
            precondition(a.nextCandidate(generation:epoch,now:now) == nil)
            a.receive(.init(bytes.dropFirst(cut)),generation:epoch,now:now)
            if let c = a.nextCandidate(generation:epoch,now:now) {
                s += "V\(c.generation):\(c.requestID):\(hex(c.request)):\(hex(c.reply)),"
                if x&256 != 0 { a.cancel(id,now:now) }
                a.settle(c,isValid:x&512 != 0,now:now)
            }
        }
        for e in a.takeEffects() {
            switch e {
            case let .launch(g): s += "L\(g),"
            case let .send(m,_): s += "S\(hex(m)),"
            case let .terminate(g): s += "T\(g),"
            case let .progress(id,f): s += "P\(id):\(f.bitPattern),"
            case let .message(m): s += "M\(hex(m)),"
            case let .complete(id,.success(m)): s += "C\(id):\(hex(m)),"
            case let .complete(id,.failure(e)): s += "E\(id):\(code(e)),"
            case let .lost(id): s += "X\(id),"
            }
        }
        let u = a.usage, wake = a.nextWake.map { String($0.bitPattern) } ?? "-"
        s += "\(a.generation):\(a.isReady ? 1 : 0):\(u.requests):\(u.bytes):\(wake);"
    }
    return s
}
func batch(_ n:Int) -> Int {
    var a = IsolatedSession(limits:.init(),concurrency:4)
    for _ in 0..<n {
        _ = a.submit(operation(nil,false),message:.init(Data(repeating:43,count:64)),timeout:2,now:0)
    }
    a.receive(.init(packet(.ready,1)),generation:1,now:0)
    _ = a.nextCandidate(generation:1,now:0)
    for i in 1...n {
        a.receive(.init(packet(.reply,1,UInt64(i),0,Data(repeating:44,count:8))),generation:1,now:0)
        a.settle(a.nextCandidate(generation:1,now:0)!,isValid:true,now:0)
    }
    var sum=0
    for e in a.takeEffects() {
        switch e {
        case let .send(m,_),let .complete(_,.success(m)): sum += m.data.count
        default: break
        }
    }
    return sum
}
if let arg = CommandLine.arguments.dropFirst().first, let n = Int(arg) {
    let start = DispatchTime.now().uptimeNanoseconds
    var sum=0
    for _ in 0..<(16384/n) { sum += batch(n) }
    print(n,sum,Double(DispatchTime.now().uptimeNanoseconds-start)/1e6/Double(16384/n))
} else {
    for seed in 0..<200000 { print(seed,answer(seed)) }
}
"""


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "main.swift"
        path.write_text(swift)
        subprocess.run(["swiftc", "-O", path, "-o", path.with_suffix("")], check=True)
        reference = subprocess.Popen([path.with_suffix("")], stdout=subprocess.PIPE)
        actual = subprocess.Popen(["cargo", "run", "--release", "--example", "compare"], cwd=here, stdout=subprocess.PIPE)
        count = differences = 0
        records = []
        for a, b in zip(reference.stdout, actual.stdout, strict=True):
            if count % 501 == 0:
                records.append(a)
            if a != b:
                if differences < 3:
                    i = next((i for i, pair in enumerate(zip(a,b)) if pair[0] != pair[1]), min(len(a),len(b)))
                    print(count, i, a[max(0,i-24):i+60], b[max(0,i-24):i+60])
                differences += 1
            count += 1
        assert reference.wait() == actual.wait() == 0
        print(f"{count} cases, {differences} differences")
        assert count == 200000 and differences == 0
        if "--record" in sys.argv:
            (here / "tests/swift.txt").write_bytes(b"".join(records))
