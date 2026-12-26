import CLoomHost
import CAndroidProcess
import Foundation
import LoomDesktop
import PlatformServices
import TelegramStart

@_cdecl("telegram_android_main")
public func telegramAndroidMain() {
    let environment = ProcessInfo.processInfo.environment
    if let app = environment["LOOM_ANDROID_APP"] {
        set_program_path(app + "/Telegram", "Telegram")
    }
    for name in ["TELEGRAM_API_ID", "TELEGRAM_API_HASH"] {
        if let value = Bundle.main.object(forInfoDictionaryKey: name) as? String { setenv(name, value, 1) }
    }
    let files = URL(fileURLWithPath: environment["LOOM_ANDROID_FILES"] ?? NSHomeDirectory())
    let folder = files.appendingPathComponent("accounts")
    var arguments = launchArguments().split(separator: " ").map(String.init)
    let isSample = arguments.contains("--sample"), usesTestServers = arguments.contains("--test-servers")
    arguments.removeAll { ["--sample", "--test-servers"].contains($0) }
    do {
        Platform.install(Platform.headless(input: WindowInput.start(), films: StartFilms.make()))
        let program = try LoomHostProgram(TelegramStart.windowArguments(arguments, keptIn: folder), size: TelegramStart.size)
        let start: TelegramStart
        do {
            start = try TelegramStart(folder: isSample ? files.appendingPathComponent("sample") : folder, size: program.size, usesTestServers: usesTestServers, warn: report)
        } catch {
            let failure = StartFailure(error), message = StartFailureWindow(failure, size: program.size)
            report(failure.text)
            _ = try program.run(message.window, title: "Telegram")
            if message.triesAgain { loom_android_restart() }
            return
        }
        if isSample {
            start.start(sample: files.appendingPathComponent("sample-media").path)
        } else {
            start.start()
        }
        _ = try program.run(start.window, title: "Telegram")
        start.finish()
    } catch {
        report("\(error)")
    }
}

private func launchArguments() -> String {
    let longestProperty = 92
    var value = [CChar](repeating: 0, count: longestProperty)
    __system_property_get("debug.telegram.arguments", &value)
    return String(cString: value)
}

private func report(_ message: String) { loom_android_log(message) }
