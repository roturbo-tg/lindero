import Combine
import SwiftUI
import WebKit

struct Notice: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var file: URL?
}

/// The sheet on screen, if any.
enum Editor: Identifiable {
    case group(TabGroup)
    case workspace(Workspace)
    case newWorkspace
    case settings

    var id: String {
        switch self {
        case .group(let group): return group.id.uuidString
        case .workspace(let workspace): return workspace.id.uuidString
        case .newWorkspace: return "new"
        case .settings: return "settings"
        }
    }
}

/// The list open under the top bar's buttons.
enum Panel { case extensions, favorites, history, downloads }

/// The one object the interface talks to: saved state plus the pages that are loaded right now.
@MainActor
final class BrowserStore: ObservableObject {
    @Published private(set) var state: BrowserState {
        didSet {
            guard state != oldValue else { return }
            scheduleSave()
            Extensions.shared.tabsChanged()
        }
    }
    @Published private(set) var loaded: [UUID: WebTab] = [:]
    @Published private(set) var notice: Notice?
    @Published var editor: Editor?
    @Published var panel: Panel?
    /// Only the page is on screen.
    @Published var isPageOnly = false
    @Published private(set) var history = Storage.loadHistory()
    /// Goes up when the address bar should take the keyboard.
    @Published private(set) var focusAddress = 0

    /// Most recently shown last. The oldest pages are put away past this many.
    private var recent: [UUID] = []
    private let maxLoaded = 10
    private var hasStarted = false
    private var saveTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var watchers = Set<AnyCancellable>()

