import AppWiring
import BuildConfig
import ChatCore
import HiddenChats
import InAppSettings
import InputDataUI
import LoomCore
import LoomNavigation
import LoomUI
import Postbox
import PrivateCallScreen
import SwiftSignalKit
import TelegramApi
import TelegramCallsCore
import TelegramContext
@testable import TelegramCore
import TelegramEngineBackend
import TelegramScreenBackend
@testable import TelegramStart
import TelegramUtils
import XCTest

private final class CallHost: RunningCallHost {
    let accountManager: AccountManager<TelegramAccountManagerTypes>, devicesContext: DevicesContext
    var peerCall: PeerCallScreen?, callStatusBarMenuItems: (() -> [ContextMenuItem])?
    private let shared: StartShared
    private var session: PCallSession?

    init(_ shared: StartShared) { (self.shared, accountManager, devicesContext) = (shared, shared.accountManager, DevicesContext(shared.accountManager)) }

    var appEncryptionValue: AppEncryptionParameters { shared.appEncryptionValue }
    var activeAccounts: Signal<OpenAccounts.State, NoError> { shared.activeAccounts }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { shared.activeAccountsWithInfo }
    var baseSettings: BaseApplicationSettings { shared.baseSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { shared.baseApplicationSettings }
    var hasActiveCall: Bool { session != nil }
    func isLite(_ key: LiteModeKey) -> Bool { shared.isLite(key) }
    func beginNewAuth(testingEnvironment: Bool) {}
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
    func getCrossAccountCallSession() -> PCallSession? { session }
    func showCall(with session: PCallSession) { self.session = session }
    func removeCall(_ session: PCallSession) { self.session = callSlot(self.session, removing: session) }
}

private final class CallStage: LoomWindowPresenter {
    let loading = ValuePromise(false), host: CallHost, context: StartContext
    var opened: [LoomPresentedWindow] = []
    private(set) var shown: [LoomPresentedWindow] = []
    private let calls: IncomingCalls

    init(_ shared: StartShared, _ account: Account) {
        StartTheme.install { .standart }
        let window = PortableWindow(size: TelegramStart.size), libraries = StartLibraries(shared.accountManager, window: window), environment = LoomUIEnvironment { libraries.context() }
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { window }, loomEnvironment: { _ in environment }))
        TelegramPeerAvatars.install()
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { shared.isLite($0) }))
        let host = CallHost(shared), context = StartContext(account, shared: shared, window: window, environment: environment)
        installCalls(host: { host }, accountContext: { $0 == account.id ? context : nil }, activeWindow: { window })
        calls = IncomingCalls(host) { [loading] _ in loading.get() }
        (self.host, self.context) = (host, context)
        LoomPresentedWindow.presenter = self
    }

    func present(_ window: LoomPresentedWindow) {
        if !opened.contains(where: { $0 === window }) { opened.append(window) }
        if !shown.contains(where: { $0 === window }) { shown.append(window) }
    }

    func withdraw(_ window: LoomPresentedWindow) { shown.removeAll { $0 === window } }
    func place(_ window: LoomPresentedWindow, _ frame: CGRect) {}
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool) {}
    func setTitle(_ window: LoomPresentedWindow, _ title: String) {}
}

