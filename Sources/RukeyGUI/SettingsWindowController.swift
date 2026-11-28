import AppKit
import RukeyCore
import SwiftUI

/// Owns the single settings window and the tabs' models.
///
/// One `NSWindow` for the whole app lifetime: it is built on first `show()`,
/// closed windows are reused (`isReleasedWhenClosed = false`), and the window
/// hosts the tabbed SwiftUI view through `NSHostingView`.
///
/// Both tab writers use the app's one `exclude.json` path: re-read the file,
/// merge the changed field into that fresh copy, and persist the whole struct
/// with `RukeyConfig.update` — never a snapshot write — so a write from this
/// window cannot drop a field another editor (the learning controller, the
/// menu's `Убрать`) has just written. Word and bundle changes reach their live
/// engine objects only after the synchronous write succeeds; scalar settings
/// stay on the store's debounced path.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let engine: RukeyEngine
    /// The GUI's live scalar settings; the applications tab seeds its terminal
    /// checkbox from this copy.
    private let state: SettingsState
    /// The general tab's writer, owned by `AppDelegate` so the menu's
    /// launch-at-login checkbox and the tab share one registration path.
    private let store: SettingsStore
    private let onClose: (() -> Void)?

    /// Built once, on first use; `show()` reopens the same window afterwards.
    private var window: NSWindow?
    /// Retained (the view observes it) and exposed to nothing else.
    private var wordList: WordListModel?
    /// The applications tab's model, retained for the same reason.
    private var appList: AppListModel?
    /// The selected-tab model: the `Журнал…` row sets it to `.log` through
    /// `show(selecting:)`, and the `TabView` binds to it.
    private var tabs: SettingsTabModel?

    public init(
        engine: RukeyEngine,
        state: SettingsState,
        store: SettingsStore,
        onClose: (() -> Void)?
    ) {
        self.engine = engine
        self.state = state
        self.store = store
        self.onClose = onClose
        super.init()
    }

    /// Shows the window with the default (`Слова`) tab selected — the
    /// `Настройки…` row's opener; building happens on first use.
    public func show() {
        show(selecting: .words)
    }

    /// Shows the window with `tab` selected. The selection lives on the held
    /// `SettingsTabModel` (never `@State`, which the Command-Line-Tools
    /// toolchain cannot expand), so the `Журнал…` row can land on the log tab
    /// while every other opener keeps the default.
    public func show(selecting tab: SettingsTab) {
        if window == nil {
            buildWindow()
        }
        tabs?.selection = tab
        window?.makeKeyAndOrderFront(nil)
        // `windowWillClose` stops the poll; reopening an already-built window
        // on the log tab may not fire `LogTab.onAppear` again. `beginLogRefresh`
        // is idempotent, so start it explicitly.
        if tab == .log { store.beginLogRefresh() }
        // The app is an accessory (`LSUIElement`): without explicit activation
        // the window would come up behind the frontmost application.
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildWindow() {
        let wordList = WordListModel(
            filter: engine.wordFilter,
            dictionary: engine.customDictionary,
            strikeStore: engine.strikeStore,
            writer: { [weak self] words in
                self?.persistExcludedWords(words) ?? false
            },
            onPersistenceError: { [weak self] message in
                self?.store.reportPersistenceError(message)
            },
            onPersistenceSuccess: { [weak self] in
                self?.store.clearDirectWriteError()
            })
        // The model persists first; only a successful write reaches the live
        // monitor, which is what applies an exclusion without a relaunch.
        let appList = AppListModel(
            monitor: engine.secureMonitor,
            picker: AppPicker(),
            excludeTerminals: state.excludeTerminals,
            writer: { [weak self] ids in
                self?.persistExcludedBundleIDs(ids) ?? false
            },
            terminalsWriter: { [weak self] enabled in
                self?.store.excludeTerminals = enabled
            },
            onPersistenceError: { [weak self] message in
                self?.store.reportPersistenceError(message)
            })
        // The tab-selection model; `show(selecting:)` writes it before the
        // window is ordered front, and the `TabView` binds to it.
        let tabs = SettingsTabModel()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Настройки Rukey"
        // Closing must not deallocate the window: `show()` reopens this one.
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: SettingsView(store: store, words: wordList, apps: appList, tabs: tabs))
        window.delegate = self
        window.center()

        self.wordList = wordList
        self.appList = appList
        self.tabs = tabs
        self.window = window
    }

    /// Re-read, merge, write: the file may have been edited since the window's
    /// last action, so the new full word set is merged into a *fresh* copy of
    /// the config. The model publishes to the live filter only when this returns
    /// `true`.
    private func persistExcludedWords(_ words: Set<String>) -> Bool {
        store.persistExcludedWords(words)
    }

    /// The applications tab's writer, with the same re-read-merge-write
    /// contract as `persistExcludedWords`. The model publishes to the live
    /// monitor only after this returns `true`.
    private func persistExcludedBundleIDs(_ ids: Set<String>) -> Bool {
        store.persistExcludedBundleIDs(ids)
    }

    // MARK: - NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        // `LogTab.onDisappear` is not guaranteed on window close, and the poll
        // would otherwise keep reading the log once a second for the rest of
        // the session.
        store.endLogRefresh()
        onClose?()
    }
}
