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
    case sync
    case favorites
    case screenshot(UIImage)

    var id: String {
        switch self {
        case .group(let group): return group.id.uuidString
        case .workspace(let workspace): return workspace.id.uuidString
        case .newWorkspace: return "new"
        case .settings: return "settings"
        case .sync: return "sync"
        case .favorites: return "favorites"
        case .screenshot: return "screenshot"
        }
    }
}

/// The list open under the top bar's buttons.
enum Panel { case extensions, tabSearch, favorites, history, downloads }

/// The one object the interface talks to: saved state plus the pages that are loaded right now.
@MainActor
final class BrowserStore: ObservableObject {
    @Published private(set) var state: BrowserState {
        didSet {
            guard state != oldValue else { return }
            scheduleSave()
            Extensions.shared.tabsChanged()
            if state.workspaces != oldValue.workspaces { Sync.shared.changed() }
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
    /// Goes up when the address bar should give the keyboard back.
    @Published private(set) var blurAddress = 0
    /// The panel under the lock is open.
    @Published var showsSite = false
    /// What is in the address bar while it's being edited.
    @Published var typed: String?
    /// Words from the search engine for what was typed.
    @Published private(set) var searchWords: [String] = []
    /// Tabs ticked in the strip. nil when not choosing several.
    @Published var picked: Set<UUID>?
    /// What is being dragged in the strip: a tab's ID, or "group " and a group's ID.
    @Published private(set) var dragged: String?
    /// The address bar has the keyboard.
    @Published var isEditingAddress = false
    /// The width while its edge is being dragged.
    @Published var liveStripWidth: CGFloat?
    /// The page was scrolled down, and the address bar made room.
    @Published private(set) var isBarAway = false

    /// Most recently shown last. The oldest pages are put away past this many.
    private var recent: [UUID] = []
    private let maxLoaded = 10
    private var hasStarted = false
    private var saveTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var wordsTask: Task<Void, Never>?
    private var dragTask: Task<Void, Never>?
    /// Cookies and site data of each private workspace. They only exist in memory.
    private var privateData: [UUID: WKWebsiteDataStore] = [:]
    /// Where to go back to when the last private tab is closed.
    private var beforePrivate: UUID?
    private var watchers = Set<AnyCancellable>()

    init() {
        state = Storage.loadState()
        Storage.removeSessions(except: keptTabs)
        Storage.keepDailyCopy(state)
        Downloads.shared.announce = { [weak self] in self?.show($0) }
        Downloads.shared.settings = { [weak self] in self?.state ?? BrowserState() }
        Downloads.shared.finished = { [weak self] in
            if self?.state.showsDownloadsWhenDone == true { self?.panel = .downloads }
        }
        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in self?.unloadOldPages(keeping: 1) }
            .store(in: &watchers)
    }

    /// Opens the first page once the interface is on screen, so a slow web engine never holds up the launch.
    func start() {
        guard loaded.isEmpty, !hasStarted else { return }
        hasStarted = true
        Extensions.shared.store = self
        Sync.shared.store = self
        Sync.shared.wake()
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
        Storage.keepDailyCopy(state)
        historyTask?.cancel()
        Storage.save(history)
        for (id, page) in loaded where !isPrivate(id) { page.saveSession() }
    }

    /// Open tabs, and closed ones that can still be brought back with their history.
    private var keptTabs: Set<UUID> { Set(state.workspaces.flatMap { $0.tabs.map(\.id) } + state.recentlyClosed.flatMap(\.tabIDs)) }

    private func owner(of id: UUID) -> Workspace? { state.workspaces.first { $0.index(of: id) != nil } }
    func isPrivate(_ id: UUID) -> Bool { owner(of: id)?.hidden == true }
    func tab(_ id: UUID) -> BrowserTab? { owner(of: id)?.tabs.first { $0.id == id } }

    // MARK: Pages

    func followSystemAppearance() { loaded.values.forEach { $0.followSystemAppearance() } }

    private func showActiveTab() {
        isBarAway = false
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
        let page = WebTab(id: id, store: self, configuration: special ?? WebTab.makeConfiguration(data: dataStore(for: id)),
                          isExtensionPage: special != nil)
        loaded[id] = page
        page.setMuted(tab(id)?.isMuted == true)
        return page
    }

    private func dataStore(for id: UUID) -> WKWebsiteDataStore {
        guard let workspace = owner(of: id), workspace.hidden else { return .default() }
        if let known = privateData[workspace.id] { return known }
        let new = WKWebsiteDataStore.nonPersistent()
        privateData[workspace.id] = new
        return new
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
        guard let owner = owner(of: id) else { return }
        state.activeWorkspaceID = owner.id
        state.active.updateGroup(tab(id)?.groupID ?? id) { $0.isOpen = true }
        select(id)
    }

    private func unloadOldPages(keeping limit: Int) {
        let extra = recent.count - limit
        guard extra > 0 else { return }
        for id in recent.prefix(extra) where !isVisible(id) { unload(id) }
    }

    func unload(_ id: UUID) {
        guard let page = loaded.removeValue(forKey: id) else { return }
        if !isPrivate(id) { page.saveSession() }
        page.close()
        recent.removeAll { $0 == id }
    }

    private func discardPages() {
        let keep = Set(state.workspaces.flatMap { $0.tabs.map(\.id) })
        for id in Array(loaded.keys) where !keep.contains(id) {
            guard let page = loaded.removeValue(forKey: id) else { continue }
            // For when it's reopened.
            if state.recentlyClosed.contains(where: { $0.tabIDs.contains(id) }) { page.saveSession() }
            page.close()
            recent.removeAll { $0 == id }
        }
        Storage.removeSessions(except: keptTabs)
        let workspaces = Set(state.workspaces.map(\.id))
        privateData = privateData.filter { workspaces.contains($0.key) }
    }

    func pageChanged(_ id: UUID, url: URL?, title: String?) {
        if let url { Sync.shared.pageMoved(id, from: tab(id)?.url, to: url.absoluteString, byItself: loaded[id]?.isLanding == true) }
        state.updateTab(id) { tab in
            if let url {
                tab.url = url.absoluteString
                if tab.title == "New tab" { tab.title = url.host() ?? url.absoluteString }
            }
            if let title { tab.title = title }
        }
        if let title, !isPrivate(id), let address = loaded[id]?.webView.url?.absoluteString {
            history.rename(url: address, title: title)
        }
    }

    // MARK: History and favorites

    func visited(_ url: URL, title: String, in id: UUID) {
        guard !isPrivate(id) else { return }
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
    func removeFolder(_ id: UUID) { state.removeFolder(id) }
    func addFolder(_ name: String, in parent: UUID?) { state.addFolder(name, in: parent) }
    func orderFavorites(in folder: UUID?, _ ids: [UUID]) { state.orderFavorites(in: folder, ids) }

    func updateFavorite(_ id: UUID, _ change: (inout Favorite) -> Void) {
        guard let i = state.favorites?.firstIndex(where: { $0.id == id }) else { return }
        change(&state.favorites![i])
    }

    func updateFolder(_ id: UUID, _ change: (inout FavoriteFolder) -> Void) {
        guard let i = state.favoriteFolders?.firstIndex(where: { $0.id == id }) else { return }
        change(&state.favoriteFolders![i])
    }

    /// From a list or another app: uses the tab on screen if it's empty, otherwise a new one.
    func open(_ url: URL) {
        panel = nil
        if workspace.activeTab?.url != nil, state.workspaceWanted(for: url) == nil { state.active.addTab() }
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
        case .tabSearch: toggle(.tabSearch)
        case .closeTab: closeUnlessPinned(activeTabID)
        case .privateTab: newPrivateTab()
        case .screenshot: takeScreenshot()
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
        typed = nil
        guard let url = AddressParser.url(for: text, engine: state.searchEngine) else { return }
        if openWhereItBelongs(url) { return }
        navigate(activeTabID, to: url)
        showActiveTab()
    }

    /// Sites can have a workspace of their own. false if this one doesn't, or if it's already there.
    private func openWhereItBelongs(_ url: URL, activate: Bool = true) -> Bool {
        guard let wanted = state.workspaceWanted(for: url), let w = state.workspaces.firstIndex(where: { $0.id == wanted }) else { return false }
        let left = activeTabID, wasEmpty = workspace.activeTab?.url == nil
        let id: UUID
        if let empty = state.workspaces[w].activeTab, empty.url == nil { id = empty.id } else { id = state.workspaces[w].addTab(url: url.absoluteString, activate: activate) }
        state.updateTab(id) { $0.url = url.absoluteString }
        if activate {
            // An empty tab that was only opened to type the address isn't needed any more.
            if wasEmpty, workspace.tabs.count > 1 { state.closeTabs([left], in: state.activeWorkspaceID) }
            state.activeWorkspaceID = wanted
            navigate(id, to: url)
        }
        discardPages()
        showActiveTab()
        show(Notice(text: "Opened in \(state.workspaces[w].name)"))
        return true
    }

    func openLink(_ url: URL, from id: UUID, activate: Bool) {
        guard let w = state.workspaces.firstIndex(where: { $0.index(of: id) != nil }) else { return }
        if w == state.activeIndex, openWhereItBelongs(url, activate: activate) { return }
        state.workspaces[w].addTab(url: url.absoluteString, after: id, activate: activate)
        if activate { showActiveTab() } else { show(Notice(text: "Opened in a new tab")) }
    }

    /// In the other half of the split, or in a new one.
    func openBeside(_ url: URL, from id: UUID) {
        guard state.active.index(of: id) != nil else { return openLink(url, from: id, activate: true) }
        if let other = workspace.pair(of: id)?.partner(of: id) {
            navigate(other, to: url)
        } else {
            let new = state.active.addTab(url: url.absoluteString, after: id, activate: false)
            state.active.openSplit(id, new, isNew: true)
        }
        showActiveTab()
    }

    /// Where a link tapped in this tab should go instead, if its split sends links to the other half.
    func halfForLinks(from id: UUID) -> UUID? {
        guard let pair = workspace.pair(of: id), pair.sendsLinks == true, pair.first == id else { return nil }
        return pair.second
    }

    // MARK: Suggestions

    var suggestsWords: Bool { state.asksForSuggestions != false && !workspace.hidden }

    /// Called while typing in the address bar. nil when it's done.
    func addressTyped(_ text: String?) {
        typed = text
        wordsTask?.cancel()
        let text = text?.trimmingCharacters(in: .whitespaces) ?? ""
        // Addresses stay on the iPad.
        guard suggestsWords, !text.isEmpty, !text.contains("://"), let url = Suggestions.address(for: text, engine: state.searchEngine) else {
            searchWords = []
            return
        }
        wordsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let (data, _) = try? await Self.quiet.data(from: url), !Task.isCancelled else { return }
            self?.searchWords = Array(Suggestions.words(in: data).filter { $0.lowercased() != text.lowercased() }.prefix(5))
        }
    }

    /// Sends and keeps no cookies.
    private static let quiet: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.timeoutIntervalForRequest = 5
        return URLSession(configuration: settings)
    }()

