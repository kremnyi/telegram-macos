import Foundation
import SwiftSignalKit
import TelegramCore

public final class PendingPurchases {
    public static let shared = PendingPurchases()
    private let lock = NSLock()
    private var active: [String: AnyObject] = [:]
    private let withdrawals = ValuePromise<[String: Int64]>([:])
    private var waiting: [String: (amount: Int64, work: DisposableSet)] = [:] {
        didSet { withdrawals.set(waiting.mapValues { $0.amount }) }
    }

    private final class Attempt<T> {
        var listeners: [(T?) -> Void] = []
        var selection: [Int64] = []
    }

    public struct Key {
        fileprivate let identity: String
        fileprivate let selection: [Int64]

        public init(_ account: Account, _ source: BotPaymentInvoiceSource, quantity: Int = 1) {
            self.init(accountID: account.id.int64, source, quantity: quantity)
        }
        public init(withdrawalFrom accountID: Int64) {
            identity = "\(accountID)/ton-withdrawal"
            selection = []
        }
        init(accountID: Int64, _ source: BotPaymentInvoiceSource, quantity: Int = 1) {
            var selection: [Int64] = []
            let id: String
            switch source {
            case let .slug(slug): id = "invoice/\(slug)"
            case let .message(m): id = "message/\(m.peerId.toInt64())/\(m.namespace)/\(m.id)"
            case let .starsChatSubscription(hash): id = "subscription/\(hash)"
            case let .starGift(_, upgrade, peer, gift, _, _): id = "gift/\(peer.toInt64())/\(gift)"; selection = [Int64(quantity), upgrade ? 1 : 0]
            case let .starGiftAuctionBid(_, _, peer, gift, amount, _, _): id = "bid/\(gift)"; selection = [peer?.toInt64() ?? 0, amount]
            case let .premiumGift(peer, option, _, _): id = "premium/\(peer.toInt64())"; selection = [Int64(option.months)]
            case let .giftCode(users, _, _, option, _, _):
                id = "premium/" + users.map { String($0.toInt64()) }.sorted().joined(separator: "/")
                selection = [Int64(option.months)]
            case let .stars(option, _): id = "top-up"; selection = [option.count]
            case let .starsGift(peer, count, _, _): id = "stars/\(peer.toInt64())"; selection = [count]
            case let .premiumGiveaway(peer, _, _, _, _, _, _, _, _, _, option):
                id = "giveaway/\(peer.toInt64())"; selection = [0, Int64(option.users), Int64(option.months)]
            case let .starsGiveaway(stars, peer, _, _, _, _, _, _, _, _, _, users):
                id = "giveaway/\(peer.toInt64())"; selection = [1, Int64(users), stars]
            default: id = "other"
            }
            identity = "\(accountID)/\(id)"
            self.selection = selection
        }
    }

    public func withdrawing(_ key: Key) -> Signal<Int64?, NoError> {
        withdrawals.get() |> map { $0[key.identity] } |> distinctUntilChanged
    }

    public func withdraw(_ account: Account, _ payments: TelegramEngine.Payments, password: String, amount: Int64) -> Signal<Void, WithdrawTonRevenueToWalletError> {
        let peerId = account.peerId
        return withdrawal(.init(withdrawalFrom: account.id.int64), amount: amount, unknown: .outcomeUnknown) {
            let revenue = payments.peerStarsRevenueContext(peerId: peerId, ton: true)
            let history = payments.peerStarsTransactionsContext(subject: .peer(peerId: peerId, ton: true), mode: .all)
            let balanceRead = Signal<Void, NoError> { subscriber in
                var cached = true
                let disposable = revenue.state.start(next: { if !cached && $0.stats != nil { subscriber.putNext(()) } })
                cached = false
                revenue.reload()
                return ActionDisposable { withExtendedLifetime(revenue) { disposable.dispose() } }
            }
            let historyRead = Signal<Void, NoError> { subscriber in
                var loading = false
                let disposable = history.state.start(next: {
                    if $0.isLoading { loading = true } else if loading { subscriber.putNext(()) }
                })
                history.reload()
                return ActionDisposable { withExtendedLifetime(history) { disposable.dispose() } }
            }
            return (payments.withdrawTonRevenueToWallet(password: password, amount: amount), balanceRead, historyRead)
        }
    }

