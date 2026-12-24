import Foundation
import XCTest
@testable import PreviewSenderRules

final class PreviewSenderFileTests: XCTestCase {
    func testTheKeyChangesWithTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("photo.jpg"), other = folder.appendingPathComponent("other.jpg")
        XCTAssertEqual(PreviewSenderFile.key(file), "\(file.path)|missing")

        try Data(repeating: 1, count: 10).write(to: file)
        try Data(repeating: 1, count: 10).write(to: other)
        let first = PreviewSenderFile.key(file)
        XCTAssertTrue(first.hasPrefix("\(file.path)|"))
        XCTAssertFalse(first.hasSuffix("|missing"))
        XCTAssertEqual(PreviewSenderFile.key(file), first)
        XCTAssertNotEqual(PreviewSenderFile.key(other), first)

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: file.path)
        let dated = PreviewSenderFile.key(file)
        XCTAssertNotEqual(dated, first)

        try Data(repeating: 2, count: 11).write(to: file)
        XCTAssertNotEqual(PreviewSenderFile.key(file), dated)
    }
}
