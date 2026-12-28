import Foundation
import PlatformServices

final class StartShare {
    struct Files: Equatable {
        var urls: [URL] = []
        var problems: [String] = []
    }

    static let pathLimit = 500

    private let warn: (String) -> Void, activate: () -> Void, open: ([URL]) -> Void

    init(warn: @escaping (String) -> Void, activate: @escaping () -> Void = { Platform.current.application.activate(ignoringOtherApps: true) }, open: @escaping ([URL]) -> Void) {
        (self.warn, self.activate, self.open) = (warn, activate, open)
    }

    static func problem(_ path: String, files: FileManager = .default) -> String? {
        guard PlatformShareMessage.isAbsolutePath(path) else { return "\(path) is not an absolute path" }
        guard files.fileExists(atPath: path) else { return "\(path) does not exist" }
        guard files.isReadableFile(atPath: path) else { return "\(path) can't be read" }
        let type = (try? files.attributesOfItem(atPath: URL(fileURLWithPath: path).followingLinks.path))?[.type] as? FileAttributeType
        guard type == .typeRegular || type == .typeDirectory else { return "\(path) is neither a file nor a folder" }
        return nil
    }

    static func readable(_ paths: [String], files: FileManager = .default) -> Files {
        var result = Files()
        for path in paths {
            if let problem = Self.problem(path, files: files) { result.problems.append(problem) } else { result.urls.append(URL(fileURLWithPath: path)) }
        }
        return result
    }

    func receive(_ paths: [String]) {
        if paths.count > Self.pathLimit { warn("Not shared: only the first \(Self.pathLimit) of \(paths.count) files are taken") }
        let urls = paths.prefix(Self.pathLimit).filter { PlatformShareMessage.isAbsolutePath($0) }.map { URL(fileURLWithPath: $0, isDirectory: false) }
        guard !urls.isEmpty else { return }
        activate()
        open(urls)
    }
}

extension TelegramStart {
    public struct ShareRefused: Error, CustomStringConvertible {
        public let description: String
    }

    public static func takeShare(from arguments: inout [String]) -> [String]? {
        if let first = arguments.first, PlatformShareMessage.isAbsolutePath(first) { arguments.insert(PlatformShareEntry.option, at: 0) }
        guard let option = arguments.firstIndex(of: PlatformShareEntry.option), arguments.firstIndex(of: "--").map({ $0 > option }) ?? true else { return nil }
        defer { arguments.removeSubrange(option...) }
        var files = Array(arguments[(option + 1)...])
        if files.first == "--" { files.removeFirst() }
        return files
    }

    public static func sharedFiles(_ arguments: [String], in folder: String = FileManager.default.currentDirectoryPath) throws -> (paths: [String], problems: [String]) {
        var paths: [String] = [], problems: [String] = []
        for argument in PlatformShareMessage.resolve(arguments, in: folder) {
            switch argument {
            case let .file(path): paths.append(path)
            case let .refused(text, reason): problems.append("\(text.debugDescription) \(reason)")
            }
        }
        let files = StartShare.readable(paths)
        problems += files.problems
        let usable = files.urls.map(\.path)
        guard !usable.isEmpty else { throw ShareRefused(description: "No file to share. " + (problems.isEmpty ? "Name the files after --share." : problems.joined(separator: "; ") + ".")) }
        if case let .failure(refusal) = PlatformShareMessage.encode(usable) { throw ShareRefused(description: describe(refusal)) }
        return (usable, problems)
    }

    static func describe(_ refusal: PlatformShareMessage.Refusal) -> String {
        switch refusal {
        case .noFiles: return "No file to share."
        case let .tooLong(bytes, limit): return "Too many files to hand over at once: the list takes \(bytes) bytes and \(limit) is the most. Share fewer files, or a folder."
        case let .tooMany(count, limit): return "Too many files to hand over at once: \(count) is more than the \(limit) that Telegram takes. Share fewer files, or a folder."
        case let .notAPath(path): return "\(path.debugDescription) is not a path that every program can read."
        }
    }
}
