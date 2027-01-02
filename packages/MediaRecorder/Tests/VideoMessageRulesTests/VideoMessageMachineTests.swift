import VideoMessageRules
import XCTest

final class VideoMessageMachineTests: XCTestCase {
    func testEveryEventAndEffectCrossesToRust() {
        let machine = VideoMessageMachine(path: "é 🎥")
        XCTAssertEqual(machine.handle(.start), [.publish(.starting), .openCapture])
        XCTAssertEqual(machine.handle(.ready), [.publish(.recording), .begin("é 🎥")])
        XCTAssertEqual([.prepared, .elapsed(3), .pause].flatMap(machine.handle), [.end])
        XCTAssertTrue(machine.isEnding)
        XCTAssertEqual(machine.handle(.ended(seconds: 3)), [.publish(.paused)])
        XCTAssertEqual(machine.handle(.trim(1 ..< 2, path: "t")), [.join(1, ["é 🎥"], range: 1 ..< 2, path: "t")])
        XCTAssertTrue(machine.isTrimming)
        XCTAssertEqual(machine.handle(.joined(1, .init(path: "t", seconds: 1))), [.publish(.paused)])
        XCTAssertEqual(machine.handle(.resume(path: "b")), [.abandonJoin, .publish(.recording), .begin("b")])
        XCTAssertFalse(machine.isOriginalTake)
        XCTAssertEqual(machine.handle(.failure), [.publish(.paused), .closeCapture, .notStored(seconds: 1, isSent: false)])
        XCTAssertEqual(machine.result, .init(path: "t", seconds: 1))
        XCTAssertEqual(machine.segments, [.init(path: "t", seconds: 1)])
        XCTAssertEqual(machine.completed, 1)
        XCTAssertEqual(machine.handle(.deviceLost), [])
        XCTAssertEqual(machine.handle(.stop), [.publish(.stopping), .abandonJoin, .publish(.finished), .closeCapture])
        XCTAssertEqual(machine.handle(.cancel), [])
        XCTAssertNil(machine.result)
        XCTAssertEqual(machine.files, ["é 🎥", "t", "b"])

        let restored = VideoMessageMachine(path: "a")
        XCTAssertEqual(restored.handle(.restore([.init(path: "a", seconds: 3), .init(path: "c", seconds: 2)])),
                       [.join(1, ["a", "c"], range: nil, path: "a.joined0.mp4")])
        XCTAssertEqual(restored.handle(.cancel), [.publish(.stopped), .abandonJoin, .closeCapture])
        XCTAssertEqual(restored.phase, .stopped)
    }
}