    func withdrawal<E: Equatable>(_ key: Key, amount: Int64, unknown: E, late: Signal<Void, NoError> = .single(()) |> delay(60, queue: .mainQueue()), _ make: @escaping () -> (send: Signal<Void, E>, balance: Signal<Void, NoError>, history: Signal<Void, NoError>)) -> Signal<Void, E> {
        Signal { subscriber in
            var started = false
            self.run(key, receive: { (_: Void?) in }) { [self] finish in
                started = true
                let (send, balance, history) = make()
                let read = combineLatest(queue: .mainQueue(), balance, history) |> take(1) |> deliverOnMainQueue
                let work = DisposableSet(), request = MetaDisposable(), reading = MetaDisposable(), clock = MetaDisposable()
                [request, reading, clock].forEach(work.add)
                waiting[key.identity] = (amount, work)
                let free = { [self] in
                    guard waiting[key.identity]?.work === work else { return }
                    work.dispose()
                    finish(())
                    waiting[key.identity] = nil
                }
                let readAgain = {
                    reading.set(read.start(next: { _ in free() }))
                    subscriber.putError(unknown)
                }
                request.set((send |> deliverOnMainQueue).start(error: { error in
                    clock.dispose()
                    if error == unknown { readAgain() } else { free(); subscriber.putError(error) }
                }, completed: {
                    free()
                    subscriber.putNext(())
                    subscriber.putCompletion()
                }))
                clock.set(late.start(next: { readAgain() }))
            }
            if !started { subscriber.putError(unknown) }
            return EmptyDisposable
        }
    }

    public func payment<T, E>(_ key: Key, blocked: Signal<T, E>, _ make: @escaping () -> Signal<T, E>) -> Signal<T, E> {
        Signal { subscriber in
            self.run(key, receive: { (reply: Signal<T, E>?) in
                _ = (reply ?? blocked).startStandalone(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
            }) { finish in
                _ = (make() |> take(1) |> deliverOnMainQueue).startStandalone(next: { finish(.single($0)) }, error: { finish(.fail($0)) }, completed: { finish(.complete()) })
            }
            return EmptyDisposable
        }
    }

    @discardableResult public func run<T>(_ key: Key, receive: @escaping (T?) -> Void, start: ((@escaping (T) -> Void) -> Void)? = nil) -> Bool {
        let identity = key.identity
        let attempt = Attempt<T>()
        lock.lock()
        if let current = active[identity] {
            let existing = (current as? Attempt<T>).flatMap { $0.selection == key.selection ? $0 : nil }
            existing?.listeners.append(receive)
            lock.unlock()
            if existing == nil { receive(nil) }
            return true
        }
        guard let start else { lock.unlock(); return false }
        attempt.selection = key.selection
        attempt.listeners = [receive]
        active[identity] = attempt
        lock.unlock()
        start { [self] value in
            let listeners = lock.withLock { () -> [(T?) -> Void] in
                guard active[identity] === attempt else { return [] }
                active[identity] = nil
                defer { attempt.listeners.removeAll() }
                return attempt.listeners
            }
            for listener in listeners { listener(value) }
        }
        return true
    }
}

public extension InAppPurchaseManagerProtocol {
    func purchase(_ product: InAppPurchaseProduct, quantity: Int32 = 1, purpose: AppStoreTransactionPurpose, key: PendingPurchases.Key) -> Signal<String, NoError> {
        PendingPurchases.shared.payment(key, blocked: .single("pending")) { [self] in
            buyProduct(product, quantity: quantity, purpose: purpose) |> take(1) |> deliverOnMainQueue
            |> map { _ in "paid" } |> `catch` { error in
                switch error {
                case .generic, .assignFailed: return .single("unknown")
                case .network: return .single("network")
                case .notAllowed: return .single("notAllowed")
                case .cantMakePayments: return .single("cantMakePayments")
                case .cancelled: return .single("storeCancelled")
                }
            }
        }
    }
}
