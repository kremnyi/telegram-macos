import InputDataUI
import Localization
import LoomCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramUtils

private let header = "Suggest.Localization.Header", other = "Suggest.Localization.Other"

func suggestedLanguage(_ entries: Signal<SuggestedLocalizationEntry?, NoError>, system: String, current: @escaping () -> String,
                       suggestion: @escaping (String) -> Signal<SuggestedLocalizationInfo, NoError>) -> Signal<SuggestedLocalizationInfo, NoError> {
    entries |> mapToSignal { entry -> Signal<SuggestedLocalizationInfo, NoError> in
        let current = current()
        guard !["en", current].contains(system), entry?.isSeen != true, entry?.languageCode != current, entry?.languageCode != "en" else { return .complete() }
        return suggestion(system)
    } |> filter { $0.availableLocalizations.count >= 2 } |> take(1)
}

func askForLanguage(_ context: any AppAccountContext, system: String, suggestion: @escaping (String) -> Signal<SuggestedLocalizationInfo, NoError>) -> Disposable {
    let entries = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.SuggestedLocalization())
    return (suggestedLanguage(entries, system: system, current: { appCurrentLanguage.languageCode }, suggestion: suggestion) |> deliverOnMainQueue).start(next: { [weak context] info in
        guard let context else { return }
        LoomScreens.present("settings.language.suggestion", context: context, state: ["data": .record([
            "code": .string(info.languageCode),
            "languages": .list(info.availableLocalizations.map { .record(["code": .string($0.languageCode), "title": .string($0.title), "localizedTitle": .string($0.localizedTitle)]) }),
            "header": .string(info.localizedKey(header)), "englishHeader": .string(NativeLocalization(header)),
            "other": .string(info.localizedKey(other)), "englishOther": .string(NativeLocalization(other)),
        ])])
    })
}

public func askForLanguage(_ context: any AppAccountContext) -> Disposable {
    let localization = context.engine.localization
    return askForLanguage(context, system: SystemLanguage.current.code) { localization.suggestedLocalizationInfo(languageCode: $0, extractKeys: [header, other]) }
}
