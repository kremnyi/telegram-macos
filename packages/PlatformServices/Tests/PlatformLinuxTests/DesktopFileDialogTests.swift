#if os(Linux)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class DesktopFileDialogTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func install(_ name: String, _ answer: String) throws {
        let program = folder.appendingPathComponent(name)
        try "#!/bin/sh\nprintf '%s\\0' \(name) \"$@\" > '\(folder.path)/log'\n\(answer)\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
    }

    private func answer(_ show: (PlatformFilePanels, @escaping (String) -> Void) -> Void) throws -> (result: String, arguments: [String]) {
        let answered = expectation(description: "answer")
        var result = ""
        let panels = PortalFilePanels(bus: AbsentPortal(), dialog: DesktopFileDialog(folders: ["relative", folder.path]), deliver: { $0() }, mimeType: { $0 }, filenameExtension: { $0 })
        show(panels) {
            result = $0
            answered.fulfill()
        }
        wait(for: [answered], timeout: 10)
        let log = (try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? ""
        return (result, log.split(separator: "\0").map(String.init))
    }

    private func open(_ request: PlatformOpenPanelRequest) throws -> (result: String, arguments: [String]) {
        try answer { panels, done in panels.open(request, host: .modal) { done(describe($0) { $0.map(\.path).joined(separator: "|") }) } }
    }

    private func save(_ request: PlatformSavePanelRequest) throws -> (result: String, arguments: [String]) {
        try answer { panels, done in panels.save(request, host: .modal) { done(describe($0, \.path)) } }
    }

    func testZenityOpensAndSavesWithoutAPortal() throws {
        try install("zenity", "printf '%s\\n' '/tmp/мои файлы/a b.png' '/tmp/100% #1.png' '/tmp/two\nlines.png'")
        let files = PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: ["png", "jpg"], directoryURL: URL(fileURLWithPath: "/tmp/мои файлы"))
        let opened = try open(files)
        XCTAssertEqual(opened.result, "/tmp/мои файлы/a b.png|/tmp/100% #1.png|/tmp/two\nlines.png")
        XCTAssertEqual(opened.arguments, ["zenity", "--file-selection", "--separator=\n", "--filename=/tmp/мои файлы/", "--multiple",
                                          "--file-filter=*.png, *.jpg | *.[pP][nN][gG] *.[jJ][pP][gG]"])
        try install("zenity", "echo '/tmp/отчёт 1.pdf'")
        let saved = try save(PlatformSavePanelRequest(nameFieldStringValue: "отчёт.pdf"))
        XCTAssertEqual(saved.result, "/tmp/отчёт 1.pdf")
        XCTAssertEqual(saved.arguments, ["zenity", "--file-selection", "--separator=\n", "--filename=\(NSHomeDirectory())/отчёт.pdf", "--save", "--confirm-overwrite"])
        XCTAssertEqual(try open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true)).arguments, ["zenity", "--file-selection", "--separator=\n", "--directory"])
    }

    func testKDialogComesFirst() throws {
        try install("zenity", "exit 1")
        try install("kdialog", "printf '%s\\n' /tmp/a /tmp/б")
        let folder = URL(fileURLWithPath: "/tmp/x y")
        let opened = try open(PlatformOpenPanelRequest(allowsMultipleSelection: true, allowedFileExtensions: ["png"], directoryURL: folder))
        XCTAssertEqual(opened.result, "/tmp/a|/tmp/б")
        XCTAssertEqual(opened.arguments, ["kdialog", "--getopenfilename", "/tmp/x y/", "*.[pP][nN][gG]|*.png", "--multiple", "--separate-output"])
        XCTAssertEqual(try open(PlatformOpenPanelRequest(directoryURL: folder)).arguments, ["kdialog", "--getopenfilename", "/tmp/x y/"])
        XCTAssertEqual(try save(PlatformSavePanelRequest(nameFieldStringValue: "-a.txt", allowedFileExtensions: ["txt"], directoryURL: folder)).arguments, ["kdialog", "--getsavefilename", "/tmp/x y/-a.txt"])
        XCTAssertEqual(try open(PlatformOpenPanelRequest(canChooseFiles: false, canChooseDirectories: true)).arguments, ["kdialog", "--getexistingdirectory", NSHomeDirectory()])
    }

    func testCancelledFailedAndMissingPrograms() throws {
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "failed")
        try install("zenity", "exit 1")
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "cancelled")
        try install("zenity", "exit 255")
        XCTAssertEqual(try open(PlatformOpenPanelRequest()).result, "failed")
    }

    func testClosingTheSheetEndsTheProgram() throws {
        try install("zenity", "exec tail -f /dev/null")
        let ended = expectation(description: "end")
        let request = PortalFileChooserRequest(open: PlatformOpenPanelRequest(), host: .modal, token: "t")
        let cancel = try XCTUnwrap(DesktopFileDialog(folders: [folder.path]).show(request) {
            XCTAssertEqual($0, PortalFileChooserResponse(code: 2, uris: []))
            ended.fulfill()
        })
        cancel()
        wait(for: [ended], timeout: 10)
        XCTAssertEqual(try answer { panels, done in panels.open(PlatformOpenPanelRequest(), host: .modal) { done(describe($0) { _ in "" }) }.cancel() }.result, "cancelled")
    }
}

private final class AbsentPortal: PortalBus {
    let uniqueName = ":1.7"
    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) { reply(nil) }
    func close(handle: String) { XCTFail(handle) }
}
#endif
