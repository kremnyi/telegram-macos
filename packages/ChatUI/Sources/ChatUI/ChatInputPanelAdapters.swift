import Foundation
import LoomCore
import TelegramMedia
import ChatCore
import ChatHistoryModel
import ChatInputPanel
import InputDataUI
import InputTextView
import LoomUI
import Postbox
import RichTextEditorCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private let installChatInputPanelHooksOnce: Void = {
    ChatInputPanelBundle.overrideBundle = Bundle.module
    var hooks = ChatInputPanelHooks()
    hooks.showRichTextEditor = { chatInteraction, seed, morphRegion in
        guard #available(macOS 12, *) else { return }
        showRichTextEditor(chatInteraction: chatInteraction, seed: seed, morphRegion: morphRegion)
    }
    hooks.makeRichDraftPreview = {
        if #available(macOS 12, *) { return ChatRichDraftEditorMount() }
        return ChatReadOnlyRichDraftMount()
    }
    hooks.makeDocumentPasteCoordinator = { ChatDocumentPasteCoordinator() }
    hooks.processPasteboard = { InputPasteboardParser.proccess(pasteboard: $0, chatInteraction: $1, window: $2) }
    hooks.pasteboardRichText = InputPasteboardParser.richText
    ChatInputPanelHooks.shared = hooks
}()

func installChatInputPanelHooksIfNeeded() {
    _ = installChatInputPanelHooksOnce
}

extension ChatDocumentPasteCoordinator: ChatInputDocumentPasteCoordinator {}

extension ChatInteraction: ChatVoiceTranscriptionInteraction {
    public func dictationChatLanguageSignal() -> Signal<String?, NoError> {
        if let floor = hiddenChatsFloor {
            return chatDictationLanguage(visibleHistory: hiddenChatsVisibleHistory(context: context, peerId: peerId, threadId: chatLocation.threadId, floor: floor))
        }
        return chatDictationLanguage(engine: context.engine, peerId: peerId)
    }

    public func prepareAudioFileTranscriptionClip(_ clip: Data, trimRange: Range<Double>?) -> Signal<(Data, Double), AudioFileTranscriptionError> {
        prepareAudioFileTranscription(clip, trimRange: trimRange)
    }
}

extension ChatInteraction: InputContextInteraction {
    public func launchMediaSendFlight(_ view: LoomView, _ element: Element, _ mediaId: MediaId) {
        guard let mediaSendFlight else { return }
        let rect = view.rect(of: element)
        if let flight = ChatMediaSendFlightSource(view: view, rect: rect, sourceLayer: element.renderObject as? LoomHostLayer, capture: view.snapshotPicture(in: rect)) {
            mediaSendFlight.launch(flight, mediaId: mediaId)
        }
    }
}

extension ChatControllerView {
    public func showTranscriptionAura(context: any AccountContextProtocol) -> ChatVoiceTranscriptionLoom? {
        let loom = ChatVoiceTranscriptionLoom(context: context)
        hideTranscriptionView(animated: false)
        inputView.setTranscribing(true)
        guard let loom else { return nil }
        transcriptionLoom = loom
        loom.show(in: inputView.document)
        loom.updateLayout()
        return loom
    }

    public func showDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom) -> Bool {
        if let current = dictationEnhanceLoom, current !== loom {
            current.remove(animated: false)
        }
        dictationEnhanceLoom = loom
        loom.show(in: inputView)
        inputView.dictationEnhance = loom
        loom.animateIn()
        return true
    }

    public func hideDictationEnhanceLoom(_ loom: ChatDictationEnhanceLoom, animated: Bool) {
        if dictationEnhanceLoom === loom {
            dictationEnhanceLoom = nil
        }
        guard loom.isShown else { return }
        loom.remove(animated: animated && window != nil)
    }
}
