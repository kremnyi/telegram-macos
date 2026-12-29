import Foundation
import PlatformServices
import TelegramRust

public final class LottieFrameSource: FrameSourceProviding {
    private struct LoadID: Hashable {
        let key: String
        let generation: UInt64
    }

    private final class CancelSlot {
        var isCancelled = false
        var cancel: (() -> Void)?
    }

    private enum Action {
        case loadBytes(String, UInt64)
        case cancelBytes(String, UInt64)
        case helperOpen(String, UInt64, LottieRenderOptions)
        case cancelOpen(String, UInt64)
        case helperRender(UInt64, String, UInt64, Int64, LottieFrameBatch, [LottieColorValue])
        case cancelRender(UInt64)
        case helperClose(Int64)
        case resolveName(String, UInt64, String, String)
        case dropBytes(String)
    }

    private enum Reply {
        case openReady(String, FrameSourceInfo)
        case openFailed(String, FrameSourceFailure)
        case framesReady(UInt64, Int, Bool, UInt32, UInt32, Int, Bool)
        case framesFailed(UInt64, FrameSourceFailure)
    }

    private static let maximumStringBytes = 32 * 1024

    private let client: LottieIsolatedClient
    private let handle: UInt64
    private let lock = NSLock()
    private let loadQueue = DispatchQueue(label: "org.telegram.LottieFrameSource.load", qos: .userInitiated, attributes: .concurrent)
    private var nextToken: UInt64 = 0
    private var loaders: [String: [(UInt64, FrameSourceLoader)]] = [:]
    private var resolvedLoads: [LoadID: FrameSourceLoader] = [:]
    private var resolvers: [String: (String) -> FrameSourceResolved?] = [:]
    private var cachedBytes: [String: Data] = [:]
    private var loadSlots: [LoadID: CancelSlot] = [:]
    private var openSlots: [LoadID: CancelSlot] = [:]
    private var renderSlots: [UInt64: CancelSlot] = [:]
    private var animations: [Int64: LottieIsolatedAnimation] = [:]
    private weak var sink: FrameSourceSink?

    public convenience init(client: LottieIsolatedClient) {
        self.init(client: client, maxInFlight: IsolatedHelper.lottieRender.maximumConcurrentRequests)
    }

    package init(client: LottieIsolatedClient, maxInFlight: Int) {
        self.client = client
        let bytes = Array(IsolatedWriter.write { $0.put(UInt32(max(1, maxInFlight))) })
        handle = telegram_frame_source_open(0, bytes, bytes.count).object ?? 0
    }

    deinit {
        if handle != 0 { _ = loom_bridge_free(handle) }
    }

    public func attach(_ sink: FrameSourceSink?) { lock.withLock { self.sink = sink } }

