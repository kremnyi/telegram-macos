import argparse
import random
import struct
import tempfile
import subprocess
from pathlib import Path

crate = Path(__file__).resolve().parent
packages = crate.parents[1] / "packages"
SOURCES = [
    "PlatformServices/Sources/PlatformServices/IsolatedPayload.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottiePayload.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottieFrameBatch.swift",
    "TelegramXPC/Sources/LottieRenderCore/LottieRenderLimits.swift",
]

stubs = r"""
import Foundation

public enum IsolatedFailureCode: UInt32, Error, CaseIterable {
    case malformedInput = 1, unsupportedInput, resourceLimit, cancelled, internalError
}
public enum IsolatedFrame { public static let maximumPayloadBytes = 64 << 20 }
"""

harness = r"""
func bytes(_ hex: Substring) -> Data {
    if hex == "-" { return Data() }
    var out: [UInt8] = []
    var high: UInt8? = nil
    for c in hex.utf8 {
        let digit = c >= 97 ? c - 87 : c - 48
        if let h = high { out.append(h << 4 | digit); high = nil } else { high = digit }
    }
    return Data(out)
}
func hex(_ data: Data) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    for byte in data { out.append(digits[Int(byte >> 4)]); out.append(digits[Int(byte & 15)]) }
    return String(decoding: out, as: UTF8.self)
}
while let line = readLine() {
    let fields = line.split(separator: " ")
    let operation = LottieOperation(rawValue: UInt32(fields[0])!)!
    let body = bytes(fields[1]), reply = bytes(fields[2])
    let duration = Double(bitPattern: UInt64(fields[3])!)
    var request = "refused"
    if let payload = LottiePayload(operation, body: body) {
        request = "\(payload.operation.rawValue):\(hex(payload.encode()!)):\(payload.acceptsReply(reply) ? 1 : 0)"
    }
    let open = LottieOpenReply(reply).map { hex($0.encode()) } ?? "-"
    let frameBytes = max(0, reply.count - LottieRenderReply.timingBytes)
    let timing = LottieRenderReply.duration(reply, frameBytes: frameBytes).map { Int64(bitPattern: $0.bitPattern) } ?? -1
    let written = LottieRenderReply.encode(Data(), duration: duration.isNaN ? 0 : duration)
    print("\(request) \(open) \(timing) \(hex(written))")
}
"""


def bits(value):
    return struct.unpack("<Q", struct.pack("<d", value))[0]


def generated(seed, count):
    rng = random.Random(seed)
    edges = [-2**31, -1, 0, 1, 2, 3, 4, 5, 16, 64, 512, 16383, 16384, 16385, 69632, 69633, 100000, 100001, 2**31 - 1]
    channels = [0.0, -0.0, 0.5, 1.0, 2.0, -3.0, float("nan"), float("inf"), 1e-300]
    special = [0.0, -0.0, -1.0, 1e-9, 0.5, 15.999999999, 16.0, 17.0, 1e30, float("inf"), float("-inf"), float("nan")]

    def text(payload):
        return struct.pack(">I", len(payload)) + payload

    def identifier():
        return struct.pack(">q", rng.choice([1, 2, 7, 0, -1, 2**63 - 1]))

    def batch():
        width = rng.choice([1, 4, 100, 512, 4096, 16384]) if rng.random() < 0.8 else rng.choice(edges)
        height = rng.choice([1, 4, 100, 512, 4096, 16384]) if rng.random() < 0.8 else rng.choice(edges)
        row = width * 4 + rng.choice([0, 0, 0, 4, 4096, 2, -4])
        values = [rng.choice([0, 5, 99999, 100000]) if rng.random() < 0.9 else rng.choice(edges),
                  rng.choice([1, 1, 2, 4]) if rng.random() < 0.9 else rng.choice(edges),
                  rng.choice([1, 2]) if rng.random() < 0.9 else rng.choice(edges),
                  width, height, max(-2**31, min(row, 2**31 - 1))]
        return struct.pack(">6i", *values)

    def color():
        path = rng.choice([b"a", "Слой.é".encode(), b"\xef\xbb\xbfa", b"\xef\xbb\xbf", b"", b"\xff", b"x" * 1024,
                           b"x" * 1025, b"\xed\xa0\x80", b"a\0b"]) if rng.random() < 0.5 else b"Body.Fill"
        return text(path) + b"".join(struct.pack(">d", rng.choice(channels) if rng.random() < 0.25 else rng.random())
                                     for _ in range(3))

    for _ in range(count):
        operation = rng.choice([1, 3, 4, 5, 6, 7])
        if operation == 1:
            options = rng.randbytes(rng.choice([0, 3, 1024, 1025]) if rng.random() < 0.3 else rng.randrange(8))
            body = text(options) + text(rng.randbytes(rng.choice([0, 1, 5, 40])))
        elif operation == 4:
            body = identifier()
        elif operation == 7:
            body = b""
        else:
            colors = [color() for _ in range(rng.choice([0, 0, 1, 2, 5]))]
            if rng.random() < 0.01:
                colors = [color() for _ in range(rng.choice([256, 257]))]
            body = identifier() + batch() + struct.pack(">I", len(colors)) + b"".join(colors)
        damage = rng.random()
        if damage < 0.06:
            body = body[:rng.randrange(len(body) + 1)]
        elif damage < 0.1:
            body += rng.randbytes(rng.randrange(1, 9))
        elif damage < 0.16 and body:
            body = bytearray(body)
            body[rng.randrange(len(body))] ^= 1 << rng.randrange(8)
            body = bytes(body)
        kind = rng.random()
        if kind < 0.3:
            start = rng.choice([0, 1, -1, 50])
            reply = identifier() + struct.pack(">3i", start, rng.choice([start, 100000, 100001, 10]), rng.choice([0, 1, 30, 240, 241]))
        elif kind < 0.55:
            size = rng.choice([0, 0, 4, 16, 64, 4 * 4 * 4, 2 * 64])
            reply = bytes(size) + struct.pack(">Q", rng.choice([0, 1, 10**9, 16 * 10**9, 16 * 10**9 + 1, 2**64 - 1]))
        else:
            reply = rng.randbytes(rng.choice([0, 0, 7, 8, 20, 21]))
        duration = rng.choice(special) if rng.random() < 0.4 else rng.uniform(-1, 20)
        yield f"{operation} {body.hex() or '-'} {reply.hex() or '-'} {bits(duration)}"


