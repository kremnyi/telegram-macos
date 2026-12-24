import Foundation
import Postbox
import TelegramCore

private let newsCompactTextLimit = 1000

package func newsCompactCut(_ text: String) -> (text: String, length: Int) {
    let string = text as NSString
    guard string.length > newsCompactTextLimit else { return (text, string.length) }
    let end = string.rangeOfComposedCharacterSequence(at: newsCompactTextLimit).location
    return (string.substring(to: end) + "…", end)
}

private let newsSearchMatchOptions: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

func newsSearchSnippetStart(_ text: String, query: String) -> Int {
    let string = text as NSString
    let match = string.range(of: query, options: newsSearchMatchOptions)
    guard match.location != NSNotFound, match.location > 24 else { return 0 }
    var start = 0
    #if canImport(Darwin)
    string.enumerateSubstrings(in: NSRange(location: 0, length: match.location), options: [.byWords, .reverse]) { _, range, _, stop in
        if match.location - range.location > 12 || range.location == 0 {
            start = range.location
            stop.pointee = true
        }
    }
    #else
    var location = match.location, followedByWord = false
    for character in string.substring(to: match.location).reversed() where start == 0 {
        let isWord = character.isLetter || character.isNumber || "'\u{2019}".contains(character)
        if followedByWord, !isWord, match.location - location > 12 { start = location }
        followedByWord = isWord
        location -= character.utf16.count
    }
    #endif
    return start
}

private func newsSearchMatches(_ text: String, query: String) -> [NSRange] {
    let string = text as NSString
    var matches: [NSRange] = []
    var searchRange = NSRange(location: 0, length: string.length)
    while searchRange.length > 0 {
        let found = string.range(of: query, options: newsSearchMatchOptions, range: searchRange)
        guard found.location != NSNotFound, found.length > 0 else { break }
        matches.append(found)
        let next = found.location + found.length
        searchRange = NSRange(location: next, length: string.length - next)
    }
    return matches
}

package struct NewsCompactText: Equatable {
    package let text: String
    package let entities: [MessageTextEntity]
    package let matches: [NSRange]

    package static let empty = NewsCompactText(text: "", entities: [], matches: [])

    package var length: Int { (text as NSString).length }

    package var spoken: String {
        let spoilers = entities.compactMap { entity -> Range<Int>? in
            if case .Spoiler = entity.type { return entity.range }
            return nil
        }
        let emoji = entities.compactMap { entity -> Range<Int>? in
            guard case .CustomEmoji = entity.type, !spoilers.contains(where: { $0.overlaps(entity.range) }) else { return nil }
            return entity.range
        }
        guard !emoji.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let result = NSMutableString(string: text)
        for range in emoji.sorted(by: { $0.lowerBound > $1.lowerBound }) where range.upperBound <= result.length {
            result.replaceCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: "")
        }
        var spoken = result as String
        spoken = spoken.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
        spoken = spoken.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        return spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private func newsShift(_ range: Range<Int>, replacing replaced: Range<Int>, delta: Int) -> Range<Int>? {
    if range.lowerBound >= replaced.upperBound { return (range.lowerBound + delta) ..< (range.upperBound + delta) }
    if range.upperBound <= replaced.lowerBound { return range }
    if range.lowerBound <= replaced.lowerBound, range.upperBound >= replaced.upperBound {
        let upper = range.upperBound + delta
        return upper > range.lowerBound ? range.lowerBound ..< upper : nil
    }
    return nil
}

package func newsCompactText(_ post: NewsPost, serviceText: (Message) -> String, dateText: (MessageTextEntityType.DateTimeFormat, Int32) -> String) -> NewsCompactText {
    let message = newsTranslatedMessage(post.message, to: post.translateTo)
    guard !message.text.isEmpty else {
        if !NewsPostFile.items(post).isEmpty {
            return .empty
        }
        return NewsCompactText(text: serviceText(message).replacingOccurrences(of: "\n", with: " "), entities: [], matches: [])
    }
    let query = post.searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fullText = message.text.replacingOccurrences(of: "\n", with: " ")
    let snippetStart = query.isEmpty ? 0 : newsSearchSnippetStart(fullText, query: query)
    let ellipsis = "…"
    let shift = snippetStart > 0 ? (ellipsis as NSString).length - snippetStart : 0
    let cut = newsCompactCut(snippetStart > 0 ? ellipsis + (fullText as NSString).substring(from: snippetStart) : fullText)
    let firstKept = snippetStart > 0 ? (ellipsis as NSString).length : 0

    var entities: [MessageTextEntity] = []
    for attribute in message.attributes {
        if let attribute = attribute as? TextEntitiesMessageAttribute {
            entities = attribute.entities.compactMap { entity -> MessageTextEntity? in
                switch entity.type {
                case .Spoiler, .CustomEmoji, .FormattedDate, .Strikethrough, .Underline:
                    break
                default:
                    return nil
                }
                var lower = entity.range.lowerBound + shift
                let upper = entity.range.upperBound + shift
                guard upper > firstKept, upper <= cut.length else { return nil }
                if lower < firstKept {
                    switch entity.type {
                    case .CustomEmoji, .FormattedDate:
                        return nil
                    default:
                        lower = firstKept
                    }
                }
                return MessageTextEntity(range: lower ..< upper, type: entity.type)
            }
        }
    }

    let text = NSMutableString(string: cut.text)
    let relativeDates = entities.compactMap { entity -> (range: Range<Int>, text: String)? in
        guard case let .FormattedDate(format, date) = entity.type, case .relative = format else { return nil }
        return (entity.range, dateText(format ?? .full(timeFormat: .long, dateFormat: .long, dayOfWeek: false), date))
    }
    for date in relativeDates.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) where date.range.upperBound <= text.length {
        text.replaceCharacters(in: NSRange(location: date.range.lowerBound, length: date.range.count), with: date.text)
        let delta = (date.text as NSString).length - date.range.count
        entities = entities.compactMap { entity in
            newsShift(entity.range, replacing: date.range, delta: delta).map { MessageTextEntity(range: $0, type: entity.type) }
        }
    }
    let final = text as String
    return NewsCompactText(text: final, entities: entities, matches: query.isEmpty ? [] : newsSearchMatches(final, query: query))
}
