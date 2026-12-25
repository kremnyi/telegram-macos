import Colors
import ChatCore
import ChatHistoryModel
import TelegramCore
import Postbox
import TelegramTheme

extension ChatMediaVoiceLayoutParameters.TranscribeData {
    static func localState(_ message: Message, entry: ChatHistoryEntry) -> (state: ChatMediaVoiceLayoutParameters.TranscribeState, transcript: LocalVoiceTranscript?, pending: Bool) {
        switch entry.additionalData.localVoiceTranscription {
        case let .loading(resourceId):
            let text = LocalVoiceTranscript.finishedCloud(in: message, resourceId: resourceId)
            return (.state(text == nil ? .loading : .revealed(true)), text, true)
        case let .running(current):
            return (.state(.revealed(true)), current, true)
        case let .revealed(current), let .preview(current):
            return (.state(.revealed(true)), current, false)
        case let .collapsed(current):
            let match = entry.additionalData.highlightFoundText != nil
            return (.state(match ? .revealed(true) : .collapsed(true)), match ? current : nil, false)
        case .failed:
            return (.state(.revealed(false)), nil, false)
        case nil:
            guard let file = LocalVoiceTranscript.voiceFile(in: message),
                  let text = LocalVoiceTranscript.stored(in: message, resourceId: file.resource.id.stringRepresentation)
                    ?? LocalVoiceTranscript.finishedCloud(in: message, resourceId: file.resource.id.stringRepresentation) else { return (.possible, nil, false) }
            return (.state(file.isVoice ? .revealed(true) : .collapsed(true)), file.isVoice ? text : nil, false)
        }
    }

    static func local(_ message: Message, entry: ChatHistoryEntry, interaction: ChatInteraction, theme: TelegramPresentationTheme,
                      grayText: PlatformColor, incoming: Bool, bubbled: Bool) -> ChatMediaVoiceLayoutParameters.TranscribeData {
        let query = entry.additionalData.highlightFoundText?.query
        let (state, transcript, pending) = localState(message, entry: entry)
        let preview: Bool
        switch entry.additionalData.localVoiceTranscription {
        case .preview: preview = true
        case nil: preview = query == nil
        default: preview = false
        }
        let background = (incoming || !bubbled ? theme.colors.accent : theme.chat.bubble(false, true).grayText).withAlphaComponent(0.1)
        let failed: Bool
        if case .state(.revealed(false)) = state { failed = true } else { failed = false }
        let color = failed ? grayText : theme.chat.bubble(incoming, bubbled).text
        let translation = entry.additionalData.transcribeTranslate.flatMap { $0.isEmpty ? nil : $0 }
        let visible = failed ? L.chat.voiceTransribeError : transcript.map { translation ?? $0.text }
        let text = visible.map {
            ChatCompactAttachmentItem.transcript($0, color: color, message: message, interaction: interaction, presentation: theme,
                                                 incoming: incoming, bubbled: bubbled, query: query)
        }
        return .init(state: state, transcript: text, isPending: pending, isTranslateLoading: entry.additionalData.transcribeTranslateLoading,
                     fontColor: color, backgroundColor: background, timedWords: translation == nil ? transcript?.words ?? [] : [], preview: preview)
    }
}