policy_harness = r"""
package enum IsolatedServiceError: Error {
    case crashed, timeLimitExceeded, invalidReply, connectionLost, protocolViolation, unavailable, overloaded
}
typealias IsolatedLease = Int
typealias IsolatedService = Int

extension LottieIsolatedClient {
    func run(_ seed: Int) -> String {
        var state=UInt64(seed+1), now=0.0, out="", active=[Int]()
        policy.clock={now}
        func next(_ count:Int)->Int {
            state=state &* 6364136223846793005 &+ 1442695040888963407
            return Int(state>>33)%count
        }
        let durations:[Double]=[.nan,.infinity,-.infinity,-0.0,0.5,0.50001,2,4,.greatestFiniteMagnitude]
        let steps=[0.0,0.25,1,14.999,15,30,300,600,3600,3601]
        let errors:[IsolatedServiceError]=[.crashed,.timeLimitExceeded,.invalidReply,.connectionLost,.protocolViolation,.unavailable,.overloaded]
        for j in 0..<20 {
            let key=next(3), op=next(22), n=next(1000)
            let a=LottieIsolatedAnimation(id:Int64(key+1),start:0,end:10,fps:30,key:key)
            switch op {
            case 0...6: failed(errors[op],key,"test")
            case 7: now+=steps[n%steps.count]
            case 8: _=lost(0)
            case 9: policy.recordCleanLoop(key,since:now-Double(n%3)+1)
            case 10: _=policy.recordSlowRender(key,duration:durations[n%9],frames:Int32(n%5))
            case 11,12: policy.recordFailure(key)
            case 13: policy.recordSuspicion(key,"test",crash:n%4)
            case 14,15: if !policy.isPoisoned(key) {live.insert(a)}
            case 16: live.remove(a)
            case 17...19:
                let bytes=(1+n%4)<<24
                startFrames(freeing:0,adding:WaitingFrames(animation:a,bytes:bytes){ok in
                    out+=(ok ? "+":"-")+String(j)
                    if ok {active.append(bytes)}
                })
            default: if !active.isEmpty {startFrames(freeing:active.removeFirst())}
            }
            out+=":\(policy.failureCount(key))\(policy.suspicionCount(key))"
            out+=policy.hasTerminalFailure(key) ? "t":(policy.isPoisoned(key) ? "b":".")
            out+="\(live.count)\(frameBytes>>24)\(waiting.count)"
        }
        waiting=[]
        return out
    }
}
if CommandLine.arguments.count>1 {
    let count=Int(CommandLine.arguments[1])!, runs=65536/count
    let start=DispatchTime.now().uptimeNanoseconds
    var sum=0
    for _ in 0..<runs {
        let p=LottieRenderPolicy()
        var now=0.0
        p.clock={now}
        for key in 0..<count {
            now+=0.25
            p.charge(.connectionLost,to:key,crash:key,while:"test")
            if !p.isPoisoned(key){sum+=p.suspicionCount(key)}
        }
    }
    print(sum,Double(DispatchTime.now().uptimeNanoseconds-start)/Double(runs))
} else {
    for i in 0..<200000 {print(LottieIsolatedClient().run(i))}
}
"""


