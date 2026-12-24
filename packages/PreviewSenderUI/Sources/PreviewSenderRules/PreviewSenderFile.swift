import Foundation

public enum PreviewSenderFile {
    public static func key(_ url: URL) -> String {
        #if os(Windows)
        guard let info = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "\(url.path)|missing" }
        let modified = (info[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return "\(url.path)|\((info[.size] as? NSNumber)?.int64Value ?? 0)|\(modified)"
        #else
        var info = stat()
        guard stat(url.path, &info) == 0 else { return "\(url.path)|missing" }
        #if canImport(Darwin)
        let (modified, changed) = (info.st_mtimespec, info.st_ctimespec)
        #else
        let (modified, changed) = (info.st_mtim, info.st_ctim)
        #endif
        return "\(url.path)|\(info.st_ino)|\(info.st_size)|\(modified.tv_sec).\(modified.tv_nsec)|\(changed.tv_sec).\(changed.tv_nsec)"
        #endif
    }
}
