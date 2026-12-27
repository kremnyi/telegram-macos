import os
import random
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
os.chdir(here)
rules = here.parents[1] / "packages/TelegramCallsCore/Sources/CallRules"

def source(name):
    return "".join(line for line in (rules / ("GroupCall" + name + ".swift")).read_text().splitlines(True)
                   if not line.startswith("import ")).replace("package ", "")

speakers = source("Speakers")
speakers = (speakers.split("    private let speakingParticipants")[0].replace("private var participants", "var participants")
            + "    var audible: [(PeerId,UInt32,Float,Bool)] = []\n    func update"
            + speakers.split("    func update")[1].split("        self.speakingParticipants.set")[0]
            + "        audible = " + speakers.split("self.audioLevels.set(.single(")[1].split("))")[0]
            + "\n    }\n}\nfunc collectSpeaking" + speakers.split("func collectSpeaking")[1])
types = source("Types").split("public struct PresentationGroupCallState: Equatable {")[1].split("    public var presentationEndpointId")[0].replace("public ", "")
stubs = r'''
import Foundation
typealias PeerId = Int64
extension Int64 { var id: Int64 { self & 255 }; func _internalGetInt64Value() -> Int64 { self } }
struct Peer { var id: Int64; init(_ n: Int64) { id = n }; init(_ p: Peer) { id = p.id } }
typealias SendAsPeer = Int
enum JoinGroupCallResult { enum ConnectionMode { case rtc, broadcast(isExternalStream: Bool) } }
enum JoinGroupCallError { case anonymousNotAllowed, tooManyParticipants, generic }
typealias EngineGroupCallDescription = GroupCallInfo
struct DefaultMute { var isMuted, canChange: Bool }
struct Messages { var isEnabled, canChange: Bool; var sendPaidMessagesStars: Int64? }
struct GroupCallInfo {
    var id: Int64 = 5, accessHash: Int64 = 6, participantCount = 1, streamDcId: Int32? = 4, title: String? = "old"
    var scheduleTimestamp: Int32? = 50, subscribedToScheduled = true, recordingStartTimestamp: Int32? = 40, sortAscending = false
    var defaultParticipantsAreMuted: DefaultMute?, messagesAreEnabled: Messages?, isVideoEnabled = false, unmutedVideoLimit = 0, isCreator = true
}
enum GroupCallParticipantsContext {
    struct Participant {
        struct MuteState { var canUnmute, mutedByYou: Bool }
        struct VideoDescription { var endpointId: String; var ssrcGroups: [Int]; var audioSsrc: UInt32?; var isPaused: Bool }
        enum Id: Equatable { case peer(Int64), other }
        var id: Id, peer: Peer?, ssrc: UInt32?, videoDescription: VideoDescription?, presentationDescription: VideoDescription?
        var joinTimestamp: Int32, raiseHandRating: Int?, hasRaiseHand: Bool = false, activityTimestamp: Double?, activityRank: Int?
        var muteState: MuteState?, volume: Int32?, about: String?, joinedVideo: Bool = false, paidStarsTotal: Int64?
        static func compare(lhs: Self, rhs: Self, sortAscending: Bool) -> Bool {
            sortAscending ? lhs.joinTimestamp < rhs.joinTimestamp : lhs.joinTimestamp > rhs.joinTimestamp
        }
    }
    struct State {
        typealias MessagesAreEnabled = Messages
        var adminIds: Set<PeerId>, isCreator: Bool, defaultParticipantsAreMuted: DefaultMute, messagesAreEnabled: Messages
        var defaultSendAs: PeerId?, recordingStartTimestamp: Int32?, title: String?, scheduleTimestamp: Int32?
        var subscribedToScheduled: Bool, totalCount: Int, sortAscending: Bool, isVideoEnabled: Bool, unmutedVideoLimit: Int
    }
}
protocol CachedPeerData {}
enum Member { case admin(Int64), creator(Int64), member(Int64)
    var peerId: Int64 { switch self { case .admin(let n), .creator(let n), .member(let n): return n } }
}
struct Members { var participants: [Member] }
struct CachedGroupData: CachedPeerData { var participants: Members? }
'''
driver = r'''
typealias P = GroupCallParticipantsContext.Participant
typealias Level = (Int64, UInt32, Float, Bool)
func bit(_ b: Bool) -> Int { b ? 1 : 0 }
func opt<T>(_ n: T?) -> String { n.map { String(describing:$0) } ?? "-" }
func mute(_ m: P.MuteState?) -> Int { m.map { bit($0.canUnmute) + 2*bit($0.mutedByYou) } ?? -1 }
func show(_ info: GroupCallInfo) -> String {
    let m = info.defaultParticipantsAreMuted!
    return [String(info.participantCount), opt(info.streamDcId), opt(info.title), opt(info.scheduleTimestamp),
        String(bit(info.subscribedToScheduled)), opt(info.recordingStartTimestamp), String(bit(info.sortAscending)),
        String(bit(m.isMuted)),String(bit(m.canChange)),opt(info.messagesAreEnabled?.sendPaidMessagesStars),
        String(bit(info.isVideoEnabled)),String(info.unmutedVideoLimit),String(bit(info.isCreator))].joined(separator:",")
}
func answer(_ line: String) -> String {
    var words = line.split(separator:" ").makeIterator()
    func word() -> String { String(words.next()!) }
    func num() -> Int { Int(word())! }
    let kind = word(), flags = num()
    func b(_ n: Int) -> Bool { flags & (1 << n) != 0 }
    switch kind {
    case "A":
        let now = Double(bitPattern:UInt64(word())!), context = SpeakingParticipantsContext()
        var history = [Int64:Double](), out = [String]()
        for time in [0,flags] {
            var levels = [Level]()
            for _ in 0..<num() { levels.append((Int64(word())!,UInt32(word())!,Float(bitPattern:UInt32(word())!),num()==1)) }
            context.update(levels:levels, at:Int32(time))
            let active = context.participants.mapValues(\.ssrc)
            let report = collectSpeakingParticipantsToReport(speakingParticipants:active,previousTimestamps:&history,now:out.isEmpty ? 0 : now)
            out.append(context.audible.map { "\($0.0):\($0.1):\($0.2.bitPattern):\(bit($0.3))" }.joined(separator:","))
            out.append(active.keys.sorted().map { "\($0):\(active[$0]!):\(context.participants[$0]!.timestamp)" }.joined(separator:","))
            out.append(report.keys.sorted().map { "\($0):\(report[$0]!)" }.joined(separator:","))
            out.append(history.keys.sorted().map { "\($0):\(history[$0]!.bitPattern)" }.joined(separator:","))
        }
        return out.joined(separator:"|")
    case "B":
        var people = [P](), mapping = [UInt32:GroupCallSsrcMapping](), members = [Member]()
        for i in 0..<num() {
            let id = Int64(word())!, mic = UInt32(word()), screen = UInt32(word()), role = num()
            members.append([Member.member(id),.creator(id),.admin(id)][role])
            let video = screen.map { P.VideoDescription(endpointId:"",ssrcGroups:[],audioSsrc:$0,isPaused:false) }
            let p = P(id:id == -1 ? .other : .peer(id),peer:id == -1 ? nil : Peer(id),ssrc:mic,videoDescription:nil,presentationDescription:video,joinTimestamp:Int32(i+1),raiseHandRating:nil,activityTimestamp:nil,activityRank:nil,muteState:nil,volume:nil,about:nil,paidStarsTotal:nil)
            people.append(p)
            mapping.record(p)
        }
        let users = groupCallUsers(of:[0,1,3,UInt32.max],in:people)
        let admins = groupAdminIds(CachedGroupData(participants:Members(participants:members)))
        people.appendStream(of:Peer(1),joinTimestamp:0,sortAscending:b(0))
        let stream = people.first { $0.videoDescription != nil }!
        let owners = mapping.keys.sorted().map { "\($0):\(mapping[$0]!.peerId):\(bit(mapping[$0]!.isPresentation))" }
        let names = users.keys.sorted().map { "\($0):\(users[$0]!)" }
        return [owners.joined(separator:","),names.joined(separator:","),admins.map(String.init).joined(separator:","),
            people.map { String($0.joinTimestamp) }.joined(separator:","),"\(stream.ssrc!):\(stream.videoDescription!.endpointId):\(mute(stream.muteState))"].joined(separator:"|")
    case "C":
        let modes: [JoinGroupCallResult.ConnectionMode] = [.rtc,.broadcast(isExternalStream:false),.broadcast(isExternalStream:true)]
        let action = GroupCallJoinConnectionAction.resolve(connectionMode:modes[(flags >> 4)%3],hasStreamPlayer:b(6))
        let join: Int
        switch action { case .rtc: join=0; case .streamPlayerBroadcast: join=1; case .callContextBroadcast: join=2; case .remove: join=3 }
        let phases: [GroupCallSessionPhase] = [.requesting,.active(scheduled:true),.active(scheduled:false),.established]
        let t = GroupCallSessionTransition(previous:phases[flags&3],next:phases[(flags>>2)&3])
        let net = GroupCallNetworkTransition(isConnected:b(7),isCurrentlyConnecting:b(8) ? b(9) : nil)
        let code = groupCallJoinErrorCode([JoinGroupCallError.generic,.anonymousNotAllowed,.tooManyParticipants][(flags>>10)%3])
        let leave = groupCallToLeave(active:b(12) ? GroupCallInfo() : nil,known:b(13) ? GroupCallInfo(id:7,accessHash:8) : nil)
        let v = participantAudioVolume(volume:Int32(word()),mutedByYou:b(14) ? b(15) : nil)
        let m = filteredSelfMuteState(b(16) ? P.MuteState(canUnmute:b(17),mutedByYou:b(18)) : nil,isReconnectingAsSpeaker:b(19),isRtcConnection:b(20))
        return "\(join) \(bit(t.wantsJoin)) \(bit(t.resetsConnectingState)) \(t.postTransition) \(bit(net.mappedState == .connected)) \(bit(net.nextIsCurrentlyConnecting)) \(net.checkCallAction) \(opt(code)) \(opt(leave?.id)) \(opt(leave?.accessHash)) \(opt(v?.bitPattern)) \(mute(m))"
    default:
        let messages = Messages(isEnabled:b(0),canChange:b(1),sendPaidMessagesStars:b(2) ? 7 : nil)
        var v = PresentationGroupCallState.initialValue(myPeerId:2,title:"old",scheduledTimestamp:50,subscribedToScheduled:b(3),isStream:b(4),isChannel:b(5),isConference:b(6),isMuted:b(7),messagesEnabled:messages)
        let initial = "\(mute(v.muteState)) \(bit(v.networkState == .connecting)) \(opt(v.sendPaidMessageStars))"
        let s = GroupCallParticipantsContext.State(adminIds:b(8) ? [1] : [],isCreator:b(9),defaultParticipantsAreMuted:.init(isMuted:b(10),canChange:b(11)),messagesAreEnabled:messages,defaultSendAs:b(12) ? 3 : nil,recordingStartTimestamp:b(13) ? 60 : nil,title:b(14) ? word() : nil,scheduleTimestamp:b(15) ? 70 : nil,subscribedToScheduled:b(16),totalCount:9,sortAscending:b(17),isVideoEnabled:b(18),unmutedVideoLimit:30)
        v.adminIds = [2]
        if b(19) { v.defaultParticipantMuteState = .muted }
        v.applyGroupCallState(s,adminIds:b(20) ? (b(21) ? [1] : []) : nil,accountPeerId:1,updateSubscribedToScheduled:b(22))
        let info = GroupCallInfo(defaultParticipantsAreMuted:b(23) ? .init(isMuted:false,canChange:true) : nil)
        let state = "\(bit(v.canManageCall)) \(v.adminIds.first ?? 0) \(opt(v.defaultParticipantMuteState)) \(opt(v.title)) \(opt(v.scheduleTimestamp)) \(bit(v.subscribedToScheduled)) \(opt(v.recordingStartTimestamp)) \(opt(v.defaultSendAs)) \(opt(v.sendPaidMessageStars)) \(bit(v.isStream)) \(bit(v.isChannel)) \(bit(v.isConference))"
        return "\(initial) \(state) \(show(info.summaryInfo(from:s))) \(show(info.startedInfo(from:s)))"
    }
}
if CommandLine.arguments.count > 1 {
    let count = Int(CommandLine.arguments[1])!, rounds = Int(CommandLine.arguments[2])!
    let levels: [Level] = (0..<count).map { (Int64($0),UInt32($0),$0%2 == 0 ? 0.3 : 0.001,true) }
    let context = SpeakingParticipantsContext()
    var sum = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<rounds {
        context.update(levels:levels,at:Int32(i))
        sum += context.participants.count + context.audible.count
    }
    print(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(rounds)/1000,sum)
} else {
    while let line = readLine() { print(answer(line)) }
}
'''

