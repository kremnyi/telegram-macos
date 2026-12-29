import Foundation
import LottieRenderCore
import LottieRenderHelper
@testable import LottieRenderXPC
import PlatformServices
import XCTest

final class LottieFrameSourceTests: XCTestCase {
    private final class FakeAnimation: LottieAnimationRendering {
        let lottieTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30)
        let lottieSize: (width: Int32, height: Int32) = (512, 256)
        var colors: [LottieColorValue] = []

        func setColor(_ color: LottieColorValue) { colors.append(color) }
        func draw(_ batch: LottieFrameBatch, onto surface: AnyObject) -> Bool { false }

        func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
            var bytes = [UInt8](repeating: 0, count: Int(height) * Int(bytesPerRow))
            for y in 0 ..< Int(height) {
                for x in 0 ..< Int(width) {
                    let offset = y * Int(bytesPerRow) + x * 4
                    bytes[offset] = UInt8(truncatingIfNeeded: x)
                    bytes[offset + 1] = UInt8(truncatingIfNeeded: y)
                    bytes[offset + 2] = UInt8(truncatingIfNeeded: index)
                    bytes[offset + 3] = 255
                }
            }
            return Data(bytes)
        }
    }

    private final class RecordingSink: FrameSourceSink {
        private let condition = NSCondition()
        var opened: [(String, FrameSourceInfo)] = []
        var openFailed: [(String, FrameSourceFailure)] = []
        var frames: [(UInt64, FrameSourcePixels)] = []
        var framesFailed: [(UInt64, FrameSourceFailure)] = []

        func opened(_ key: String, info: FrameSourceInfo) { record { opened.append((key, info)) } }
        func openFailed(_ key: String, reason: FrameSourceFailure) { record { openFailed.append((key, reason)) } }
        func frames(_ request: UInt64, pixels: FrameSourcePixels) { record { frames.append((request, pixels)) } }
        func framesFailed(_ request: UInt64, reason: FrameSourceFailure) { record { framesFailed.append((request, reason)) } }

        private func record(_ body: () -> Void) {
            condition.withLock {
                body()
                condition.broadcast()
            }
        }

        func wait(_ timeout: TimeInterval = 5, until predicate: (RecordingSink) -> Bool) -> Bool {
            let limit = Date(timeIntervalSinceNow: timeout)
            return condition.withLock {
                while !predicate(self) {
                    if !condition.wait(until: limit) { return predicate(self) }
                }
                return true
            }
        }
    }

    private final class Rig {
        let helpers = HeadlessIsolatedHelpers()
        let name = IsolatedHelper.lottieRender.name
        let lock = NSLock()
        var cores: [LottieHelperCore] = []
        var animations: [FakeAnimation] = []
        var openCount = 0
        var renderCount = 0
        var renderDuration: TimeInterval = 0.01
        var ticks: TimeInterval = 0
        var intercept: ((IsolatedHelperRequest, @escaping (HeadlessIsolatedHelpers.Answer) -> Void) -> Bool)?
        let client: LottieIsolatedClient
        let source: LottieFrameSource
        let sink = RecordingSink()

        init(maxInFlight: Int = 16) {
            let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.lottieRender)
            client = LottieIsolatedClient { service }
            source = LottieFrameSource(client: client, maxInFlight: maxInFlight)
            source.attach(sink)
            helpers.handle(name) { [weak self] request, answer in
                guard let self else { return answer(.failure(.internalError)) }
                if let intercept = self.lock.withLock({ self.intercept }), intercept(request, answer) { return }
                self.serve(request, answer)
            }
        }

        func serve(_ request: IsolatedHelperRequest, _ answer: (HeadlessIsolatedHelpers.Answer) -> Void) {
            let core = lock.withLock { () -> LottieHelperCore in
                if request.operation == LottieOperation.open.id { openCount += 1 }
                if request.operation == LottieOperation.render.id { renderCount += 1 }
                while cores.count < helpers.launchCount(of: name) {
                    cores.append(LottieHelperCore(load: { [weak self] json in
                        guard let self, json.hasPrefix("lottie") else { return nil }
                        let anim = FakeAnimation()
                        self.lock.withLock { self.animations.append(anim) }
                        return anim
                    }, inflateGzip: { _, _ in nil }, clock: { [weak self] in
                        guard let self else { return 0 }
                        return self.lock.withLock {
                            defer { self.ticks += self.renderDuration }
                            return self.ticks
                        }
                    }))
                }
                return cores[cores.count - 1]
            }
            switch core.answer(request) {
            case let .success(payload): answer(.reply(payload))
            case let .failure(code): answer(.failure(code))
            }
        }

        func register(_ id: String, data: Data? = nil, kind: FrameSourceKind = .lottie, tintable: Bool = false, loadedTintable: Bool? = nil, mirror: Bool = false) -> FrameSourceRegistration? {
            let bytes = data ?? Data("lottie-\(id)".utf8)
            return source.register(FrameSourceDescriptor(kind: kind, contentId: id, tintable: tintable, mirror: mirror)) { done in
                done(FrameSourceLoaded(data: bytes, tintable: loadedTintable))
                return nil
            }
        }
    }

    func testHundredIdenticalPicturesOpenOnceAndRefcountTwoReaders() throws {
        let rig = Rig(), loadLock = NSLock()
        var loadCalls = 0
        let desc = FrameSourceDescriptor(contentId: "emoji/100", tintable: true)
        let gate = DispatchSemaphore(value: 0)
        let regs = (0 ..< 100).compactMap { _ in
            rig.source.register(desc) { done in
                loadLock.withLock { loadCalls += 1 }
                gate.wait()
                done(FrameSourceLoaded(data: Data("lottie-100".utf8)))
                return nil
            }
        }
        XCTAssertEqual(regs.count, 100)
        let key = regs[0].key
        XCTAssertTrue(regs.allSatisfy { $0.key == key } && !key.contains(":"))

        for _ in 0 ..< 100 { rig.source.open(key) }
        gate.signal()
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 1 })
        XCTAssertEqual(rig.sink.opened.first?.1, FrameSourceInfo(width: 512, height: 256, frames: 30, rate: 30, tintable: true))
        XCTAssertEqual([loadLock.withLock { loadCalls }, rig.lock.withLock { rig.openCount }], [1, 1])

        for _ in 0 ..< 99 { rig.source.close(key) }
        rig.source.frames(1, key: key, first: 0, count: 1, step: 1, width: 4, height: 2)
        rig.source.frames(2, key: key, first: 29, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 2 })
        XCTAssertEqual(rig.sink.frames.first { $0.0 == 1 }?.1.isLast, false)
        XCTAssertEqual(rig.sink.frames.first { $0.0 == 2 }?.1.isLast, true)

        rig.source.close(key)
        let limit = Date(timeIntervalSinceNow: 5)
        while rig.lock.withLock({ rig.cores.first?.instanceCount != 0 }) && Date() < limit {
            Thread.sleep(forTimeInterval: 0.005)
        }
        XCTAssertEqual(rig.lock.withLock { rig.cores.first?.instanceCount }, 0)
        withExtendedLifetime(regs) {}
    }

    func testRegistrationReleasesOnDeinitSharesOwnersAndLivesUntilClose() throws {
        let rig = Rig(), desc = FrameSourceDescriptor(contentId: "owned/1")
        weak var captured: NSObject?
        var reg1: FrameSourceRegistration?, reg2: FrameSourceRegistration?
        do {
            let anchor = NSObject()
            captured = anchor
            reg1 = rig.source.register(desc) { done in
                withExtendedLifetime(anchor) {}
                done(FrameSourceLoaded(data: Data("lottie-owned".utf8)))
                return nil
            }
            reg2 = rig.register("owned/1", data: Data("lottie-owned".utf8))
        }
        let key = try XCTUnwrap(reg1?.key)
        XCTAssertEqual(reg2?.key, key)
        reg1 = nil
        XCTAssertNil(captured)

        rig.source.open(key)
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 1 })
        reg2 = nil
        rig.source.frames(1, key: key, first: 0, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 1 })

        rig.source.open(key)
        XCTAssertTrue(rig.sink.wait { $0.openFailed.count == 1 })
        XCTAssertEqual(rig.sink.openFailed.last?.1, .unknownKey)
        rig.source.close(key)
        rig.source.open(key)
        XCTAssertTrue(rig.sink.wait { $0.openFailed.count == 2 })
        XCTAssertEqual(rig.sink.openFailed.last?.1, .unknownKey)
    }

    func testHundredOpensWithNinetyClosesDropsQueuedOpensAndFrames() throws {
        let rig = Rig(maxInFlight: 8), cond = NSCondition()
        var held: [(IsolatedHelperRequest, (HeadlessIsolatedHelpers.Answer) -> Void)] = []
        var saw = 0, isHeld = true, loaded = 0
        func hold(_ op: IsolatedOperationID) {
            cond.withLock {
                held = []
                saw = 0
                isHeld = true
            }
            rig.lock.withLock {
                rig.intercept = { request, answer in
                    guard request.operation == op else { return false }
                    return cond.withLock {
                        guard isHeld else { return false }
                        saw += 1
                        held.append((request, answer))
                        cond.broadcast()
                        return true
                    }
                }
            }
        }
        func releaseHeld() {
            let pending = cond.withLock { () -> [(IsolatedHelperRequest, (HeadlessIsolatedHelpers.Answer) -> Void)] in
                isHeld = false
                defer { held = [] }
                return held
            }
            for (request, answer) in pending { rig.serve(request, answer) }
        }

        hold(LottieOperation.open.id)
        let regs = (0 ..< 100).compactMap { index in
            rig.source.register(FrameSourceDescriptor(contentId: "batch/\(index)")) { done in
                done(FrameSourceLoaded(data: Data("lottie-\(index)".utf8)))
                cond.withLock {
                    loaded += 1
                    cond.broadcast()
                }
                return nil
            }
        }
        for reg in regs { rig.source.open(reg.key) }
        XCTAssertTrue(cond.withLock {
            let limit = Date(timeIntervalSinceNow: 5)
            while saw < 8 || loaded < 100 {
                if !cond.wait(until: limit) { return false }
            }
            return true
        })
        for reg in regs[10 ..< 100] { rig.source.close(reg.key) }
        releaseHeld()
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 10 })
        XCTAssertTrue(rig.sink.openFailed.isEmpty)
        XCTAssertLessThan(rig.lock.withLock { rig.openCount }, 25)

        hold(LottieOperation.render.id)
        for i in 0 ..< 10 {
            for j in 0 ..< 6 { rig.source.frames(UInt64(i * 10 + j + 1), key: regs[i].key, first: j, count: 1, step: 1, width: 4, height: 2) }
        }
        XCTAssertTrue(cond.withLock {
            let limit = Date(timeIntervalSinceNow: 5)
            while saw < 8 {
                if !cond.wait(until: limit) { return false }
            }
            return true
        })
        for reg in regs[2 ..< 10] { rig.source.close(reg.key) }
        releaseHeld()
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 12 })
        XCTAssertLessThan(rig.lock.withLock { rig.renderCount }, 30)
        withExtendedLifetime(regs) {}
    }

    func testNeverAnsweringLoadWaitsUntilCloseAndCallsCancelOffMainThread() throws {
        let rig = Rig(), started = DispatchSemaphore(value: 0), cancelled = DispatchSemaphore(value: 0)
        var loaderOnMain = true
        let reg = try XCTUnwrap(rig.source.register(FrameSourceDescriptor(contentId: "remote/slow")) { _ in
            loaderOnMain = Thread.isMainThread
            started.signal()
            return { cancelled.signal() }
        })
        rig.source.open(reg.key)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(loaderOnMain)
        XCTAssertTrue(rig.sink.opened.isEmpty && rig.sink.openFailed.isEmpty)
        rig.source.close(reg.key)
        XCTAssertEqual(cancelled.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(rig.sink.openFailed.isEmpty)
        withExtendedLifetime(reg) {}
    }

    func testPrefixResolverAndBracketColors() throws {
        let rig = Rig(), nameLock = NSLock()
        var names: [String] = []
        rig.source.resolve("app") { name in
            nameLock.withLock { names.append(name) }
            guard name == "device_safari" || name == "duck_empty" || name == "emoji_tint" else { return nil }
            let resolvedTintable: Bool? = name == "emoji_tint" ? true : nil
            return FrameSourceResolved(descriptor: FrameSourceDescriptor(contentId: "local/\(name)", tintable: name == "duck_empty")) { done in
                done(FrameSourceLoaded(data: Data("lottie-\(name)".utf8), tintable: resolvedTintable))
                return nil
            }
        }
        rig.source.resolve("app") { _ in
            XCTFail()
            return nil
        }

        let coloredKey = "app.device_safari[Com 2.Com 2.Заливка 1=0079FF,Layer-2=112233aa]"
        rig.source.open(coloredKey)
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 1 })
        XCTAssertEqual(rig.sink.opened[0].1.tintable, false)
        rig.source.frames(1, key: coloredKey, first: 0, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 1 })
        XCTAssertEqual(rig.lock.withLock { rig.animations.first?.colors.map(\.keyPath) ?? [] }, ["Com 2.Com 2.Заливка 1", "Layer-2"])

        rig.source.open("app.duck_empty")
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 2 })
        XCTAssertEqual(rig.sink.opened[1].1.tintable, true)

        rig.source.open("app.emoji_tint")
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 3 })
        XCTAssertEqual(rig.sink.opened[2].1.tintable, true)

        let overrideFalse = try XCTUnwrap(rig.register("override/false", tintable: true, loadedTintable: false))
        rig.source.open(overrideFalse.key)
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 4 })
        XCTAssertEqual(rig.sink.opened[3].1.tintable, false)

        let badKeys = ["app.device_safari[unclosed=0079FF", "app.device_safari[a=b=0079FF]", "app.device_safari[a=ZZZZZZ]"]
        rig.source.open("app.missing")
        for bad in badKeys { rig.source.open(bad) }
        XCTAssertTrue(rig.sink.wait { $0.openFailed.count == 4 })
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: rig.sink.openFailed), [
            "app.missing": .unknownKey,
            badKeys[0]: .invalidRequest,
            badKeys[1]: .invalidRequest,
            badKeys[2]: .invalidRequest,
        ])
        XCTAssertEqual(nameLock.withLock { names }, ["device_safari", "duck_empty", "emoji_tint", "missing"])
        withExtendedLifetime(overrideFalse) {}
    }

    func testOldTwentyByteOpenReplyIsRejectedAsInvalidReply() throws {
        let rig = Rig()
        rig.lock.withLock {
            rig.intercept = { request, answer in
                guard request.operation == LottieOperation.open.id else { return false }
                let legacy = IsolatedWriter.write { w in
                    w.put(Int64(1))
                    for v in [Int32(0), Int32(30), Int32(30)] { w.put(v) }
                }
                XCTAssertEqual(legacy.count, 20)
                answer(.unchecked(legacy))
                return true
            }
        }
        let reg = try XCTUnwrap(rig.register("legacy/20"))
        rig.source.open(reg.key)
        XCTAssertTrue(rig.sink.wait { $0.openFailed.count == 1 })
        XCTAssertEqual(rig.sink.openFailed.first?.1, .invalidReply)
        withExtendedLifetime(reg) {}
    }

    func testTwoSizesMirrorHelperLossRetryAndWebmFailure() throws {
        let rig = Rig()
        let webm = try XCTUnwrap(rig.source.register(FrameSourceDescriptor(kind: .videoWebm, contentId: "video/1")) { _ in
            XCTFail()
            return nil
        })
        rig.source.open(webm.key)
        XCTAssertTrue(rig.sink.wait { $0.openFailed.count == 1 })
        XCTAssertEqual(rig.sink.openFailed[0].1, .unsupportedVideo)

        let reg = try XCTUnwrap(rig.register("mirror/1", mirror: true))
        rig.source.open(reg.key)
        XCTAssertTrue(rig.sink.wait { $0.opened.count == 1 })
        rig.source.frames(1, key: reg.key, first: 0, count: 1, step: 1, width: 3, height: 1)
        rig.source.frames(2, key: reg.key, first: 5, count: 2, step: 2, width: 4, height: 2)
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 2 })
        XCTAssertEqual([UInt8](try XCTUnwrap(rig.sink.frames.first { $0.0 == 1 }?.1.bytes)), [2, 0, 0, 255, 1, 0, 0, 255, 0, 0, 0, 255])

        var crashOnce = true
        rig.lock.withLock {
            rig.intercept = { request, answer in
                guard request.operation == LottieOperation.render.id, crashOnce else { return false }
                crashOnce = false
                answer(.crash)
                return true
            }
        }
        rig.source.frames(3, key: reg.key, first: 1, count: 1, step: 1, width: 3, height: 1)
        XCTAssertTrue(rig.sink.wait { $0.frames.count == 3 })
        XCTAssertEqual(rig.helpers.launchCount(of: rig.name), 2)

        rig.lock.withLock {
            rig.intercept = { request, answer in
                guard request.operation == LottieOperation.render.id else { return false }
                answer(.crash)
                return true
            }
        }
        rig.source.frames(4, key: reg.key, first: 2, count: 1, step: 1, width: 3, height: 1)
        XCTAssertTrue(rig.sink.wait { $0.framesFailed.count == 1 })
        XCTAssertEqual(rig.sink.framesFailed[0].1, .helperLost)
        withExtendedLifetime((webm, reg)) {}
    }

    func testCrashingFileProtectionMatchesLottieRenderPolicy() throws {
        let culpritRig = Rig(), culpritData = Data("lottie-culprit".utf8), culpritKey = LottieRenderPolicy.key(for: culpritData)
        let culpritReg = try XCTUnwrap(culpritRig.register("bad/culprit", data: culpritData))
        let goodReg = try XCTUnwrap(culpritRig.register("good/ok"))
        culpritRig.lock.withLock {
            culpritRig.intercept = { request, answer in
                guard request.operation == LottieOperation.open.id,
                      case let .open(input, _)? = LottiePayload(.open, body: request.payload), input == culpritData else { return false }
                answer(.blamedCrash)
                return true
            }
        }
        culpritRig.source.open(culpritReg.key)
        XCTAssertTrue(culpritRig.sink.wait { $0.openFailed.count == 1 })
        XCTAssertTrue(culpritRig.client.policy.hasTerminalFailure(culpritKey))
        let opensBefore = culpritRig.lock.withLock { culpritRig.openCount }
        culpritRig.source.open(culpritReg.key)
        XCTAssertTrue(culpritRig.sink.wait { $0.openFailed.count == 2 })
        XCTAssertEqual(culpritRig.lock.withLock { culpritRig.openCount }, opensBefore)
        culpritRig.lock.withLock { culpritRig.intercept = nil }
        culpritRig.source.open(goodReg.key)
        XCTAssertTrue(culpritRig.sink.wait { $0.opened.count == 1 })

        let suspectRig = Rig(), suspectData = Data("lottie-suspect".utf8), suspectKey = LottieRenderPolicy.key(for: suspectData)
        let suspectReg = try XCTUnwrap(suspectRig.register("bad/suspect", data: suspectData))
        var crashRemaining = 1
        suspectRig.lock.withLock {
            suspectRig.intercept = { request, answer in
                guard request.operation == LottieOperation.open.id, crashRemaining > 0 else { return false }
                crashRemaining -= 1
                answer(.crash)
                return true
            }
        }
        suspectRig.source.open(suspectReg.key)
        XCTAssertTrue(suspectRig.sink.wait { $0.opened.count == 1 })
        XCTAssertEqual([suspectRig.client.policy.suspicionCount(suspectKey), suspectRig.client.policy.failureCount(suspectKey)], [1, 0])
        suspectRig.source.close(suspectReg.key)
        suspectRig.lock.withLock {
            suspectRig.intercept = { request, answer in
                guard request.operation == LottieOperation.open.id else { return false }
                answer(.crash)
                return true
            }
        }
        for round in 1 ... LottieRenderPolicy.failuresBeforePoisoned {
            suspectRig.source.open(suspectReg.key)
            XCTAssertTrue(suspectRig.sink.wait { $0.openFailed.count == round })
        }
        XCTAssertTrue(suspectRig.client.policy.isPoisoned(suspectKey))
        XCTAssertEqual(suspectRig.client.policy.failureCount(suspectKey), LottieRenderPolicy.failuresBeforePoisoned)

        let slowRig = Rig(), slowData = Data("lottie-slow".utf8), slowKey = LottieRenderPolicy.key(for: slowData)
        slowRig.lock.withLock { slowRig.renderDuration = LottieRenderLimits.slowFrame * 2 }
        let slowReg = try XCTUnwrap(slowRig.register("bad/slow", data: slowData))
        slowRig.source.open(slowReg.key)
        XCTAssertTrue(slowRig.sink.wait { $0.opened.count == 1 })
        for req in UInt64(1) ... UInt64(LottieRenderPolicy.failuresBeforePoisoned) {
            slowRig.source.frames(req, key: slowReg.key, first: 0, count: 1, step: 1, width: 4, height: 2)
            XCTAssertTrue(slowRig.sink.wait { $0.frames.count == Int(req) })
        }
        XCTAssertTrue(slowRig.client.policy.isPoisoned(slowKey))
        let rendersBefore = slowRig.lock.withLock { slowRig.renderCount }
        slowRig.source.frames(99, key: slowReg.key, first: 0, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(slowRig.sink.wait { $0.framesFailed.count == 1 })
        XCTAssertEqual(slowRig.lock.withLock { slowRig.renderCount }, rendersBefore)
        withExtendedLifetime((culpritReg, goodReg, suspectReg, slowReg)) {}
    }

    func testUnknownFrameCountAndPoolInstallContract() {
        let unknown = FrameSourceInfo(width: 64, height: 64, frames: nil, rate: 30, tintable: false)
        let known = FrameSourceInfo(width: 64, height: 64, frames: 30, rate: 30, tintable: false)
        XCTAssertNil(unknown.frames)
        XCTAssertEqual(known.frames, 30)
        XCTAssertNotEqual(unknown, known)
        XCTAssertFalse(FrameSourcePixels(rowBytes: 16, bytes: Data()).isLast)
        XCTAssertTrue(FrameSourcePixels(rowBytes: 16, bytes: Data(), isLast: true).isLast)

        let previous = FrameSource.shared
        defer { FrameSource.install(previous) }
        FrameSource.install(nil)
        let pool = LottieRenderPool.install()
        XCTAssertTrue(FrameSource.shared === pool.frameSource)
    }
}
