import TelegramRust

public final class VideoMessageMachine {
    public enum Phase: UInt8 { case idle, starting, recording, pausing, paused, stopping, finished, stopped, failed }

    public struct Take: Equatable {
        public let path: String
        public let seconds: Double

        public init(path: String, seconds: Double) { (self.path, self.seconds) = (path, seconds) }
    }

    public enum Event {
        case start, restore([Take]), ready, prepared
        case elapsed(Double)
        case ended(seconds: Double), joined(Int, Take?)
        case pause, resume(path: String), trim(Range<Double>, path: String), stop, cancel
        case deviceLost, failure
    }

    public enum Effect: Equatable {
        case openCapture, closeCapture
        case begin(String), end
        case join(Int, [String], range: Range<Double>?, path: String), abandonJoin
        case publish(Phase)
        case notStored(seconds: Double?, isSent: Bool)
        case remove([String])
    }

    public static let limit = 60.0, shortest = 0.5

    public private(set) var phase = Phase.idle
    public private(set) var result: Take?
    public private(set) var files: [String]
    public private(set) var segments: [Take] = []
    public private(set) var completed = 0.0
    public private(set) var isOriginalTake = true, isEnding = false, isTrimming = false
    private let machine: UInt64

    public init(path: String) {
        let input = [32] + Array(path.utf8)
        machine = telegram_helper_rules(0, input, input.count).object ?? 0
        files = [path]
    }

    deinit { _ = loom_bridge_free(machine) }

    public func handle(_ event: Event) -> [Effect] {
        let input = Self.encode(event)
        guard let bytes = telegram_helper_rules(machine, input, input.count).bytes else { return [] }
        var reply = TelegramRustReader(bytes)
        guard let phase = reply.u8().flatMap(Phase.init(rawValue:)), let flags = reply.u8(), let completed = reply.f64() else { return [] }
        let result = flags & 8 == 0 ? nil : Self.take(&reply)
        guard flags & 8 == 0 || result != nil, let files = Self.list(&reply, { $0.string() }),
              let segments = Self.list(&reply, Self.take), let effects = Self.list(&reply, Self.effect) else { return [] }
        (self.phase, self.result, self.files, self.segments, self.completed) = (phase, result, files, segments, completed)
        (isOriginalTake, isEnding, isTrimming) = (flags & 1 != 0, flags & 2 != 0, flags & 4 != 0)
        return effects
    }

    private static func encode(_ event: Event) -> [UInt8] {
        var input: [UInt8] = [33]
        func number(_ value: Double) { input.append(littleEndian: value.bitPattern) }
        func text(_ value: String) { input.append(counted: value.utf8) }
        func take(_ value: Take) {
            text(value.path)
            number(value.seconds)
        }
        switch event {
        case .start: input.append(0)
        case let .restore(takes):
            input.append(1)
            input.append(littleEndian: UInt32(takes.count))
            takes.forEach(take)
        case .ready: input.append(2)
        case .prepared: input.append(3)
        case let .elapsed(seconds):
            input.append(4)
            number(seconds)
        case let .ended(seconds):
            input.append(5)
            number(seconds)
        case let .joined(id, joined):
            input.append(6)
            input.append(littleEndian: Int64(id))
            input.append(joined == nil ? 0 : 1)
            if let joined { take(joined) }
        case .pause: input.append(7)
        case let .resume(path):
            input.append(8)
            text(path)
        case let .trim(range, path):
            input.append(9)
            number(range.lowerBound)
            number(range.upperBound)
            text(path)
        case .stop: input.append(10)
        case .cancel: input.append(11)
        case .deviceLost: input.append(12)
        case .failure: input.append(13)
        }
        return input
    }

    private static func list<Item>(_ reply: inout TelegramRustReader, _ item: (inout TelegramRustReader) -> Item?) -> [Item]? {
        guard let count = reply.items(of: 1) else { return nil }
        var items: [Item] = []
        for _ in 0 ..< count {
            guard let next = item(&reply) else { return nil }
            items.append(next)
        }
        return items
    }

    private static func take(_ reply: inout TelegramRustReader) -> Take? {
        guard let path = reply.string(), let seconds = reply.f64() else { return nil }
        return Take(path: path, seconds: seconds)
    }

    private static func effect(_ reply: inout TelegramRustReader) -> Effect? {
        switch reply.u8() {
        case 0: return .openCapture
        case 1: return .closeCapture
        case 2: return reply.string().map(Effect.begin)
        case 3: return .end
        case 4:
            guard let id = reply.u64(), let paths = list(&reply, { $0.string() }), let isRanged = reply.u8() else { return nil }
            var range: Range<Double>?
            if isRanged != 0 {
                guard let lower = reply.f64(), let upper = reply.f64(), lower <= upper else { return nil }
                range = lower ..< upper
            }
            return reply.string().map { .join(Int(truncatingIfNeeded: id), paths, range: range, path: $0) }
        case 5: return .abandonJoin
        case 6: return reply.u8().flatMap(Phase.init(rawValue:)).map(Effect.publish)
        case 7:
            guard let isKnown = reply.u8() else { return nil }
            let seconds = isKnown == 0 ? nil : reply.f64()
            guard isKnown == 0 || seconds != nil, let isSent = reply.u8() else { return nil }
            return .notStored(seconds: seconds, isSent: isSent != 0)
        case 8: return list(&reply, { $0.string() }).map(Effect.remove)
        default: return nil
        }
    }
}
