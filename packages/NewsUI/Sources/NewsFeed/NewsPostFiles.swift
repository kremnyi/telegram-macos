import Foundation
import Postbox
import TelegramCore
import LoomCore

package struct NewsPostFile {
    package let message: Message
    package let file: TelegramMediaFile
    package let isVoice: Bool
    package let isMusic: Bool
    package let duration: Int
    let sizeText: String
    package let fileName: String
    package let title: String
    let performer: String

    static func shows(_ file: TelegramMediaFile) -> Bool {
        !file.isVideo && !file.isAnimated && !file.isInstantVideo && !file.isSticker && !file.isAnimatedSticker && !file.isVideoSticker
    }

    package static let limit = 10

    package static func items(_ post: NewsPost) -> [NewsPostFile] {
        let files = (post.albumMessages.isEmpty ? [post.message] : post.albumMessages).flatMap { message -> [NewsPostFile] in
            guard !message.containsSecretMedia else { return [] }
            return message.media.compactMap { media in
                guard let file = media as? TelegramMediaFile, shows(file) else { return nil }
                return NewsPostFile(message: message, file: file)
            }
        }
        return Array(files.prefix(limit))
    }

    package init(message: Message, file: TelegramMediaFile) {
        self.message = message
        self.file = file
        sizeText = file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""
        var audio: (isVoice: Bool, duration: Int, title: String?, performer: String?)?
        for attribute in file.attributes {
            if case let .Audio(isVoice, duration, title, performer, _) = attribute {
                audio = (isVoice, duration, title, performer)
            }
        }
        isVoice = audio?.isVoice == true
        isMusic = !isVoice && audio != nil && (file.isMusic || audio?.title != nil || audio?.performer != nil)
        duration = audio?.duration ?? 0
        fileName = file.fileName ?? ""
        title = audio?.title ?? ""
        performer = audio?.performer ?? ""
    }

    package func value(id: Int, thumb: String = "") -> Value {
        .record(LoomRecord([
            "id": .int(id),
            "isVoice": .bool(isVoice),
            "isMusic": .bool(isMusic),
            "duration": .int(duration),
            "sizeText": .string(sizeText),
            "fileName": .string(fileName),
            "title": .string(title),
            "performer": .string(performer),
            "thumb": .string(thumb),
            "progress": .double(-1),
        ]))
    }
}
