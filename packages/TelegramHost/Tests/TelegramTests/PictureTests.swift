import Foundation
import XCTest

final class PictureTests: XCTestCase {
    private static func ring() -> Data {
        typealias Point = (x: Double, y: Double, z: Double)
        var facets = Data(), count: UInt32 = 0
        func add(_ value: Float) { var bits = value.bitPattern.littleEndian; facets.append(Data(bytes: &bits, count: 4)) }
        func triangle(_ a: Point, _ b: Point, _ c: Point) {
            for _ in 0..<3 { add(0) }
            for point in [a, b, c] { add(Float(point.x)); add(Float(point.y)); add(Float(point.z)) }
            facets.append(contentsOf: [0, 0]); count += 1
        }
        func quad(_ a: Point, _ b: Point, _ c: Point, _ d: Point) { triangle(a, b, c); triangle(a, c, d) }
        func band(_ i: Int, _ j: Int) -> Point {
            let turn = Double(i) / 144 * 2 * Double.pi, side = Double(j) / 32 * 2 * Double.pi, distance = 10 + 1.25 * cos(side)
            return (distance * cos(turn), distance * sin(turn), 1.7 * sin(side))
        }
        for i in 0..<144 { for j in 0..<32 { quad(band(i, j), band(i + 1, j), band(i + 1, j + 1), band(i, j + 1)) } }
        func gem(_ radius: Double, _ y: Double, _ k: Int, _ shift: Double) -> Point {
            let turn = (Double(k) + shift) / 8 * 2 * Double.pi
            return (radius * cos(turn), 13.2 + y, radius * sin(turn))
        }
        for k in 0..<8 {
            triangle((0, 14.9, 0), gem(2.3, 1.7, k + 1, 0), gem(2.3, 1.7, k, 0))
            triangle(gem(2.3, 1.7, k, 0), gem(2.3, 1.7, k + 1, 0), gem(3.8, 0, k, 0.5))
            triangle(gem(2.3, 1.7, k + 1, 0), gem(3.8, 0, k + 1, 0.5), gem(3.8, 0, k, 0.5))
            triangle(gem(3.8, 0, k, 0.5), gem(3.8, 0, k + 1, 0.5), (0, 9.6, 0))
        }
        var data = Data(count: 80), length = count.littleEndian
        data.append(Data(bytes: &length, count: 4)); data.append(facets)
        return data
    }

    func testPicturesOfAModelInAChat() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pictures-" + UUID().uuidString), program = Bundle.main.bundleURL.appendingPathComponent("Telegram")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Self.ring().write(to: folder.appendingPathComponent("model.stl"))
        print("HELPER", FileManager.default.isExecutableFile(atPath: Bundle.main.bundleURL.appendingPathComponent("ModelPreviewService").path))
        var click: String?
        for (name, look, steps) in [("day", "--day", []), ("night", "--night", []), ("viewer", "--day", ["click"])] as [(String, String, [String])] {
            let shot = folder.appendingPathComponent(name + ".png"), tree = folder.appendingPathComponent(name + ".json"), process = Process(), output = Pipe()
            var arguments = ["--root", folder.appendingPathComponent("root-" + name).path, look, "--sample", folder.path, "--size", "900x640", "--open", "chat.screen", "--peer", "7770002", "--wait", "15"]
            if !steps.isEmpty { arguments += ["--click", click ?? "300,300", "--wait", "8"] }
            process.executableURL = program
            process.arguments = arguments + ["--shot", shot.path, "--tree", tree.path]
            process.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path]) { $1 }
            process.standardError = output
            try process.run()
            let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            print("RUN", name, process.terminationStatus, log.suffix(1500))
            let elements = (try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]) ?? []
            for element in elements where "\(element["text"] ?? "")".contains("ring") || "\(element["image"] ?? "")".contains("model") || "\(element["kind"] ?? "")".contains("native") {
                let words = ["id", "kind", "text", "frame", "window", "image", "visible"].map { "\($0)=\(element[$0] ?? "")" }
                print("ELEMENT", name, words.joined(separator: " ").replacingOccurrences(of: "\n", with: " ").prefix(400))
                if name == "day", "\(element["text"] ?? "")".contains("ring.stl"), let frame = ((element["window"] ?? element["frame"]) as? [Any])?.compactMap({ Double("\($0)") }), frame.count == 4 { click = "\(Int(frame[0]) + 100),\(Int(frame[1]) - 120)" }
            }
            print("CLICK", click ?? "none")
            guard let data = try? Data(contentsOf: shot) else { print("NO PICTURE", name); continue }
            let text = Array(data.base64EncodedString())
            print("PNG \(name) BEGIN")
            for start in stride(from: 0, to: text.count, by: 4000) { print("PNG \(name) " + String(text[start..<min(start + 4000, text.count)])) }
            print("PNG \(name) END")
        }
    }
}
