import Foundation
import PlatformServices

public struct LottieIsolatedAnimation: Hashable {
    public let id: Int64
    public let start: Int32
    public let end: Int32
    public let fps: Int32
    public let width: Int32
    public let height: Int32
    package let key: Int
}

public struct LottieRenderedFrames {
    public let frames: [Data]
    public let duration: TimeInterval

    public var isSlow: Bool { duration > LottieRenderLimits.slowFrame * Double(frames.count) }
}

public final class LottieIsolatedClient {
    public typealias Completion<Value> = (Result<Value, IsolatedServiceError>) -> Void

    private final class WaitingFrames {
        let animation: LottieIsolatedAnimation
        let bytes: Int
        let start: (Bool, WaitingFrames) -> Void
        let cancelled: () -> Void
        var isCancelled = false
        var handle: IsolatedRequestHandle?

        init(animation: LottieIsolatedAnimation, bytes: Int, start: @escaping (Bool, WaitingFrames) -> Void, cancelled: @escaping () -> Void) {
            (self.animation, self.bytes, self.start, self.cancelled) = (animation, bytes, start, cancelled)
        }
    }

    private static let timeout: TimeInterval = 30
    package static let maximumFrameBytesInFlight = 64 << 20
    public let policy = LottieRenderPolicy()
    package var frameSurface: IsolatedFrameSurface.Type? { service().frameSurface }
    package var frameUsage: (inFlight: Int, waiting: Int) { lock.withLock { (frameBytes, waiting.count) } }
    private let service: () -> IsolatedService
    private let lock = NSLock()
    private var live: Set<LottieIsolatedAnimation> = []
    private var pending = 0
    private var frameBytes = 0
    private var waiting: [WaitingFrames] = []
    private var losses = 0
    private var lease: IsolatedLease?