def cases():
    rng = random.Random(4493)
    pick = rng.choice
    peers = [-1, 0, 1, 2, 257, 513, -2**63, 2**63-1]
    sources = [0, 1, 2, 3, 2**32-1]
    levels = [0, 0x80000000, 0x7fc00000, 0xff800000, 0x7f800000, 0x3dcccccc, 0x3dcccccd,
              0x3dccccce, 0x3a83126e, 0x3a83126f, 0x3a831270, 0x3f800000]
    times = [0, 1<<63, 0x7ff0000000000000, 0xfff0000000000000, 0x7ff8000000000000,
             0x3ff0000000000000, 0x3ff0000000000001, 0x3fefffffffffffff]
    for i in range(50000):
        a = ["A",pick([-2**31,-1,0,1,2,3,4,2**31-1]),pick(times)]
        for _ in range(2):
            n = 4096 if i == 49999 else rng.randrange(9)
            a.append(n)
            for _ in range(n):
                a.extend([pick(peers),pick(sources),pick(levels) if i%2 else rng.getrandbits(32),rng.randrange(2)])
        yield " ".join(map(str,a))
        n = 4096 if i == 49999 else rng.randrange(10)
        values = ["B", i%2, n]
        for _ in range(n):
            values.extend([pick(peers),pick(sources+["-"]),pick(sources+["-"]),rng.randrange(3)])
        yield " ".join(map(str,values))
        yield f"C {rng.getrandbits(21)} {pick(['-',-2**31,2**31-1,0,1,5000,rng.randrange(-100000,100000)])}"
        yield f"D {rng.getrandbits(24)} {pick(['שלום','👩‍💻','é','é','مرحبا'])}"

