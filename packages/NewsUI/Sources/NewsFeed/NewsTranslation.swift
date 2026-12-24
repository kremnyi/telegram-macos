import Foundation
import Postbox
import TelegramCore

package struct NewsTranslationRequest {
    package let settings: EngineFeedSettings
    package let language: String
    package let items: [NewsFeedItem]

    package init(settings: EngineFeedSettings, language: String, items: [NewsFeedItem]) {
        self.settings = settings
        self.language = language
        self.items = items
    }
}

package func newsShouldTranslateForYouPost(_ settings: EngineFeedSettings, sourceLanguage: String?) -> Bool {
    guard let targetLanguage = settings.forYouTranslateToLanguage, !targetLanguage.isEmpty else { return false }
    guard let sourceLanguage, !sourceLanguage.isEmpty else { return true }
    return !newsLanguagesMatch(sourceLanguage, targetLanguage) && !settings.forYouDoNotTranslateLanguages.contains { newsLanguagesMatch(sourceLanguage, $0) }
}

private func newsLanguageKey(_ code: String) -> (base: String, script: String?) {
    let subtags = code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
    guard let base = subtags.first else { return ("", nil) }
    guard base == "zh" else { return (base, nil) }
    let rest = subtags.dropFirst()
    if rest.contains("hant") || rest.contains(where: { ["tw", "hk", "mo"].contains($0) }) { return (base, "hant") }
    if rest.contains("hans") || rest.contains(where: { ["cn", "sg"].contains($0) }) { return (base, "hans") }
    return (base, nil)
}

package func newsLanguagesMatch(_ lhs: String, _ rhs: String) -> Bool {
    let l = newsLanguageKey(lhs)
    let r = newsLanguageKey(rhs)
    guard l.base == r.base else { return false }
    guard let ls = l.script, let rs = r.script else { return true }
    return ls == rs
}

package func newsTranslatedMessage(_ message: Message, to language: String?) -> Message {
    guard let language, let translation = message.attributes.first(where: { ($0 as? TranslationMessageAttribute)?.toLang == language }) as? TranslationMessageAttribute, !translation.text.isEmpty else {
        return message
    }
    let attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [TextEntitiesMessageAttribute(entities: translation.entities)]
    return message.withUpdatedText(translation.text).withUpdatedAttributes(attributes)
}
