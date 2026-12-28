import Foundation
import Localization
import SwiftSignalKit
import TelegramRust

public struct PickedFile: Equatable {
    public let url: URL, size: Int64, isFolder: Bool
    public init(url: URL, size: Int64, isFolder: Bool) { (self.url, self.size, self.isFolder) = (url, size, isFolder) }
}

public enum FileChecks {
    public static var look: (URL) -> PickedFile? = { url in
        let path = Array(url.path.utf8)
        var answer = [UInt8](repeating: 0, count: 9)
        guard telegram_file_check(0, path, path.count, &answer, answer.count) == TELEGRAM_RUST_DONE else { return nil }
        return PickedFile(url: url, size: Int64(clamping: answer[1...].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }), isFolder: answer[0] == 1)
    }

    fileprivate enum Step { case waiting, running, over }
    fileprivate static let places = DispatchSemaphore(value: 4)
}

public func pickedFiles(_ urls: [URL], movedInto temporary: URL = FileManager.default.temporaryDirectory) -> Signal<[PickedFile?], NoError> {
    Signal { subscriber in
        let step = Atomic(value: FileChecks.Step.waiting), leave = { if step.swap(.over) == .running { FileChecks.places.signal() } }
        Thread.detachNewThread {
            FileChecks.places.wait()
            guard step.modify({ $0 == .waiting ? .running : $0 }) == .running else {
                FileChecks.places.signal()
                return
            }
            defer { leave() }
            var files: [PickedFile?] = []
            for url in urls {
                guard step.with({ $0 == .running }) else { return }
                files.append(FileChecks.look(url).flatMap { moved($0, into: temporary) })
            }
            subscriber.putNext(files)
            subscriber.putCompletion()
        }
        return ActionDisposable(action: leave)
    }
}

public func unreadableFilesText(_ urls: [URL]) -> String {
    translate(key: "AIAssistant.ChatContents.CouldNotReadFile", [urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ") + (urls.count > 3 ? ", …" : "")])
}

private func moved(_ picked: PickedFile, into temporary: URL) -> PickedFile? {
    guard picked.url.path.contains("/T/TemporaryItems/") else { return picked }
    let folder = temporary.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent(picked.url.lastPathComponent)
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: picked.url, to: file)
        return PickedFile(url: file, size: picked.size, isFolder: picked.isFolder)
    } catch {
        try? FileManager.default.removeItem(at: folder)
        return nil
    }
}