extension AccountMediaTests {
    private static let stage = CallStage(shared, account)
    private static let otherFriend = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_003))

    private func openStage() -> CallStage {
        Self.stage.opened = []
        return Self.stage
    }

    private func settles(_ isReady: () -> Bool) -> Bool {
        Self.wait {
            LoomHostMotion.advance(to: LoomHostMotion.now() + 1)
            return isReady()
        }
    }

    private func finishEarlierSteps() { _ = Self.outcome(getPrivateCallSessionData(Self.account, accountManager: Self.shared.accountManager, peerId: Self.friend)) }

    private func ring(from peer: PeerId) throws -> CallSessionInternalId {
        let versions = Api.PhoneCallProtocol.phoneCallProtocol(.init(flags: 0, minLayer: 65, maxLayer: 92, libraryVersions: [CallSessionManagerImplementationVersion].supported.map(\.version)))
        var id: CallSessionInternalId?
        Self.account.callSessionManager.updateSession(.phoneCallRequested(.init(flags: 0, id: .random(in: 1 ... .max), accessHash: 1, date: 1_700_000_000, adminId: peer.id._internalGetInt64Value(),
                                                                                participantId: Self.account.peerId.id._internalGetInt64Value(), gAHash: Buffer(data: Data(count: 32)), protocol: versions))) { ringing in
            DispatchQueue.main.async { id = ringing?.1.id }
        }
        _ = Self.wait { id != nil }
        return try XCTUnwrap(id)
    }

    private func first<Value>(_ id: CallSessionInternalId, _ read: @escaping (CallSessionState) -> Value?) -> Value? {
        Self.outcome(Self.account.callSessionManager.callState(internalId: id) |> mapToSignal { read($0.state).map(Signal<Value, NoError>.single) ?? .complete() }).value
    }

    private func dropReason(_ id: CallSessionInternalId) -> CallSessionTerminationReason? {
        first(id) { state in
            guard case let .dropping(reason) = state else { return nil }
            return reason
        }
    }

    private func startsACall(_ start: () -> Disposable) throws -> PCallSession {
        let starting = start(), host = Self.stage.host
        defer { starting.dispose() }
        XCTAssertTrue(settles { host.hasActiveCall })
        return try XCTUnwrap(host.getCrossAccountCallSession())
    }

    private func end(_ call: PCallSession) {
        call.setToRemovableState()
        call.hangUpCurrentCall()
    }

    func testAnIncomingCallRingsInOneWindowIsAnsweredAndLeavesNothingAfterItsEnd() throws {
        let stage = openStage(), host = stage.host
        stage.loading.set(true)
        let id = try ring(from: Self.friend)
        finishEarlierSteps()
        XCTAssertFalse(host.hasActiveCall)
        stage.loading.set(false)
        XCTAssertTrue(settles { host.hasActiveCall })
        let call = try XCTUnwrap(host.getCrossAccountCallSession())
        XCTAssertEqual(call.internalId, id)
        XCTAssertFalse(call.isOutgoing)
        XCTAssertNotNil(host.peerCall)
        stage.loading.set(false)
        finishEarlierSteps()
        XCTAssertTrue(host.getCrossAccountCallSession() === call)
        XCTAssertEqual([stage.opened.count, stage.shown.count], [1, 1])
        call.acceptCallSession()
        XCTAssertEqual(first(id) { state -> Bool? in
            if case .accepting = state { return true }
            return nil
        }, true)
        end(call)
        XCTAssertFalse(host.hasActiveCall)
        XCTAssertTrue(settles { stage.shown.isEmpty && host.peerCall == nil })
        XCTAssertEqual(dropReason(id), .ended(.hungUp))
    }

    func testTheCallButtonOfAChatStartsACallAndASecondCallIsMissed() throws {
        let stage = openStage()
        var navigation = ChatNavigationHooks()
        navigation.connectCalls()
        let call = try startsACall { navigation.startPhoneCall(stage.context, Self.friend, false) }
        XCTAssertTrue(call.isOutgoing)
        XCTAssertEqual(call.peerId, Self.friend)
        XCTAssertEqual(dropReason(try ring(from: Self.otherFriend)), .ended(.missed))
        XCTAssertTrue(stage.host.getCrossAccountCallSession() === call)
        XCTAssertTrue(stage.opened.isEmpty)
        end(call)
        XCTAssertFalse(stage.host.hasActiveCall)
    }

    func testACallFromAHiddenChatIsBusyAndOpensNothing() throws {
        let stage = openStage(), postbox = Self.account.postbox, userId = Self.account.peerId, chats = HiddenChatsContext.context(for: Self.account)
        _ = Self.outcome(HiddenChatsStorage.update(postbox: postbox, userId: userId) { $0.adding([Self.friend]) })
        defer {
            _ = Self.outcome(HiddenChatsStorage.update(postbox: postbox, userId: userId) { $0.removing([Self.friend]) })
            _ = Self.wait { chats.current.allowsActivity(from: Self.friend) }
        }
        XCTAssertTrue(Self.wait { !chats.current.allowsActivity(from: Self.friend) })
        XCTAssertEqual(dropReason(try ring(from: Self.friend)), .ended(.busy))
        XCTAssertFalse(stage.host.hasActiveCall)
        XCTAssertTrue(stage.opened.isEmpty)
    }

    func testTheCallsTabListsAStoredCallAndCallsBack() throws {
        let stage = openStage(), id = MessageId(peerId: Self.friend, namespace: Namespaces.Message.Cloud, id: 9_000), tags: GlobalMessageTags = [.Calls, .MissedCalls]
        let missed = TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: .missed, duration: nil, isVideo: false))
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming], tags: [], globalTags: tags, localTags: [], forwardInfo: nil,
                                   authorId: Self.friend, text: "", attributes: [], media: [missed])
        _ = Self.outcome(Self.account.postbox.transaction { $0.replaceGlobalMessageTagsHole(globalTags: tags, index: .absoluteUpperBound(), with: nil, messages: [message]) })
        defer { _ = Self.outcome(Self.account.postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) }) }
        let page = try XCTUnwrap(LoomScreens.controller("calls.recent", context: stage.context) as? LoomScreenController)
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 300, height: 600))
        var title: Value?
        XCTAssertTrue(Self.wait {
            guard case let .record(data)? = page.loomView?.runtime.value(of: "data"), case let .record(call)? = data["calls"]?.asList?.first else { return false }
            title = call["title"]
            return true
        })
        XCTAssertEqual(title, "Alice Cooper")
        var hooks = LoomAppDataAccountHooks(context: stage.context, visibility: .complete())
        hooks.connect(stage.context)
        hooks.connectCalls(stage.context)
        XCTAssertEqual(hooks.callLogsDirectory, callLogsPath(account: Self.account))
        let call = try startsACall { hooks.redial(Self.friend, id, nil).start() }
        XCTAssertEqual(call.peerId, Self.friend)
        end(call)
    }
}