    func stopTyping() {
        addressTyped(nil)
        blurAddress += 1
    }

    func choose(_ suggestion: Suggestion) {
        stopTyping()
        if case .tab(let id, _) = suggestion.kind {
            let left = activeTabID, old = state.activeWorkspaceID
            let wasEmpty = workspace.activeTab?.url == nil && workspace.pair(of: left) == nil && workspace.tabs.count > 1
            reveal(id)
            if wasEmpty { closeTabs([left], in: old) }
        } else {
            go(suggestion.text)
        }
    }

    func openPopup(from id: UUID, configuration: WKWebViewConfiguration, url: URL?) -> WKWebView? {
        guard let w = state.workspaces.firstIndex(where: { $0.index(of: id) != nil }) else { return nil }
        let isFront = isVisible(id)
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

    /// Ends the split on screen, or opens an empty half that asks which tab to show.
    func toggleSplit() {
        if let pair = workspace.pair(of: activeTabID) {
            endSplit(pair.first)
        } else {
            let left = activeTabID
            let right = state.active.addTab(url: nil, after: left, activate: true)
            state.active.openSplit(left, right, isNew: true)
            showActiveTab()
        }
    }

    /// Both stay as normal tabs, except a half that was still empty.
    func endSplit(_ id: UUID) {
        guard let pair = workspace.pair(of: id) else { return }
        let empty = pair.ids.filter { tab($0)?.url == nil }
        if empty.count == 1 { closeTabs(Set(empty)) } else { state.active.separate(id) }
        showActiveTab()
    }

    /// The X on one half. Unless chosen otherwise, a tab that was open before the split only leaves the screen.
    func closeHalf(_ id: UUID) {
        if state.closesHalves == true || workspace.closesWithHalf(id) { return closeTab(id) }
        state.active.leaveSplit(id)
        showActiveTab()
    }

    func splitWith(_ id: UUID, onLeft: Bool = false) {
        guard id != activeTabID, workspace.pair(of: id)?.partner(of: id) != activeTabID else { return }
        if onLeft { state.active.openSplit(id, activeTabID, guest: id) } else { state.active.openSplit(activeTabID, id, guest: id) }
        state.active.activeTabID = id
        showActiveTab()
    }

    func fillHalf(_ empty: UUID, with id: UUID) {
        state.active.fillHalf(empty, with: id)
        discardPages()
        showActiveTab()
    }

    func updateSplit(_ id: UUID, _ change: (inout TabPair) -> Void) { state.active.updatePair(of: id, change) }

    func swapHalves(_ id: UUID) {
        updateSplit(id) { pair in
            (pair.first, pair.second) = (pair.second, pair.first)
            pair.share = pair.share.map { 1 - $0 }
        }
    }

    // MARK: Dragging

    func dragBegan(_ text: String) {
        dragged = text
        // iPadOS doesn't say when a drag is given up. Nothing shows because of this alone, so it can stay for a while.
        dragTask?.cancel()
        dragTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(40))
            if !Task.isCancelled { self?.dragged = nil }
        }
    }

    func dragEnded() {
        dragTask?.cancel()
        dragged = nil
    }

    var draggedTab: UUID? { dragged.flatMap(UUID.init(uuidString:)) }

    func duplicate(_ id: UUID) {
        guard let tab = state.active.tabs.first(where: { $0.id == id }) else { return }
        let new = state.active.addTab(url: tab.url, after: id, activate: true)
        state.updateTab(new) { $0.title = tab.title; $0.customTitle = tab.customTitle }
        showActiveTab()
    }

    func closeTab(_ id: UUID) {
        guard let owner = state.workspaces.first(where: { $0.index(of: id) != nil }) else { return }
        closeTabs([id], in: owner.id)
    }

    func closeTabs(_ ids: Set<UUID>, in workspaceID: UUID? = nil) {
        guard !ids.isEmpty else { return }
        state.closeTabs(ids, in: workspaceID ?? state.activeWorkspaceID)
        closeEmptyPrivate()
        showActiveTab()
    }

    /// For buttons and shortcuts that are easy to hit by mistake. Pinned tabs only close from their menu.
    func closeUnlessPinned(_ id: UUID) {
        if tab(id)?.pinned != true { closeTab(id) }
    }

    /// Pinned tabs stay, and so does the tab it shares the screen with.
    func closeOtherTabs(than id: UUID) {
        closeTabs(Set(workspace.tabs.filter { !$0.pinned }.map(\.id)).subtracting(workspace.pair(of: id)?.ids ?? [id]))
    }

    func closeDuplicates() {
        let extra = workspace.duplicates
        closeTabs(extra)
        show(Notice(text: extra.isEmpty ? "No duplicate tabs here" : extra.count == 1 ? "Closed 1 duplicate tab" : "Closed \(extra.count) duplicate tabs"))
    }

    func setPinned(_ id: UUID, _ on: Bool) { state.active.setPinned(id, on) }

    func rename(_ id: UUID) {
        Task {
            guard let tab = tab(id), let name = await Dialogs.ask(title: "Rename tab", message: "Leave it empty to use the page's own title.",
                                                                  text: tab.customTitle ?? tab.title) else { return }
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            state.updateTab(id) { $0.customTitle = trimmed.isEmpty || trimmed == $0.title ? nil : trimmed }
        }
    }

    func toggleMute(_ id: UUID) {
        state.updateTab(id) { $0.isMuted = $0.isMuted == true ? nil : true }
        loaded[id]?.setMuted(tab(id)?.isMuted == true)
    }

    // MARK: Several tabs at once

    func startPicking(with id: UUID) {
        picked = []
        togglePicked(id)
    }

    func togglePicked(_ id: UUID) {
        guard var all = picked else { return }
        let ids = workspace.pair(of: id)?.ids ?? [id]
        if all.contains(id) { all.subtract(ids) } else { all.formUnion(ids) }
        picked = all
    }

    func closePicked() {
        guard let ids = picked else { return }
        picked = nil
        closeTabs(ids)
    }

    func groupPicked() {
        guard let ids = picked, !ids.isEmpty else { return }
        picked = nil
        makeGroup(with: ids)
    }

    func movePicked(toGroup group: UUID?) {
        guard let ids = picked else { return }
        picked = nil
        state.active.moveTabs(ids, toGroup: group)
    }

    func movePicked(toWorkspace target: UUID) {
        guard let ids = picked else { return }
        picked = nil
        move(ids, toWorkspace: target)
    }

    // MARK: Private tabs

    /// Private tabs have a workspace of their own, which goes away with its last tab.
    func newPrivateTab(_ url: URL? = nil) {
        panel = nil
        if !workspace.hidden { beforePrivate = state.activeWorkspaceID }
        if let found = state.workspaces.first(where: \.hidden) {
            state.activeWorkspaceID = found.id
            if workspace.activeTab?.url != nil { state.active.addTab() }
        } else {
            var new = Workspace(name: "Private", color: .purple, icon: "eyeglasses")
            new.isPrivate = true
            state.workspaces.append(new)
            state.activeWorkspaceID = new.id
        }
        if let url { navigate(activeTabID, to: url) } else { focusAddress += 1 }
        showActiveTab()
    }

    // MARK: Screenshots

    func takeScreenshot() {
        guard let page = activePage else { return }
        page.webView.takeSnapshot(with: nil) { [weak self] image, _ in
            if let image { self?.editor = .screenshot(image) } else { self?.show(Notice(text: "Couldn't take a screenshot of this page")) }
        }
    }

    func saveWholePage(asPicture: Bool) {
        guard let page = activePage else { return }
        show(Notice(text: "Saving the whole page…"))
        Task {
            guard let pdf: Data = try? await page.webView.pdf() else { return show(Notice(text: "Couldn't save this page")) }
            let data: Data? = asPicture ? await Task.detached { Screenshots.picture(of: pdf) }.value : pdf
            guard let data else { return show(Notice(text: "This page is too long for a picture. Try PDF instead.")) }
            saveFile(data, name: page.webView.title ?? "", ending: asPicture ? "png" : "pdf")
        }
    }

    func saveFile(_ data: Data, name: String, ending: String) {
        do {
            let file = try Downloads.shared.add(data, name: name.isEmpty ? "Page" : name, ending: ending)
            show(Notice(text: "Saved \(file.lastPathComponent)", file: file))
        } catch {
            show(Notice(text: "Couldn't save it: \(error.localizedDescription)"))
        }
    }


    func reopenClosedTab() {
        state.reopenLastClosed()
        showActiveTab()
    }

    func reopenClosed(at i: Int) {
        panel = nil
        state.reopenClosed(at: i)
        showActiveTab()
    }

    /// The next row in the strip, so a split counts once.
    func selectNeighbour(_ step: Int) {
        let rows = workspace.pinnedItems.map(\.tabs) + workspace.sections.flatMap { section -> [[BrowserTab]] in
            switch section {
            case .item(let item): return [item.tabs]
            case .group(_, let items): return items.map(\.tabs)
            }
        }
        guard let at = rows.firstIndex(where: { row in row.contains { $0.id == activeTabID } }) else { return }
        select(rows[(at + step + rows.count) % rows.count][0].id)
    }

    /// Dropped above or below a tab.
    func drop(beside target: UUID, below: Bool) {
        guard let text = dragged else { return }
        dragEnded()
        if let group = Self.groupID(in: text) { state.active.moveGroup(group, beside: target, below: below) }
        else if let id = UUID(uuidString: text) { state.active.moveTab(id, beside: target, below: below) }
    }

    /// Dropped on a group's label: into the group, or above it and outside any group.
    func drop(onGroup target: UUID, above: Bool) {
        guard let text = dragged else { return }
        dragEnded()
        if let group = Self.groupID(in: text) { if group != target { state.active.moveGroup(group, beside: target, below: !above) } }
        else if let id = UUID(uuidString: text) {
            if above { state.active.moveTab(id, above: target) } else { state.active.moveTab(id, toGroup: target) }
        }
    }

    /// Dropped in the empty space under the last tab: outside any group.
    func dropAtEnd() {
        guard let text = dragged else { return }
        dragEnded()
        if let group = Self.groupID(in: text) { state.active.moveGroup(group, beside: nil, below: true) }
        else if let id = UUID(uuidString: text) { state.active.moveTab(id, above: nil) }
    }

    static func dragText(group id: UUID) -> String { "group " + id.uuidString }
    private static func groupID(in text: String) -> UUID? { text.hasPrefix("group ") ? UUID(uuidString: String(text.dropFirst(6))) : nil }

    func move(_ id: UUID, toGroup group: UUID?) { state.active.moveTab(id, toGroup: group) }

    func move(_ ids: Set<UUID>, toWorkspace target: UUID) {
        let moving = ids.union(workspace.tabs.filter { tab in ids.contains { workspace.pair(of: $0)?.partner(of: $0) == tab.id } }.map(\.id))
        // Logins differ between private and normal workspaces, so those pages have to load again.
        if workspace.hidden != (state.workspaces.first { $0.id == target }?.hidden ?? false) {
            for id in moving { loaded.removeValue(forKey: id)?.close() }
            recent.removeAll(where: moving.contains)
        }
        state.moveTabs(moving, toWorkspace: target)
        closeEmptyPrivate()
        showActiveTab()
    }

    func moveGroup(_ id: UUID, toWorkspace target: UUID) {
        let members = Set(workspace.tabs.filter { $0.groupID == id }.map(\.id))
        if workspace.hidden != (state.workspaces.first { $0.id == target }?.hidden ?? false) {
            for id in members { loaded.removeValue(forKey: id)?.close() }
            recent.removeAll(where: members.contains)
        }
        state.moveGroup(id, toWorkspace: target)
        closeEmptyPrivate()
        showActiveTab()
    }

    /// A private workspace ends with its last page, and its logins with it.
    private func closeEmptyPrivate() {
        for workspace in state.workspaces where workspace.hidden && workspace.tabs.allSatisfy({ $0.url == nil }) {
            let wasActive = workspace.id == state.activeWorkspaceID
            state.deleteWorkspace(workspace.id)
            if wasActive, let back = beforePrivate, state.workspaces.contains(where: { $0.id == back }) { state.activeWorkspaceID = back }
        }
        discardPages()
    }

    // MARK: Groups

    /// Makes the group, then opens its editor so it can be named.
    func makeGroup(with ids: Set<UUID>) {
        let used = Set(workspace.groups.map(\.color))
        let color = GroupColor.allCases.first { $0 != .grey && !used.contains($0) } ?? .blue
        guard let new = state.active.makeGroup(with: ids, name: "New group", color: color) else { return }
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
        picked = nil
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

    // MARK: Sync

    /// Changes that came from other devices.
    func applySync(_ work: (inout BrowserState) -> Set<UUID>) {
        var new = state
        let moved = work(&new)
        guard new != state else { return }
        for id in loaded.keys where new.recentlyClosed.contains(where: { $0.tabIDs.contains(id) }) { loaded[id]?.saveSession() }
        state = new
        for id in moved {
            if isVisible(id), let page = loaded[id], let url = tab(id)?.url.flatMap(URL.init(string:)) {
                page.load(url)
                page.startLanding()
            } else {
                // Its history belongs to the old address.
                loaded.removeValue(forKey: id)?.close()
                recent.removeAll { $0 == id }
                Storage.removeSession(id)
            }
        }
        discardPages()
        if hasStarted { showActiveTab() }
    }

    func joinSync(_ doc: SyncDoc, keepsMine: Bool) {
        Storage.keepCopyBeforeRestore(state)
        for (id, page) in loaded where !isPrivate(id) { page.saveSession() }
        for page in loaded.values { page.close() }
        loaded = [:]
        recent = []
        picked = nil
        var new = state
        for (old, id) in new.join(doc, keepsMine: keepsMine) { Storage.moveSession(from: old, to: id) }
        state = new
        showActiveTab()
    }

    // MARK: Swipes and bars

    var stripWidth: CGFloat { liveStripWidth ?? state.stripWidth.map { CGFloat($0) } ?? TabStrip.standard }

    func setStripWidth(_ width: CGFloat) {
        liveStripWidth = nil
        state.stripWidth = Double(width.rounded())
    }

    /// The address bar makes room while reading, and comes back when scrolling up. Returns how far the page moves on screen because of it.
    func pageScrolled(_ id: UUID, down: Bool) -> CGFloat {
        guard state.hidesBarOnScroll == true, id == activeTabID, isBarAway != down, !isEditingAddress, panel == nil, !showsSite else { return 0 }
        isBarAway = down
        return state.barAtBottom == true ? 0 : down ? 52 : -52
    }

    func selectNextWorkspace(_ step: Int) {
        let all = state.workspaces.filter { !$0.hidden || $0.id == state.activeWorkspaceID }
        guard all.count > 1, let at = all.firstIndex(where: { $0.id == state.activeWorkspaceID }) else { return }
        selectWorkspace(all[(at + step + all.count) % all.count].id)
    }

    // MARK: Settings

    func setBar(_ items: [BarItem]) { state.bar = items }
    func setTabListPinned(_ pinned: Bool) { state.isTabListPinned = pinned }
    func setStatusBarHidden(_ hidden: Bool) { state.hidesStatusBar = hidden }
    func setSearchEngine(_ engine: SearchEngine) { state.searchEngine = engine }
    func setRule(for site: String, workspace: UUID?) { state.setRule(for: site, workspace: workspace) }

    /// For simple switches in Settings.
    func set<Value>(_ part: WritableKeyPath<BrowserState, Value>, _ value: Value) {
        state[keyPath: part] = value
        loaded.values.forEach { $0.followSwipeSettings() }
        if state.hidesBarOnScroll != true { isBarAway = false }
    }

    func permission(_ kind: String, for host: String) -> Bool? { state.sitePermissions?["\(kind) \(host)"] }

    /// nil asks again next time.
    func setPermission(_ kind: String, for host: String, _ allowed: Bool?) {
        var all = state.sitePermissions ?? [:]
        all["\(kind) \(host)"] = allowed
        state.sitePermissions = all.isEmpty ? nil : all
    }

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
        picked = nil
        state = backup
        isBarAway = false
        showActiveTab()
        show(Notice(text: "Workspaces restored"))
    }

    /// Adds what the Edge extension saved.
    func add(_ export: EdgeExport) {
        Storage.keepCopyBeforeRestore(state)
        let added = state.add(export)
        discardPages()
        showActiveTab()
        show(Notice(text: added.tabs == 0 ? (export.favorites == nil ? "There were no web pages in that file" : "Your Edge favorites are in the folder From Edge") : "Added \(added.tabs) tabs in \(added.workspaces) workspaces"))
    }

    /// What can be cleared, in the words used in Settings.
    enum SiteData: CaseIterable {
        case history, logins, cache

        @MainActor var types: Set<String> {
            let cache: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache,
                                      WKWebsiteDataTypeOfflineWebApplicationCache]
            switch self {
            case .history: return []
            case .cache: return cache
            case .logins: return WKWebsiteDataStore.allWebsiteDataTypes().subtracting(cache)
            }
        }
    }

    func clear(_ parts: Set<SiteData>, since date: Date) {
        if parts.contains(.history) { clearHistory(since: date) }
        let types = parts.reduce(into: Set<String>()) { $0.formUnion($1.types) }
        Task {
            if !types.isEmpty { await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: date) }
            if parts.contains(.cache), date == .distantPast { Favicons.shared.clear() }
            show(Notice(text: "Cleared"))
        }
    }

    /// Signs out of one site and forgets what it stored.
    func clearSite(_ host: String) {
        let data = loaded[activeTabID]?.webView.configuration.websiteDataStore ?? .default()
        Task {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            // WebKit lists sites by their main domain, such as example.com for www.example.com.
            let found = await data.dataRecords(ofTypes: types).filter { host == $0.displayName || host.hasSuffix("." + $0.displayName) }
            await data.removeData(ofTypes: types, for: found)
            activePage?.reload()
            show(Notice(text: found.isEmpty ? "\(host) hasn't stored anything" : "Cleared what \(found.map(\.displayName).joined(separator: ", ")) stored"))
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
