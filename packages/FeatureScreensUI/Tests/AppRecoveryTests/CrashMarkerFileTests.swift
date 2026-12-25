import AppRecovery
import Foundation
import XCTest

final class CrashMarkerFileTests: XCTestCase {
    private let folder = NSTemporaryDirectory() + "CrashMarkerFileTests-" + UUID().uuidString

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }

    private func read(_ contents: String) throws -> CrashMarker? {
        try contents.write(toFile: folder + "/crashhandler-signal", atomically: true, encoding: .utf8)
        return readCrashMarker(folder: folder)
    }

    func testTheMarkerOfTheLastRunIsReadAndCleared() throws {
        XCTAssertNil(readCrashMarker(folder: folder))
        let marker = try XCTUnwrap(read("11 3\nbundle 283288\nqueue org.telegram.work\nthread mtproto-1\n"))
        XCTAssertEqual([marker.bundleVersion, marker.queueLabel, marker.threadName], ["283288", "org.telegram.work", "mtproto-1"])
        XCTAssertTrue(marker.signal == 11 && marker.elapsed == 3 && marker.isInstantCrash)
        clearCrashMarker(folder: folder)
        XCTAssertNil(readCrashMarker(folder: folder))
    }

    func testOnlyTheFirstStartAfterAnEarlyCrashOffersRecovery() throws {
        for seconds in [0, 14, 15, 40] {
            _ = try read("11 \(seconds)\nbundle 7\nqueue work\nthread net\n")
            var messages: [String] = []
            let marker = try XCTUnwrap(takeCrashMarker(folder: folder) { messages.append($0) })
            XCTAssertEqual(marker.isInstantCrash, seconds < 15)
            XCTAssertEqual(messages.first, "the previous run crashed: signal 11 after \(seconds).0 s, build 7, queue work, thread net")
            XCTAssertEqual(messages.count, seconds < 15 ? 2 : 1)
            XCTAssertNil(takeCrashMarker(folder: folder) { _ in XCTFail() })
        }
        _ = try read("broken")
        XCTAssertNil(takeCrashMarker(folder: folder) { _ in XCTFail() })
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder + "/crashhandler-signal"))
    }

    func testAnOldOrBrokenMarkerIsNoInstantCrash() throws {
        let old = try XCTUnwrap(read("6 15"))
        XCTAssertFalse(old.isInstantCrash)
        for contents in ["", "6", "x 1\nbundle 1\n"] { XCTAssertNil(try read(contents)) }
    }
}
