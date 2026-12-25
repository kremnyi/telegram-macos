import Foundation

let programFolders = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]

func installedProgram(_ names: [String], in folders: [String]) -> URL? {
    names.lazy.flatMap { name in folders.lazy.filter { $0.hasPrefix("/") }.map { $0 + "/" + name } }
        .first(where: FileManager.default.isExecutableFile).map { URL(fileURLWithPath: $0) }
}

struct DesktopFileDialog {
    var folders = programFolders

    func show(_ request: PortalFileChooserRequest, completion: @escaping (PortalFileChooserResponse) -> Void) -> (() -> Void)? {
        guard let program = installedProgram(["kdialog", "zenity"], in: folders) else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = program
        process.arguments = program.lastPathComponent == "zenity" ? Self.zenity(request) : Self.kdialog(request)
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        DispatchQueue.global(qos: .userInitiated).async {
            let paths = ("\n" + String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).dropLast()).components(separatedBy: "\n/").dropFirst()
            process.waitUntilExit()
            let code = process.terminationReason == .exit ? UInt32(process.terminationStatus) : 2
            completion(PortalFileChooserResponse(code: code, uris: paths.map { URL(fileURLWithPath: "/" + $0).absoluteString }))
        }
        return { process.terminate() }
    }

    private static func zenity(_ request: PortalFileChooserRequest) -> [String] {
        var arguments = ["--file-selection", "--separator=\n"]
        if let place = place(of: request) { arguments.append("--filename=" + place) }
        if request.method == .save { arguments += ["--save", "--confirm-overwrite"] }
        if request.options["directory"] == .flag(true) { arguments.append("--directory") }
        if request.options["multiple"] == .flag(true) { arguments.append("--multiple") }
        return arguments + filters(of: request) { "--file-filter=\($0) | \($1)" }
    }

    private static func kdialog(_ request: PortalFileChooserRequest) -> [String] {
        let place = place(of: request) ?? NSHomeDirectory()
        if request.options["directory"] == .flag(true) { return ["--getexistingdirectory", place] }
        if request.method == .save { return ["--getsavefilename", place] }
        return ["--getopenfilename", place] + filters(of: request) { "\($1)|\($0)" }
            + (request.options["multiple"] == .flag(true) ? ["--multiple", "--separate-output"] : [])
    }

    private static func filters(of request: PortalFileChooserRequest, _ argument: (String, String) -> String) -> [String] {
        guard case let .filters(filters)? = request.options["filters"] else { return [] }
        return filters.compactMap { filter in
            let globs = filter.rules.compactMap { rule -> String? in if case let .glob(glob) = rule { return glob } else { return nil } }
            return globs.isEmpty ? nil : argument(filter.name, globs.joined(separator: " "))
        }
    }

    private static func place(of request: PortalFileChooserRequest) -> String? {
        var folder: String?, name: String?
        if case let .path(bytes)? = request.options["current_folder"] { folder = String(decoding: bytes.dropLast(), as: UTF8.self) }
        if case let .string(text)? = request.options["current_name"] { name = text }
        return folder == nil && name == nil ? nil : (folder ?? NSHomeDirectory()) + "/" + (name ?? "")
    }
}
