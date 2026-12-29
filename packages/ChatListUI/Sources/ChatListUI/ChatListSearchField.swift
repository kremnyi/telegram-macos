import PlatformServices; import Foundation
import FoundationUtils; import TelegramTheme
import SwiftSignalKit
import ColorPalette
import LoomUI
import InputDataUI
import LoomCore
import InAppSettings

public final class ChatListSearchField {
    private static let documentID = "chatlist.search-field"
    private static let bundled: Document = (try? LoomScreenSource.bundled(id: documentID, bundle: .module).bundledDocument()) ?? Document(nodes: [Node(kind: .spacer)])

    let loom: LoomSearchField
    public private(set) lazy var searchView: LoomView = loom.makeLoomPresentation(document: Self.bundled)
    private var changes: LoomOverrideWatcher.Subscription?
    private let _searchValue = ValuePromise(SearchState(state: .None, request: nil), ignoreRepeated: true)
    private let shortcutChanges = MetaDisposable()
    private var quickSearch: String?
    private weak var handlersWindow: HandlerWindow?

    public var searchInteractions: SearchInteractions?

    public var externalScroll: ((PlatformInputEvent) -> Void)? {
        didSet { loom.onScroll = externalScroll.map { scroll in { if let event = $0.platformEvent { scroll(event) } } } }
    }

    init(frame frameRect: NSRect) {
        self.loom = LoomSearchField(frame: frameRect, style: Self.style(theme.search, imageScale: theme.scaleFactor), editorOnly: true)
        let shortcuts = Shortcuts.shared
        shortcutChanges.set((shortcuts.changes |> deliverOnMainQueue).start(next: { [weak self] _ in
            let key = shortcuts.isCustomized ? shortcuts.settings.overrides["quick_search"] : nil
            guard let self, key != quickSearch else { return }
            quickSearch = key
            refreshSearchStyle()
        }))
        loom.onWindowDeparture = { [weak self] in self?.removeHandlers() }
        loom.onState = { [weak self] state, request, animated in
            guard let self else { return }
            if state == .none { removeHandlers() }
            publish(request) { $0.stateModified($1, animated) }
        }
        loom.onText = { [weak self] text in self?.publish(text) { $0.textModified($1) } }
        loom.onResponder = { [weak self] responder in
            guard let self else { return }
            publish(loom.query) { $0.responderModified($1) }
            if responder { installHandlers() } else { removeHandlers() }
        }
    }

    private func publish(_ request: String?, _ report: (SearchInteractions, SearchState) -> Void) {
        let value = SearchState(state: state, request: request, responder: loom.isResponder)
        if let searchInteractions { report(searchInteractions, value) }
        _searchValue.set(value)
    }

    deinit {
        shortcutChanges.dispose()
        removeHandlers()
    }

    func place(_ placement: Double) {
        _ = searchView.handle("searchPlacement", [.double(placement)])
    }

    func attach(_ environment: LoomUIEnvironment) {
        let (document, origin) = environment.resolver.resolve(id: Self.documentID, bundled: Self.bundled)
        let context = LoomSkinHost.style?(Self.documentID, environment.refreshTheme(), origin) ?? environment.context
        if searchView.runtime.document == document { searchView.update(theme: context) }
        else { searchView.update(context: context, document: document) }
        changes = changes ?? environment.resolver.directory.map(LoomOverrideWatcher.shared)?.observe(id: Self.documentID, prepare: {}) { [weak self] _ in self?.attach(environment) }
    }

    public var state: SearchFieldState {
        return loom.state == .focus ? .Focus : .None
    }

    public var query: String { loom.query }

    public var isEmpty: Bool { loom.isEmpty }

    public var input: LoomFocusTarget? { loom.textInput }

    public var searchValue: Signal<SearchState, NoError> { _searchValue.get() }

    public var isLoading: Bool { get { loom.isLoading } set { loom.isLoading = newValue } }

    var embeddedInPill: Bool = false {
        didSet {
            guard oldValue != embeddedInPill else { return }
            loom.isLeftOriented = embeddedInPill
            refreshSearchStyle()
        }
    }

    func refreshSearchStyle() {
        var style = Self.style(theme.search, imageScale: theme.scaleFactor, shortcut: quickSearch)
        if embeddedInPill { style.background = PlatformColor.clear.cgColor }
        loom.style = style
    }

    public func change(state: SearchFieldState, _ animated: Bool) {
        loom.change(state: state == .Focus ? .focus : .none, animated: animated)
    }

    public func setString(_ string: String) { loom.setString(string) }

    public func cancel(_ animated: Bool) {
        loom.cancel(animated)
    }

    public func cancelSearch() { loom.cancelSearch() }

    private func installHandlers() {
        guard let window = loom.window as? HandlerWindow else { return }
        removeHandlers()
        handlersWindow = window
        window.set(.Escape, nil, with: self, priority: .modal) { [weak self] _ in
            self?.setString("")
            self?.loom.focus()
            return self == nil ? .rejected : .invoked
        }
        [.RightArrow, .LeftArrow].forEach {
            window.set($0, nil, with: self, priority: .modal) { [weak self] _ in self?.state == .Focus ? .invokeNext : .rejected }
        }
        window.set(responder: { [weak loom] in loom?.textInput }, with: self, priority: .modal, ignoreKeys: [])
    }

    private func removeHandlers() {
        handlersWindow?.removeAllHandlers(for: self)
        handlersWindow = nil
    }

    static func style(_ search: SearchTheme, imageScale: CGFloat, shortcut: String? = nil) -> LoomSearchField.Style {
        let placeholder = shortcut.map { key in
            LoomRule(document: bundled, environment: LoomStrings.shared, libraries: .standard, trust: .app).run("searchHint", [.string(search.placeholder()), .string(key)], reading: "hint")?.asString ?? search.placeholder()
        } ?? LoomKeyNames.label(L.chatList.searchPlaceholder)
        return LoomSearchField.Style(background: theme.colors.background.cgColor, searchImage: search.image(.iconSearchField, scale: imageScale), clearImage: search.image(.iconSearchClear, scale: imageScale), placeholder: placeholder, textColor: search.textColor.cgColor, placeholderColor: search.placeholderColor.cgColor, font: .normal(LoomSkinHost.chat?.fontSize.map { CGFloat($0) } ?? .text), cornerRadius: 15, imageScale: imageScale)
    }
}