subprocess.run(["cargo","build","--release","-p","telegram-group-call","--example","compare"],check=True)
rust = Path(os.getenv("CARGO_TARGET_DIR",here.parent/"target")).resolve() / "release/examples/compare"
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)/"main.swift"
    swift = path.with_suffix("")
    connection = source("Connection").split("func answeredEvenIfItFails")[0]
    path.write_text(stubs + "struct PresentationGroupCallState {" + types + "}\n" + speakers + "\n"
                    + source("StateUpdates") + "\n" + connection + source("SessionTransition") + driver)
    subprocess.run(["swiftc","-O",path,"-o",swift],check=True)
    if "--bench" in sys.argv:
        for count in [16,1024]:
            rounds = 200000 // count
            times = [[],[]]
            for i in range(9):
                for j in [i%2,1-i%2]:
                    time, checksum = subprocess.check_output([[swift,rust][j],str(count),str(rounds)],text=True).split()
                    assert int(checksum) == rounds*count
                    times[j].append(float(time))
            print(count, "Swift Rust min/median us", [(min(t),statistics.median(t)) for t in times])
    else:
        samples = list(cases())
        data = "\n".join(samples)+"\n"
        expected, actual = [subprocess.check_output([exe],input=data,text=True).splitlines() for exe in (swift,rust)]
        assert len(samples) == len(expected) == len(actual)
        bad = [i for i,(a,b) in enumerate(zip(expected,actual)) if a!=b]
        for i in bad[:3]:
            print(samples[i][:200],expected[i][:200],actual[i][:200])
        print(len(samples),"cases,",len(bad),"differences")
        if bad:
            sys.exit(1)
        if "--record" in sys.argv:
            Path("tests/swift.txt").write_text("".join(f"{case} => {answer}\n" for case,answer in zip(samples[:400],expected)))
