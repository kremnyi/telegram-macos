import XCTest
import SwiftSignalKit
@testable import TelegramContext

private final class Request<T, E> {
    private var subscriber: Subscriber<T, E>?
    private(set) var starts = 0
    private(set) var dropped = false
    lazy var signal = Signal<T, E> { subscriber in
        self.subscriber = subscriber
        self.starts += 1
        self.dropped = false
        return ActionDisposable { self.dropped = true }
    }
    func answer(_ value: T) { subscriber?.putNext(value) }
    func complete() { subscriber?.putCompletion() }
    func fail(_ error: E) { subscriber?.putError(error) }
}

private enum Failure: Equatable { case unknown, password }

private final class Withdrawal {
    let send = Request<Void, Failure>()
    let balance = Request<Void, NoError>()
    let history = Request<Void, NoError>()
    let minute = ValuePipe<Void>()
    var done = 0, errors: [Failure] = []
    private(set) var waiting: Int64?
    private let queue: PendingPurchases, key: PendingPurchases.Key, watch: Disposable?

    init(_ queue: PendingPurchases, account: Int64 = 1) {
        self.queue = queue
        key = .init(withdrawalFrom: account)
        var seen: ((Int64?) -> Void)?
        watch = queue.withdrawing(key).start(next: { seen?($0) })
        seen = { [unowned self] in waiting = $0 }
    }

    func press(_ amount: Int64 = 5) {
        _ = queue.withdrawal(key, amount: amount, unknown: .unknown, late: minute.signal()) {
            (self.send.signal, self.balance.signal, self.history.signal)
        }.start(error: { self.errors.append($0) }, completed: { self.done += 1 })
    }
}

final class PendingWithdrawalTests: XCTestCase {
    func testAnUnansweredRequestStaysOffAfterTheMinute() {
        let page = Withdrawal(PendingPurchases())
        page.press()
        page.minute.putNext(())
        XCTAssertEqual(page.errors, [.unknown])
        XCTAssertEqual(page.waiting, 5)
        XCTAssertFalse(page.send.dropped)
        page.press()
        XCTAssertEqual(page.send.starts, 1)
        XCTAssertEqual(page.errors, [.unknown, .unknown])
    }

    func testAnswersAndDefiniteErrorsFreeTheButton() {
        for late in [false, true] {
            for failure in [nil, Failure.password] {
                let page = Withdrawal(PendingPurchases())
                page.press()
                if late { page.minute.putNext(()) }
                if let failure { page.send.fail(failure) } else { page.send.complete() }
                XCTAssertNil(page.waiting)
                XCTAssertEqual(page.errors, late ? [.unknown] : failure.map { [$0] } ?? [])
                XCTAssertEqual(page.done, !late && failure == nil ? 1 : 0)
                page.press()
                XCTAssertEqual(page.send.starts, 2)
            }
        }
    }

    func testBothReadsFreeItAndDropTheRequest() {
        let page = Withdrawal(PendingPurchases())
        page.press()
        XCTAssertEqual(page.balance.starts, 0)
        page.minute.putNext(())
        page.balance.answer(())
        page.history.answer(())
        XCTAssertNil(page.waiting)
        XCTAssertTrue(page.send.dropped)
        page.press()
        XCTAssertEqual(page.send.starts, 2)
    }

    func testOneReadIsNotEnough() {
        for balanceAnswers in [true, false] {
            let page = Withdrawal(PendingPurchases())
            page.press()
            page.minute.putNext(())
            if balanceAnswers { page.balance.answer(()) } else { page.history.answer(()) }
            XCTAssertEqual(page.waiting, 5)
            page.press()
            XCTAssertEqual(page.send.starts, 1)
        }
    }

    func testALateUnknownErrorStartsTheReadsAgain() {
        let page = Withdrawal(PendingPurchases())
        page.press()
        page.minute.putNext(())
        page.balance.answer(())
        page.send.fail(.unknown)
        page.history.answer(())
        XCTAssertEqual(page.waiting, 5)
        XCTAssertEqual(page.balance.starts, 2)
        page.balance.answer(())
        XCTAssertNil(page.waiting)
        XCTAssertEqual(page.errors, [.unknown])
    }

    func testOneLockForEveryPlaceOfOneAccount() {
        let queue = PendingPurchases()
        let stars = Withdrawal(queue), gift = Withdrawal(queue), other = Withdrawal(queue, account: 2)
        stars.press()
        XCTAssertEqual(gift.waiting, 5)
        gift.press(9)
        other.press()
        XCTAssertEqual(gift.errors, [.unknown])
        XCTAssertEqual(gift.send.starts, 0)
        XCTAssertEqual(other.send.starts, 1)
        XCTAssertEqual(stars.waiting, 5)
    }
}