    public init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.lottieRender) }) {
        self.service = service
    }

    public func isLive(_ animation: LottieIsolatedAnimation) -> Bool { lock.withLock { live.contains(animation) } }

    public func warmUp(completion: @escaping Completion<Void> = { _ in }) {
        submit(.warmUp) { completion($0.map { _ in }) }
    }

    #if DEBUG
    public func bootstrapStatus(completion: @escaping Completion<Data>) { submit(.bootstrapStatus, completion: completion) }
    #endif

    public func open(_ input: Data, options: LottieRenderOptions = LottieRenderOptions(), completion: @escaping Completion<LottieIsolatedAnimation>) {
        _ = openCancelable(input, options: options, completion: completion)
    }

    package func openCancelable(_ input: Data, options: LottieRenderOptions = LottieRenderOptions(),
                                completion: @escaping Completion<LottieIsolatedAnimation>) -> IsolatedRequestHandle? {
        let key = LottieRenderPolicy.key(for: input)
        guard options.isValid, let encoded = try? JSONEncoder().encode(options), !policy.isPoisoned(key) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return submit(.open(input: input, options: encoded), key: key, while: "opening it") { [self] result in
            completion(result.flatMap { body in
                guard let reply = LottieOpenReply(body) else { return .failure(.invalidReply) }
                let animation = LottieIsolatedAnimation(id: reply.id, start: reply.start, end: reply.end, fps: reply.fps, width: reply.width, height: reply.height, key: key)
                guard lock.withLock({ live.insert(animation).inserted }) else { return .failure(.invalidReply) }
                guard policy.hasTerminalFailure(key) else { return .success(animation) }
                close(animation)
                return .failure(.invalidRequest)
            })
        }
    }

    public func render(_ animation: LottieIsolatedAnimation, _ batch: LottieFrameBatch, colors: [LottieColorValue] = [],
                       completion: @escaping Completion<LottieRenderedFrames>) {
        _ = renderBytes(animation, batch, colors: colors) { result in
            completion(result.map { LottieRenderedFrames(frames: LottieRenderReply.frames($0.0, batch: batch), duration: $0.1) })
        }
    }

    package func renderBytes(_ animation: LottieIsolatedAnimation, _ batch: LottieFrameBatch, colors: [LottieColorValue] = [],
                             completion: @escaping Completion<(Data, TimeInterval)>) -> () -> Void {
        let deadline = ProcessInfo.processInfo.systemUptime + Self.timeout
        let item = WaitingFrames(animation: animation, bytes: batch.byteCount, start: { [self] isLive, slot in
            guard isLive else { return completion(.failure(.invalidRequest)) }
            let handle = draw(animation, batch, colors: colors, target: .reply, timeout: deadline - ProcessInfo.processInfo.systemUptime) { result in
                self.startFrames(freeing: batch.byteCount)
                completion(result.flatMap { body in
                    guard let duration = LottieRenderReply.duration(body, frameBytes: batch.byteCount) else { return .failure(.invalidReply) }
                    return .success((Data(body.prefix(batch.byteCount)), duration))
                })
            }
            let cancelNow = lock.withLock { () -> Bool in
                slot.handle = handle
                return slot.isCancelled
            }
            if cancelNow { handle?.cancel() }
        }, cancelled: { completion(.failure(.cancelled)) })
        startFrames(freeing: 0, adding: item)
        return { [self] in cancelWaiting(item) }
    }

    private func cancelWaiting(_ item: WaitingFrames) {
        let (wasWaiting, handle) = lock.withLock { () -> (Bool, IsolatedRequestHandle?) in
            guard !item.isCancelled else { return (false, nil) }
            item.isCancelled = true
            if let index = waiting.firstIndex(where: { $0 === item }) {
                waiting.remove(at: index)
                return (true, nil)
            }
            return (false, item.handle)
        }
        if wasWaiting { item.cancelled() } else { handle?.cancel() }
    }

    private func startFrames(freeing bytes: Int, adding added: WaitingFrames? = nil) {
        let ready = lock.withLock { () -> [(WaitingFrames, Bool)] in
            frameBytes -= bytes
            if let added { waiting.append(added) }
            var ready: [(WaitingFrames, Bool)] = []
            for next in waiting {
                let isLive = live.contains(next.animation)
                guard !isLive || frameBytes == 0 || frameBytes + next.bytes <= Self.maximumFrameBytesInFlight else { break }
                if isLive { frameBytes += next.bytes }
                ready.append((next, isLive))
            }
            waiting.removeFirst(ready.count)
            return ready
        }
        for (next, isLive) in ready { next.start(isLive, next) }
    }

    package func draw(_ animation: LottieIsolatedAnimation, _ batch: LottieFrameBatch, colors: [LottieColorValue], onto surface: AnyObject?,
                      completion: @escaping Completion<TimeInterval>) {
        _ = draw(animation, batch, colors: colors, target: surface == nil ? .attachedSurface : .newSurface, surface: surface) { result in
            completion(result.flatMap { LottieRenderReply.duration($0, frameBytes: 0).map(Result.success) ?? .failure(.invalidReply) })
        }
    }

    @discardableResult
    private func draw(_ animation: LottieIsolatedAnimation, _ batch: LottieFrameBatch, colors: [LottieColorValue], target: LottieTarget,
                      surface: AnyObject? = nil, timeout: TimeInterval = LottieIsolatedClient.timeout, completion: @escaping Completion<Data>) -> IsolatedRequestHandle? {
        guard batch.fits(start: animation.start, end: animation.end), isLive(animation) else {
            completion(.failure(.invalidRequest))
            return nil
        }
        return submit(.render(id: animation.id, batch: batch, colors: colors, target: target), surface: surface, key: animation.key, while: "drawing it", timeout: timeout) { [self] result in
            if case .failure(.rejected(.malformedInput)) = result { lock.withLock { _ = live.remove(animation) } }
            completion(result)
        }
    }

    public func close(_ animation: LottieIsolatedAnimation, completion: @escaping Completion<Void> = { _ in }) {
        guard lock.withLock({ live.remove(animation) }) != nil else { return completion(.failure(.invalidRequest)) }
        submit(.close(id: animation.id), key: animation.key, while: "closing it") { completion($0.map { _ in }) }
    }

    @discardableResult
    private func submit(_ payload: LottiePayload, surface: AnyObject? = nil, key: Int? = nil, while activity: String = "",
                        timeout: TimeInterval = LottieIsolatedClient.timeout, completion: @escaping Completion<Data>) -> IsolatedRequestHandle? {
        guard let body = payload.encode() else {
            completion(.failure(.invalidRequest))
            return nil
        }
        let service = self.service()
        lock.withLock {
            pending += 1
            if lease == nil { lease = makeLease(service) }
        }
        let attachments = IsolatedAttachments(surfaces: surface.map { [$0] } ?? [])
        return service.submit(payload.operation.id, message: IsolatedMessage(body, attachments: attachments), timeout: timeout, priority: .current) { [self] result in
            if case let .failure(error) = result { failed(error, key, activity) }
            completion(result.map(\.data))
            let unused = lock.withLock { () -> IsolatedLease? in
                pending -= 1
                guard pending == 0, live.isEmpty else { return nil }
                defer { lease = nil }
                return lease
            }
            withExtendedLifetime(unused) {}
        }
    }

    private func failed(_ error: IsolatedServiceError, _ key: Int?, _ activity: String) {
        let losses = lock.withLock { () -> Int in
            switch error {
            case .connectionLost, .crashed, .timeLimitExceeded, .invalidReply, .protocolViolation, .unavailable: live = []
            default: break
            }
            return self.losses
        }
        if let key { policy.charge(error, to: key, crash: losses, while: activity) }
    }

    private func makeLease(_ service: IsolatedService) -> IsolatedLease {
        service.lease { [weak self, weak service] in
            let spent = service.flatMap { self?.lost($0) }
            withExtendedLifetime(spent) {}
        }
    }

    private func lost(_ service: IsolatedService) -> IsolatedLease? {
        lock.withLock {
            losses += 1
            live = []
            defer { lease = pending > 0 ? makeLease(service) : nil }
            return lease
        }
    }
}