    init() {
        state = Storage.loadState()
        Storage.removeSessions(except: Set(state.workspaces.flatMap { $0.tabs.map(\.id) }))
        Downloads.shared.announce = { [weak self] in self?.show($0) }
        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in self?.unloadOldPages(keeping: 1) }
            .store(in: &watchers)
    }

    /// Opens the first page once the interface is on screen, so a slow web engine never holds up the launch.
    func start() {
        guard loaded.isEmpty, !hasStarted else { return }
        hasStarted = true
        Extensions.shared.store = self
        Task {
            // Ad blocking has to be in place before the first page. If an extension is slow, the page doesn't wait for it.
            let loading = Task { await Extensions.shared.loadAll() }
            let limit = Task {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                Extensions.shared.log("The extensions are slow, so the first page opens without them")
                if loaded.isEmpty { showActiveTab() }
            }
            await loading.value
            limit.cancel()
            if !Extensions.shared.items.isEmpty { Extensions.shared.log("Extensions ready") }
            if loaded.isEmpty { showActiveTab() }
        }
    }

    var workspace: Workspace { state.active }
    var activeTabID: UUID { state.active.activeTabID }
    var activePage: WebTab? { loaded[activeTabID] }
    var theme: Theme { Theme(state.active) }

    // MARK: Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            Storage.save(self.state)
        }
    }

    /// When the app leaves the screen, since iPadOS may end it without warning.
    func saveEverything() {
        saveTask?.cancel()
        Storage.save(state)
        historyTask?.cancel()
        Storage.save(history)
        loaded.values.forEach { $0.saveSession() }
    }

    // MARK: Pages

    func followSystemAppearance() { loaded.values.forEach { $0.followSystemAppearance() } }

    private func showActiveTab() {
        for id in state.active.visibleTabIDs {
            if loaded[id] == nil, let text = state.active.tabs.first(where: { $0.id == id })?.url, let url = URL(string: text) {
                let page = makePage(id, for: url)
                page.restore(session: Storage.loadSession(id), url: url)
            }
            recent.removeAll { $0 == id }
            if loaded[id] != nil { recent.append(id) }
        }
        unloadOldPages(keeping: maxLoaded)
    }

    private func makePage(_ id: UUID, for url: URL) -> WebTab {
        let special = Extensions.shared.configuration(for: url)
        let page = WebTab(id: id, store: self, configuration: special, isExtensionPage: special != nil)
        loaded[id] = page
        return page
    }

    /// Both halves of a split count.
    func isVisible(_ id: UUID) -> Bool { state.active.visibleTabIDs.contains(id) }

    /// Loads an address in a tab. Web pages and extension pages need different settings, so going from one to the other makes a new page.
    func navigate(_ id: UUID, to url: URL) {
        if let old = loaded[id], old.isExtensionPage != (Extensions.shared.configuration(for: url) != nil) {
            loaded[id] = nil
            recent.removeAll { $0 == id }
            old.close()
        }
        let page = loaded[id] ?? makePage(id, for: url)
        if !recent.contains(id) { recent.append(id) }
        state.updateTab(id) { $0.url = url.absoluteString }
        page.load(url)
    }

    @discardableResult
    func openFromExtension(_ url: URL?, inWorkspace target: UUID?, activate: Bool) -> UUID {
        let w = state.workspaces.firstIndex { $0.id == target } ?? state.activeIndex
        let id = state.workspaces[w].addTab(url: url?.absoluteString, activate: activate)
        if activate { showActiveTab() }
        return id
    }

    /// Shows a tab, whichever workspace it's in.
    func reveal(_ id: UUID) {
        guard let owner = state.workspaces.first(where: { $0.index(of: id) != nil }) else { return }
        state.activeWorkspaceID = owner.id
        select(id)
    }

    private func unloadOldPages(keeping limit: Int) {
        let extra = recent.count - limit
        guard extra > 0 else { return }
        for id in recent.prefix(extra) where !isVisible(id) { unload(id) }
    }

    func unload(_ id: UUID) {
        guard let page = loaded.removeValue(forKey: id) else { return }
        page.saveSession()
        page.close()
        recent.removeAll { $0 == id }
    }

    private func discardPages() {
        let keep = Set(state.workspaces.flatMap { $0.tabs.map(\.id) })
        for id in Array(loaded.keys) where !keep.contains(id) {
            loaded.removeValue(forKey: id)?.close()
            recent.removeAll { $0 == id }
        }
        Storage.removeSessions(except: keep)
    }

    func pageChanged(_ id: UUID, url: URL?, title: String?) {
        state.updateTab(id) { tab in
            if let url {
                tab.url = url.absoluteString
                if tab.title == "New tab" { tab.title = url.host() ?? url.absoluteString }
            }
            if let title { tab.title = title }
        }
        if let title, let address = loaded[id]?.webView.url?.absoluteString {
            history.rename(url: address, title: title)
        }
    }

    // MARK: History and favorites

    func visited(_ url: URL, title: String) {
        history.add(url: url.absoluteString, title: title)
        scheduleHistorySave()
    }

    func removeVisit(_ id: UUID) { history.remove(id); scheduleHistorySave() }
    func clearHistory(since date: Date) { history.clear(since: date); scheduleHistorySave() }

    private func scheduleHistorySave() {
        historyTask?.cancel()
        historyTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let copy = self?.history else { return }
            await Task.detached(priority: .utility) { Storage.save(copy) }.value
        }
    }

    func toggleFavorite() {
        guard let tab = workspace.activeTab, let url = tab.url else { return }
        state.toggleFavorite(url: url, title: tab.title)
    }

    func removeFavorite(_ id: UUID) { state.favorites?.removeAll { $0.id == id } }

    /// From a list or another app: uses the tab on screen if it's empty, otherwise a new one.
    func open(_ url: URL) {
        panel = nil
        if workspace.activeTab?.url != nil { state.active.addTab() }
        go(url.absoluteString)
    }

    func zoom(for host: String?) -> Double { host.flatMap { state.zoom?[$0] } ?? 1 }

    func setZoom(_ value: Double, for host: String?) {
        guard let host else { return }
        var all = state.zoom ?? [:]
        all[host] = value == 1 ? nil : value
        state.zoom = all
        for page in loaded.values where page.webView.url?.host() == host { page.applyZoom() }
    }

    func perform(_ item: BarItem) {
        func toggle(_ new: Panel) { panel = panel == new ? nil : new }
        switch item {
        case .extensions: toggle(.extensions)
        case .split: toggleSplit()
        case .favorites: toggle(.favorites)
        case .history: toggle(.history)
        case .downloads: toggle(.downloads)
        case .share: break
        case .find: activePage?.find()
        case .newTab: newTab()
        case .reopenTab: reopenClosedTab()
        case .zoomIn: activePage?.changeZoom(1)
        case .zoomOut: activePage?.changeZoom(-1)
        case .mobileSite: activePage?.toggleMobileSite()
        case .print: activePage?.printPage()
        case .pageOnly:
            panel = nil
            isPageOnly = true
        }
    }

    /// From the address bar.
    func go(_ text: String) {
        guard let url = AddressParser.url(for: text, engine: state.searchEngine) else { return }
        navigate(activeTabID, to: url)
        showActiveTab()
    }

    func openLink(_ url: URL, from id: UUID, activate: Bool) {
        guard let w = state.workspaces.firstIndex(where: { $0.index(of: id) != nil }) else { return }
        state.workspaces[w].addTab(url: url.absoluteString, after: id, activate: activate)
        if activate { showActiveTab() } else { show(Notice(text: "Opened in a new tab")) }
    }

    func openPopup(from id: UUID, configuration: WKWebViewConfiguration, url: URL?) -> WKWebView? {
        guard let w = state.workspaces.firstIndex(where: { $0.index(of: id) != nil }) else { return nil }
        let isFront = id == activeTabID
        let new = state.workspaces[w].addTab(url: url?.absoluteString ?? "about:blank", after: id, activate: isFront)
        let page = WebTab(id: new, store: self, configuration: configuration)
        loaded[new] = page
        recent.append(new)
        if isFront { showActiveTab() }
        return page.webView
    }

    func focusAddressBar() { focusAddress += 1 }

    // MARK: Tabs

    func select(_ id: UUID) {
        state.active.activeTabID = id
        showActiveTab()
    }

    func newTab(inGroup groupID: UUID? = nil) {
        state.active.addTab(inGroup: groupID)
        showActiveTab()
        focusAddress += 1
    }

    // MARK: Split screen

    /// Ends the split on screen, or puts a new tab beside the current one.
    func toggleSplit() {
        if state.active.visibleTabIDs.count > 1 {
            state.active.split = nil
        } else {
            let left = activeTabID
            let right = state.active.addTab(url: nil, after: left, activate: true)
            state.active.openSplit(left, right)
            focusAddress += 1
        }
        showActiveTab()
    }

    func splitWith(_ id: UUID) {
        state.active.openSplit(activeTabID, id)
        showActiveTab()
    }

    func setSplitShare(_ share: Double) { state.active.splitShare = min(max(share, 0.2), 0.8) }

    func duplicate(_ id: UUID) {
        guard let tab = state.active.tabs.first(where: { $0.id == id }) else { return }
        let new = state.active.addTab(url: tab.url, after: id, activate: true)
        state.updateTab(new) { $0.title = tab.title }
        showActiveTab()
    }

    func closeTab(_ id: UUID) {
        guard let owner = state.workspaces.first(where: { $0.index(of: id) != nil }) else { return }
        closeTabs([id], in: owner.id)
    }

    func closeTabs(_ ids: Set<UUID>, in workspaceID: UUID? = nil) {
        state.closeTabs(ids, in: workspaceID ?? state.activeWorkspaceID)
        discardPages()
        showActiveTab()
    }

    func closeOtherTabs(than id: UUID) { closeTabs(Set(workspace.tabs.map(\.id)).subtracting([id])) }

    func reopenClosedTab() {
        state.reopenLastClosed()
        showActiveTab()
    }

    func selectNeighbour(_ step: Int) {
        let tabs = workspace.tabs
        guard let at = workspace.index(of: activeTabID) else { return }
        select(tabs[(at + step + tabs.count) % tabs.count].id)
    }

    func move(_ id: UUID, onto target: UUID) { state.active.moveTab(id, onto: target) }
    func move(_ id: UUID, toGroup group: UUID?) { state.active.moveTab(id, toGroup: group) }

    func move(_ id: UUID, toWorkspace target: UUID) {
        state.moveTab(id, toWorkspace: target)
        showActiveTab()
    }

    // MARK: Groups

    /// Makes the group, then opens its editor so it can be named.
    func makeGroup(with id: UUID) {
        let used = Set(workspace.groups.map(\.color))
        let color = GroupColor.allCases.first { $0 != .grey && !used.contains($0) } ?? .blue
        guard let new = state.active.makeGroup(with: id, name: "New group", color: color) else { return }
        editGroup(new)
    }

    func editGroup(_ id: UUID) {
        if let group = workspace.groups.first(where: { $0.id == id }) { editor = .group(group) }
    }

    func toggleGroup(_ id: UUID) { state.active.updateGroup(id) { $0.isOpen.toggle() } }
    func updateGroup(_ id: UUID, name: String, color: GroupColor) {
        state.active.updateGroup(id) { $0.name = name; $0.color = color }
    }
    func ungroup(_ id: UUID) { state.active.ungroup(id) }
    func closeGroup(_ id: UUID) { closeTabs(Set(workspace.tabs.filter { $0.groupID == id }.map(\.id))) }

    // MARK: Workspaces

    func selectWorkspace(_ id: UUID) {
        state.activeWorkspaceID = id
        showActiveTab()
    }

    func addWorkspace(_ new: Workspace) {
        state.workspaces.append(new)
        selectWorkspace(new.id)
    }

    func updateWorkspace(_ id: UUID, _ change: (inout Workspace) -> Void) {
        guard let i = state.workspaces.firstIndex(where: { $0.id == id }) else { return }
        change(&state.workspaces[i])
    }

    func deleteWorkspace(_ id: UUID) {
        state.deleteWorkspace(id)
        discardPages()
        showActiveTab()
    }

    // MARK: Settings

    func setBar(_ items: [BarItem]) { state.bar = items }
    func setTabListPinned(_ pinned: Bool) { state.isTabListPinned = pinned }
    func setStatusBarHidden(_ hidden: Bool) { state.hidesStatusBar = hidden }
    func setSearchEngine(_ engine: SearchEngine) { state.searchEngine = engine }

    func makeBackup() {
        if let file = Storage.writeBackup(state) {
            show(Notice(text: "Saved \(file.lastPathComponent)", file: file))
        } else {
            show(Notice(text: "Couldn't save the backup"))
        }
    }

    /// Replaces everything with a backup.
    func restore(_ backup: BrowserState) {
        Storage.keepCopyBeforeRestore(state)
        for page in loaded.values { page.close() }
        loaded = [:]
        recent = []
        state = backup
        showActiveTab()
        show(Notice(text: "Workspaces restored"))
    }

    /// Adds what the Edge extension saved.
    func add(_ export: EdgeExport) {
        Storage.keepCopyBeforeRestore(state)
        let added = state.add(export)
        discardPages()
        showActiveTab()
        show(Notice(text: added.tabs == 0 ? "There were no web pages in that file" : "Added \(added.tabs) tabs in \(added.workspaces) workspaces"))
    }

    func clearWebsiteData() {
        Task {
            await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            Favicons.shared.clear()
            show(Notice(text: "Website data cleared"))
        }
    }

    func show(_ new: Notice) {
        notice = new
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(new.file == nil ? 3 : 8))
            if self?.notice?.id == new.id { self?.notice = nil }
        }
    }
}
