import ContentDigest
import DocumentRecords
import Foundation
import PlatformServices

final class DocumentPoisonFile: DocumentFailurePolicy.Store {
    private final class Ledger {
        private(set) var keys: [Data] = []
        private(set) var known = Set<Data>()
        private(set) var generation: UInt64 = 1
        var isLoaded = false

        func insert(_ key: Data) {
            guard known.insert(key).inserted else { return }
            keys.append(key)
            generation += 1
        }
    }

    private static let keyBytes = SHA256Digest.byteCount
    private static let maximumBytes = 1 << 20
    private static let lock = NSLock()
    private static var ledgers: [[String]: Ledger] = [:]
    private let files = Platform.current.regularFiles
    private let file: URL
    private let build: String
    private let stamp: [UInt8]
    private let ledger: Ledger

    init(file: URL, build: String) {
        self.file = file
        self.build = build
        stamp = SHA256Digest.hash(Data("DocumentPoisonFile:\(build)".utf8))
        ledger = Self.lock.withLock {
            let ledger = Self.ledgers[[file.path, build]] ?? Ledger()
            Self.ledgers[[file.path, build]] = ledger
            return ledger
        }
    }

    private func read() -> Bool? {
        guard let bytes = files.readFile(file, maximumBytes: Self.maximumBytes)?.bytes else {
            let size = files.version(ofFile: file.path)?.size ?? 0
            return size > 0 && size <= Self.maximumBytes && !files.isLink(file.path) ? nil : false
        }
        guard bytes.count % Self.keyBytes == 0, build.isEmpty || bytes.starts(with: stamp) else { return false }
        for start in stride(from: Self.keyBytes, to: bytes.count, by: Self.keyBytes) {
            ledger.insert(Data(bytes[start ..< start + Self.keyBytes]))
        }
        return true
    }

    private func write(_ keys: [Data]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try keys.suffix(Self.maximumBytes / Self.keyBytes - 1).reduce(into: Data(stamp)) { $0.append($1) }.write(to: file, options: .atomic)
            return true
        } catch { return false }
    }

    private func append(_ key: Data) -> Bool {
        guard let size = files.version(ofFile: file.path)?.size, size > 0, size < Self.maximumBytes, size % Int64(Self.keyBytes) == 0 else { return false }
        return files.append([UInt8](key), to: file.path) == Self.keyBytes
    }

    private func withLedger<T>(_ body: (Ledger) -> T) -> T? {
        Self.lock.withLock {
            if !ledger.isLoaded { ledger.isLoaded = read().map { $0 || write([]) } ?? false }
            return ledger.isLoaded ? body(ledger) : nil
        }
    }

    var currentGeneration: UInt64? { withLedger { $0.generation } }
    func recentKeys() -> (keys: [Data], generation: UInt64)? { withLedger { ($0.keys.reversed(), $0.generation) } }
    func contains(_ key: Data) -> Bool? { withLedger { $0.known.contains(key) } }
    func hasAnyPoison() -> Bool? { withLedger { !$0.keys.isEmpty } }

    func record(_ key: Data) -> Bool {
        guard key.count == Self.keyBytes else { return false }
        return withLedger { ledger in
            guard ledger.known.contains(key) || append(key) || read() != nil && write(ledger.keys + [key]) else { return false }
            ledger.insert(key)
            return true
        } ?? false
    }
}