    public func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) {
        guard !prefix.isEmpty, !prefix.contains(where: { ".:,[]=".contains($0) }) else { return }
        lock.withLock { if resolvers[prefix] == nil { resolvers[prefix] = resolver } }
    }

    public func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
        let input = Self.encode(1) { Self.write(descriptor, to: &$0) }
        let registered: (String, UInt64)? = lock.withLock {
            guard let reply = call(input), let key = IsolatedReader.read(Data(reply), { try $0.string(maximum: Self.maximumStringBytes) }) else { return nil }
            nextToken += 1
            let token = nextToken
            loaders[key, default: []].append((token, load))
            return (key, token)
        }
        guard let (key, token) = registered else { return nil }
        return FrameSourceRegistration(key: key) { [weak self] in self?.unregister(key, token: token) }
    }

    public func open(_ key: String) { send(2) { $0.put(key) } }

    public func frames(_ request: UInt64, key: String, first: Int, count: Int, step stepBy: Int, width: Int32, height: Int32) {
        guard first >= 0, count >= 0, stepBy >= 0, width >= 0, height >= 0 else {
            lock.withLock { sink }?.framesFailed(request, reason: .invalidRequest)
            return
        }
        send(7) {
            $0.put(request)
            $0.put(key)
            for value in [first, count, stepBy] { $0.put(UInt64(value)) }
            $0.put(UInt32(width))
            $0.put(UInt32(height))
        }
    }

    public func close(_ key: String) { send(11) { $0.put(key) } }

    private func unregister(_ key: String, token: UInt64) {
        let input = Self.encode(12) { $0.put(key) }
        lock.withLock {
            if var list = loaders[key] {
                list.removeAll { $0.0 == token }
                loaders[key] = list.isEmpty ? nil : list
            }
            _ = call(input)
        }
    }

    private func call(_ bytes: [UInt8]) -> [UInt8]? {
        guard handle != 0 else { return nil }
        return telegram_frame_source_step(handle, bytes, bytes.count).bytes
    }

    private func send(_ op: UInt8, pixels: (UInt64, Data)? = nil, onReopenMismatch: (() -> Void)? = nil, _ fill: (inout IsolatedWriter) -> Void) {
        let input = Self.encode(op, fill)
        guard let (actions, replies) = lock.withLock({ call(input).flatMap(Self.decodeStep) }) else { return }
        if let onReopenMismatch, replies.contains(where: {
            if case .framesFailed(_, .invalidReply) = $0 { return true }
            return false
        }) {
            onReopenMismatch()
        }
        actions.forEach(perform)
        for reply in replies { deliver(reply, pixels: pixels) }
    }

    private func attachCancel(_ slot: CancelSlot, _ cancel: @escaping () -> Void) {
        let immediate = lock.withLock { () -> Bool in
            if slot.isCancelled { return true }
            slot.cancel = cancel
            return false
        }
        if immediate { cancel() }
    }

    private func cancelSlot<Key: Hashable>(_ key: Key, in slots: inout [Key: CancelSlot], extra: (() -> Void)? = nil) {
        let cancel = lock.withLock { () -> (() -> Void)? in
            extra?()
            guard let slot = slots.removeValue(forKey: key) else { return nil }
            slot.isCancelled = true
            defer { slot.cancel = nil }
            return slot.cancel
        }
        cancel?()
    }

    private func perform(_ action: Action) {
        switch action {
        case let .resolveName(key, generation, prefix, name):
            let id = LoadID(key: key, generation: generation)
            guard let resolver = lock.withLock({ resolvers[prefix] }) else { return failResolve(key, generation, .unknownKey) }
            loadQueue.async { [weak self] in
                guard let self else { return }
                guard let resolved = resolver(name) else { return self.failResolve(key, generation, .unknownKey) }
                self.lock.withLock { self.resolvedLoads[id] = resolved.load }
                self.send(13) {
                    $0.put(key)
                    $0.put(generation)
                    Self.write(resolved.descriptor, to: &$0)
                }
            }
        case let .loadBytes(key, generation):
            let id = LoadID(key: key, generation: generation)
            let slot = CancelSlot()
            let loader: FrameSourceLoader? = lock.withLock {
                loadSlots[id] = slot
                return resolvedLoads.removeValue(forKey: id) ?? loaders[key]?.last?.1
            }
            guard let loader else {
                lock.withLock { _ = loadSlots.removeValue(forKey: id) }
                return send(4) {
                    $0.put(key)
                    $0.put(generation)
                }
            }
            loadQueue.async { [weak self] in
                guard let self, !self.lock.withLock({ slot.isCancelled }) else { return }
                let doneLock = NSLock()
                var finished = false
                if let cancel = loader({ [weak self] loaded in
                    let first = doneLock.withLock { () -> Bool in
                        guard !finished else { return false }
                        finished = true
                        return true
                    }
                    guard first, let self else { return }
                    let active = self.lock.withLock { () -> Bool in
                        guard self.loadSlots.removeValue(forKey: id) != nil else { return false }
                        if let loaded { self.cachedBytes[key] = loaded.data }
                        return true
                    }
                    guard active else { return }
                    if let loaded {
                        let tintable: UInt8 = loaded.tintable.map { $0 ? 2 : 1 } ?? 0
                        self.send(3) {
                            $0.put(key)
                            $0.put(generation)
                            $0.put(UInt64(loaded.data.count))
                            $0.put(tintable)
                        }
                    } else {
                        self.send(4) {
                            $0.put(key)
                            $0.put(generation)
                        }
                    }
                }) {
                    self.attachCancel(slot, cancel)
                }
            }
        case let .cancelBytes(key, generation):
            let id = LoadID(key: key, generation: generation)
            cancelSlot(id, in: &loadSlots) { self.resolvedLoads.removeValue(forKey: id) }
        case let .helperOpen(key, generation, options):
            let id = LoadID(key: key, generation: generation)
            let slot = CancelSlot()
            let data = lock.withLock { () -> Data? in
                openSlots[id] = slot
                return cachedBytes[key]
            }
            guard let data else {
                lock.withLock { _ = openSlots.removeValue(forKey: id) }
                return failOpen(key, generation, .loadFailed, retryable: false)
            }
            if let req = client.openCancelable(data, options: options, completion: { [weak self] result in
                guard let self else { return }
                self.lock.withLock { _ = self.openSlots.removeValue(forKey: id) }
                switch result {
                case let .success(animation):
                    self.lock.withLock { self.animations[animation.id] = animation }
                    self.send(5, onReopenMismatch: { self.client.policy.recordFailure(animation.key, "reopened with other timing") }) {
                        $0.put(key)
                        $0.put(generation)
                        $0.put(animation.id)
                        for value in [animation.width, animation.height, animation.start, animation.end, animation.fps] { $0.put(value) }
                    }
                case let .failure(error):
                    self.pruneDeadHandles()
                    let (reason, retryable) = Self.openError(error)
                    self.failOpen(key, generation, reason, retryable: retryable)
                }
            }) {
                attachCancel(slot) { req.cancel() }
            }
        case let .cancelOpen(key, generation):
            cancelSlot(LoadID(key: key, generation: generation), in: &openSlots)
        case let .helperRender(request, _, _, animHandle, batch, colors):
            let slot = CancelSlot()
            let animation = lock.withLock { () -> LottieIsolatedAnimation? in
                renderSlots[request] = slot
                return animations[animHandle]
            }
            guard let animation else {
                lock.withLock { _ = renderSlots.removeValue(forKey: request) }
                return failFrames(request, .helperLost, retryable: true, dropHandle: true)
            }
            if client.policy.isPoisoned(animation.key) {
                let removed = lock.withLock { () -> LottieIsolatedAnimation? in
                    _ = renderSlots.removeValue(forKey: request)
                    return animations.removeValue(forKey: animHandle)
                }
                if let removed { client.close(removed) }
                return failFrames(request, .loadFailed, retryable: false, dropHandle: true)
            }
            let cancel = client.renderBytes(animation, batch, colors: colors) { [weak self] result in
                guard let self else { return }
                self.lock.withLock { _ = self.renderSlots.removeValue(forKey: request) }
                switch result {
                case let .success((bytes, duration)):
                    _ = self.client.policy.recordSlowRender(animation.key, duration: duration, frames: batch.count)
                    self.send(8, pixels: (request, bytes)) {
                        $0.put(request)
                        $0.put(UInt64(batch.bytesPerRow))
                        $0.put(UInt64(bytes.count))
                    }
                case let .failure(error):
                    self.pruneDeadHandles()
                    let (reason, retryable, dropHandle) = Self.renderError(error)
                    self.failFrames(request, reason, retryable: retryable, dropHandle: dropHandle)
                }
            }
            attachCancel(slot, cancel)
        case let .cancelRender(request):
            cancelSlot(request, in: &renderSlots)
        case let .helperClose(animHandle):
            if let animation = lock.withLock({ animations.removeValue(forKey: animHandle) }) { client.close(animation) }
        case let .dropBytes(key):
            lock.withLock {
                cachedBytes.removeValue(forKey: key)
                resolvedLoads = resolvedLoads.filter { $0.key.key != key }
            }
        }
    }

    private func deliver(_ reply: Reply, pixels: (UInt64, Data)?) {
        guard let sink = lock.withLock({ self.sink }) else { return }
        switch reply {
        case let .openReady(key, info): sink.opened(key, info: info)
        case let .openFailed(key, reason): sink.openFailed(key, reason: reason)
        case let .framesReady(request, rowBytes, mirror, width, height, count, isLast):
            guard let (reqId, raw) = pixels, reqId == request else { return sink.framesFailed(request, reason: .invalidReply) }
            if mirror {
                guard let flipped = Self.mirror(raw, width: width, height: height, rowBytes: UInt32(rowBytes), count: UInt32(count)) else {
                    return sink.framesFailed(request, reason: .invalidReply)
                }
                sink.frames(request, pixels: FrameSourcePixels(rowBytes: rowBytes, bytes: flipped, isLast: isLast))
            } else {
                sink.frames(request, pixels: FrameSourcePixels(rowBytes: rowBytes, bytes: raw, isLast: isLast))
            }
        case let .framesFailed(request, reason): sink.framesFailed(request, reason: reason)
        }
    }

    private func pruneDeadHandles() {
        let dead = lock.withLock { () -> [Int64] in
            let ids = animations.compactMap { client.isLive($0.value) ? nil : $0.key }
            ids.forEach { animations.removeValue(forKey: $0) }
            return ids
        }
        guard !dead.isEmpty else { return }
        let input = Self.encode(10) { $0.put(dead) { $0.put($1) } }
        lock.withLock { _ = call(input) }
    }

    private func failResolve(_ key: String, _ generation: UInt64, _ reason: FrameSourceFailure) {
        send(14) {
            $0.put(key)
            $0.put(generation)
            $0.put(reason.rawValue)
        }
    }

    private func failOpen(_ key: String, _ generation: UInt64, _ reason: FrameSourceFailure, retryable: Bool) {
        send(6) {
            $0.put(key)
            $0.put(generation)
            $0.put(reason.rawValue)
            $0.put(retryable)
        }
    }

    private func failFrames(_ request: UInt64, _ reason: FrameSourceFailure, retryable: Bool, dropHandle: Bool) {
        send(9) {
            $0.put(request)
            $0.put(reason.rawValue)
            $0.put(retryable)
            $0.put(dropHandle)
        }
    }

    private static func encode(_ op: UInt8, _ fill: (inout IsolatedWriter) -> Void) -> [UInt8] {
        Array(IsolatedWriter.write {
            $0.put(op)
            fill(&$0)
        })
    }

    private static func write(_ desc: FrameSourceDescriptor, to writer: inout IsolatedWriter) {
        writer.put(desc.kind.rawValue)
        let flags: UInt8 = (desc.tintable ? 1 : 0) | (desc.mirror ? 2 : 0) | (desc.fitzModifier != nil ? 4 : 0) | (desc.baseColor != nil ? 8 : 0)
        writer.put(flags)
        writer.put(desc.fitzModifier ?? 0)
        let base = desc.baseColor ?? FrameSourceColor(red: 0, green: 0, blue: 0)
        for channel in [base.red, base.green, base.blue] { writer.put(channel) }
        writer.put(desc.contentId)
        writer.put(desc.keyPathColors) { w, entry in
            w.put(entry.keyPath)
            for channel in [entry.color.red, entry.color.green, entry.color.blue] { w.put(channel) }
        }
    }

    private static func openError(_ error: IsolatedServiceError) -> (FrameSourceFailure, Bool) {
        switch error {
        case .connectionLost: return (.helperLost, true)
        case .crashed, .timeLimitExceeded, .unavailable: return (.helperLost, false)
        case .invalidReply, .protocolViolation: return (.invalidReply, false)
        default: return (.loadFailed, false)
        }
    }

    private static func renderError(_ error: IsolatedServiceError) -> (FrameSourceFailure, Bool, Bool) {
        switch error {
        case .connectionLost: return (.helperLost, true, true)
        case .crashed, .timeLimitExceeded, .unavailable: return (.helperLost, false, true)
        case .invalidReply, .protocolViolation, .rejected(.malformedInput): return (.invalidReply, false, true)
        case .rejected(.unsupportedInput): return (.invalidRequest, false, false)
        case .rejected(.internalError): return (.invalidReply, false, false)
        default: return (.loadFailed, false, false)
        }
    }

    private static func mirror(_ raw: Data, width: UInt32, height: UInt32, rowBytes: UInt32, count: UInt32) -> Data? {
        var input = Array(IsolatedWriter.write(capacity: 16 + raw.count) {
            for value in [width, height, rowBytes, count] { $0.put(value) }
        })
        input.append(contentsOf: raw)
        var output = [UInt8](repeating: 0, count: raw.count)
        guard telegram_frame_source_mirror(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return Data(output)
    }

    private static func decodeStep(_ bytes: [UInt8]) -> ([Action], [Reply])? {
        IsolatedReader.read(Data(bytes)) { r in
            let actions = try r.array(maximum: 4096) { r -> Action in
                switch try r.integer(UInt8.self) {
                case 1: return .loadBytes(try r.string(maximum: maximumStringBytes), try r.integer())
                case 2: return .cancelBytes(try r.string(maximum: maximumStringBytes), try r.integer())
                case 3:
                    let key = try r.string(maximum: maximumStringBytes), gen: UInt64 = try r.integer(), flags: UInt8 = try r.integer(), fitz: Int32 = try r.integer()
                    let rgb = [try r.double(), try r.double(), try r.double()]
                    return .helperOpen(key, gen, LottieRenderOptions(fitzModifier: flags & 1 != 0 ? fitz : nil, color: flags & 2 != 0 ? rgb : nil))
                case 4: return .cancelOpen(try r.string(maximum: maximumStringBytes), try r.integer())
                case 5:
                    let req: UInt64 = try r.integer(), key = try r.string(maximum: maximumStringBytes), gen: UInt64 = try r.integer(), handle: Int64 = try r.integer()
                    guard let batch = LottieFrameBatch(frame: try r.integer(), count: try r.integer(), step: try r.integer(),
                                                       width: try r.integer(), height: try r.integer(), bytesPerRow: try r.integer()) else {
                        throw IsolatedFailureCode.malformedInput
                    }
                    let colors = try r.array(maximum: LottieRenderLimits.maximumColors) { r -> LottieColorValue in
                        let path = try r.string(maximum: LottieRenderLimits.maximumKeyPathLength)
                        guard let color = LottieColorValue(keyPath: path, red: try r.double(), green: try r.double(), blue: try r.double()) else {
                            throw IsolatedFailureCode.malformedInput
                        }
                        return color
                    }
                    return .helperRender(req, key, gen, handle, batch, colors)
                case 6: return .cancelRender(try r.integer())
                case 7: return .helperClose(try r.integer())
                case 8: return .resolveName(try r.string(maximum: maximumStringBytes), try r.integer(),
                                            try r.string(maximum: maximumStringBytes), try r.string(maximum: maximumStringBytes))
                case 9: return .dropBytes(try r.string(maximum: maximumStringBytes))
                default: throw IsolatedFailureCode.malformedInput
                }
            }
            let replies = try r.array(maximum: 4096) { r -> Reply in
                switch try r.integer(UInt8.self) {
                case 1:
                    let key = try r.string(maximum: maximumStringBytes), w: UInt32 = try r.integer(), h: UInt32 = try r.integer()
                    let hasFrames = try r.bool(), frames: UInt64 = try r.integer(), rate: UInt32 = try r.integer(), tint = try r.bool()
                    return .openReady(key, FrameSourceInfo(width: Int32(w), height: Int32(h), frames: hasFrames ? Int(frames) : nil, rate: Int32(rate), tintable: tint))
                case 2: return .openFailed(try r.string(maximum: maximumStringBytes), try r.raw())
                case 3:
                    return .framesReady(try r.integer(), Int(try r.integer(UInt64.self)), try r.bool(), try r.integer(), try r.integer(),
                                        Int(try r.integer(UInt64.self)), try r.bool())
                case 4: return .framesFailed(try r.integer(), try r.raw())
                default: throw IsolatedFailureCode.malformedInput
                }
            }
            return (actions, replies)
        }
    }
}
