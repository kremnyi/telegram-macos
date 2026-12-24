import Foundation
import SwiftSignalKit
import XCTest
@testable import TelegramMediaImages

final class TextAttachmentTests: XCTestCase {
    func testAttachmentsWithOneNameBecomeSeparateFiles() throws {
        let stem = UUID().uuidString, done = expectation(description: "files")
        let contents = [Data([1]), Data([2, 2]), Data([3, 3, 3])]
        let result = Atomic<[URL]>(value: [])
        let disposable = prepareTextAttachments([("\(stem).png", contents[0]), ("\(stem).png", contents[1]), (stem, contents[2])]).start(next: { _ = result.swap($0) }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 10)
        let urls = result.with { $0 }
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        XCTAssertEqual(urls.map(\.lastPathComponent), ["\(stem).png", "\(stem)0.png", stem])
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, contents)
    }
}
