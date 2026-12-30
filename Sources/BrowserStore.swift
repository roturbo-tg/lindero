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

    var id: String {
        switch self {
        case .group(let group): return group.id.uuidString
        case .workspace(let workspace): return workspace.id.uuidString
        case .newWorkspace: return "new"
        }
    }
}

/// The one object the interface talks to: saved state plus the pages that are loaded right now.
@MainActor
final class BrowserStore: ObservableObject {
    @Published private(set) var state: BrowserState {
        didSet { if state != oldValue { scheduleSave() } }
    }
    @Published private(set) var loaded: [UUID: WebTab] = [:]
    @Published private(set) var notice: Notice?
    @Published var editor: Editor?
    /// Goes up when the address bar should take the keyboard.
    @Published private(set) var focusAddress = 0

    /// Most recently shown last. The oldest pages are put away past this many.
    private var recent: [UUID] = []
    private let maxLoaded = 10
    private var saveTask: Task<Void, Never>?
    private var watchers = Set<AnyCancellable>()

    init() {
        state = Storage.loadState()
        Storage.removeSessions(except: Set(state.workspaces.flatMap { $0.tabs.map(\.id) }))
        NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in self?.unloadOldPages(keeping: 1) }
            .store(in: &watchers)
    }

    /// Opens the first page once the interface is on screen, so a slow web engine never holds up the launch.
    func start() {
        guard loaded.isEmpty else { return }
        showActiveTab()
    }

    var workspace: Workspace { state.active }
    var activeTabID: UUID { state.active.activeTabID }
    var activePage: WebTab? { loaded[activeTabID] }
    var theme: Theme { Theme(state.active.color) }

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
        loaded.values.forEach { $0.saveSession() }
    }

    // MARK: Pages

    func followSystemAppearance() { loaded.values.forEach { $0.followSystemAppearance() } }

    private func showActiveTab() {
        let id = activeTabID
        if loaded[id] == nil, let text = state.active.activeTab?.url, let url = URL(string: text) {
            let page = WebTab(id: id, store: self)
            loaded[id] = page
            page.restore(session: Storage.loadSession(id), url: url)
        }
        recent.removeAll { $0 == id }
        if loaded[id] != nil { recent.append(id) }
        unloadOldPages(keeping: maxLoaded)
    }

    private func unloadOldPages(keeping limit: Int) {
        let extra = recent.count - limit
        guard extra > 0 else { return }
        for id in recent.prefix(extra) where id != activeTabID { unload(id) }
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
    }

    /// From the address bar.
    func go(_ text: String) {
        guard let url = AddressParser.url(for: text, engine: state.searchEngine) else { return }
        let id = activeTabID
        let page = loaded[id] ?? WebTab(id: id, store: self)
        loaded[id] = page
        state.updateTab(id) { $0.url = url.absoluteString }
        page.load(url)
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

    func addWorkspace(name: String, color: WorkspaceColor, icon: String, isPinned: Bool) {
        let new = Workspace(name: name, color: color, icon: icon, isPinned: isPinned)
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

    func setTabListPinned(_ pinned: Bool) { state.isTabListPinned = pinned }
    func setSearchEngine(_ engine: SearchEngine) { state.searchEngine = engine }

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