def compare_policy(out, record):
    core = packages / "TelegramXPC/Sources/LottieRenderCore"
    source = (core / "LottieIsolatedClient.swift").read_text()
    def section(start, end):
        return source[source.index(start):source.index(end, source.index(start))]
    client = "".join([
        section("public struct LottieIsolatedAnimation", "public struct LottieRenderedFrames"),
        "final class LottieIsolatedClient {\n",
        section("    private struct WaitingFrames", "    package var frameSurface"),
        section("    private let lock", "    public init"),
        section("    private func startFrames", "    package func draw"),
        section("    private func failed", "    private func makeLease"),
        "    private func makeLease(_ service: Int) -> Int { service }\n",
        source[source.index("    private func lost"):],
    ])
    sources = [*SOURCES, "TelegramXPC/Sources/LottieRenderCore/LottieRenderPolicy.swift"]
    code = [stubs] + [(packages / name).read_text().replace("import PlatformServices", "") for name in sources]
    main = out / "main.swift"
    main.write_text("\n".join([*code, client, policy_harness]))
    swift = out / "policy"
    subprocess.run(["swiftc", "-O", "-package-name", "lottie", main, "-o", swift], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "policy", "--target-dir", out / "target"],
                   check=True, cwd=crate)
    rust = out / "target/release/examples/policy"
    expected = subprocess.check_output([swift]).splitlines()
    actual = subprocess.check_output([rust]).splitlines()
    assert len(expected) == len(actual) == 200000
    different = [i for i in range(len(expected)) if expected[i] != actual[i]]
    print(len(expected), "sequences,", len(different), "differences")
    if different:
        i = different[0]
        raise SystemExit((i, expected[i], actual[i]))
    if record:
        (out / "policy.txt").write_bytes(b"\n".join(expected[:400]) + b"\n")
    for count in (8, 2048):
        times = {swift: [], rust: []}
        for i in range(5):
            for program in ([swift, rust] if i % 2 == 0 else [rust, swift]):
                total, elapsed = subprocess.check_output([program, str(count)]).split()
                assert int(total) == 65536
                times[program].append(float(elapsed))
        print(count, "stickers, median ns (Swift, Rust)", *(sorted(v)[2] for v in times.values()))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path, nargs="?")
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--seed", type=int, default=4493)
    parser.add_argument("--record", action="store_true")
    args = parser.parse_args()
    if args.out is None:
        with tempfile.TemporaryDirectory() as tmp:
            compare_policy(Path(tmp), False)
        return
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    parts = [(packages / name).read_text(encoding="utf-8").replace("import Foundation\n", "").replace("import PlatformServices\n", "")
             for name in SOURCES]
    (out / "main.swift").write_text(stubs + "".join(parts) + harness, encoding="utf-8")
    swift = out / "reference"
    subprocess.run(["swiftc", "-O", "-package-name", "lottie", "-module-cache-path", out / "modules", out / "main.swift",
                    "-o", swift], check=True, cwd=out)
    subprocess.run(["cargo", "build", "--release", "--example", "requests", "--target-dir", out / "target",
                    "--config", "profile.release.overflow-checks=true"], check=True, cwd=crate)
    cases = list(generated(args.seed, args.count))
    data = "".join(case + "\n" for case in cases).encode()
    expected = subprocess.check_output([swift], input=data).decode().splitlines()
    actual = subprocess.check_output([out / "target/release/examples/requests"], input=data).decode().splitlines()
    differences = [i for i, (left, right) in enumerate(zip(expected, actual, strict=True)) if left != right]
    for i in differences[:3]:
        print(cases[i][:600], "\nSwift", expected[i][:400], "\nRust ", actual[i][:400])
    refused = sum(answer.startswith("refused") for answer in expected)
    accepted = sum(answer.split()[0].endswith(":1") for answer in expected)
    print(f"{len(cases)} cases, {len(differences)} differences; refused {refused}, reply accepted {accepted}")
    if args.record and not differences:
        short = [(case, answer) for case, answer in zip(cases, expected) if len(case) < 600][:300]
        (out / "recorded.txt").write_text("".join(f"{case}\t{answer}\n" for case, answer in short), encoding="utf-8")
    if not differences:
        compare_policy(out, args.record)
    raise SystemExit(int(bool(differences)))


if __name__ == "__main__":
    main()
