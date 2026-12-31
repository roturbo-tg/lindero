import Foundation

// Everything the app saves, and every rule about tabs, groups and workspaces.
// Only Foundation is used, so Tests/main.swift can check it without an iPad.

struct BrowserTab: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "New tab"
    /// nil means the new tab page.
    var url: String?
    var groupID: UUID?
}

enum GroupColor: String, Codable, CaseIterable {
    case grey, blue, red, yellow, green, pink, purple, cyan, orange
}

struct TabGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var color: GroupColor
    var isOpen = true
}

enum WorkspaceColor: String, Codable, CaseIterable {
    case graphite, green, slate, teal, blue, purple, pink, red, orange
}

/// One entry in the tab strip: a loose tab, or a group with its tabs.
enum StripSection: Identifiable, Equatable {
    case tab(BrowserTab)
    case group(TabGroup, [BrowserTab])

    var id: UUID {
        switch self {
        case .tab(let tab): return tab.id
        case .group(let group, _): return group.id
        }
    }
}

struct Workspace: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var color: WorkspaceColor
    /// Used instead of `color` when set, as 0xRRGGBB. Optional, like every field added after 0.1, so older saves still open.
    var customColor: UInt32?
    /// An SF Symbol name or one emoji.
    var icon: String
    var isPinned = true
    /// The "Default window" entry. It can't be deleted.
    var isDefault = false
    /// In strip order. Tabs of one group always sit next to each other.
    var tabs: [BrowserTab]
    var groups: [TabGroup] = []
    var activeTabID: UUID
    /// Two tabs shown side by side whenever one of them is the active one.
    var split: [UUID]?
    /// How much of the screen the first of them gets.
    var splitShare: Double?

    /// The tabs on screen: one, or the two halves of a split.
    var visibleTabIDs: [UUID] {
        if let split, split.contains(activeTabID) { return split }
        return [activeTabID]
    }

    mutating func openSplit(_ first: UUID, _ second: UUID) {
        guard first != second, index(of: first) != nil, index(of: second) != nil else { return }
        split = [first, second]
        splitShare = nil
        activeTabID = second
    }

    init(name: String, color: WorkspaceColor, customColor: UInt32? = nil, icon: String, isPinned: Bool = true, isDefault: Bool = false) {
        let first = BrowserTab()
        self.name = name
        self.color = color
        self.customColor = customColor
        self.icon = icon
        self.isPinned = isPinned
        self.isDefault = isDefault
        self.tabs = [first]
        self.activeTabID = first.id
    }

    var activeTab: BrowserTab? { tabs.first { $0.id == activeTabID } }

    var sections: [StripSection] {
        var result: [StripSection] = []
        var done = Set<UUID>()
        for tab in tabs {
            guard let groupID = tab.groupID, let group = groups.first(where: { $0.id == groupID }) else {
                result.append(.tab(tab))
                continue
            }
            if done.insert(groupID).inserted {
                result.append(.group(group, tabs.filter { $0.groupID == groupID }))
            }
        }
        return result
    }

    func index(of tabID: UUID) -> Int? { tabs.firstIndex { $0.id == tabID } }

    /// Puts the saved rules back in force: groups stay together, empty groups go, there is always an active tab.
    mutating func normalize() {
        let known = Set(groups.map(\.id))
        for i in tabs.indices {
            if let groupID = tabs[i].groupID, !known.contains(groupID) { tabs[i].groupID = nil }
        }
        tabs = sections.flatMap { section -> [BrowserTab] in
            switch section {
            case .tab(let tab): return [tab]
            case .group(_, let members): return members
            }
        }
        let used = Set(tabs.compactMap(\.groupID))
        groups.removeAll { !used.contains($0.id) }
        if tabs.isEmpty { tabs = [BrowserTab()] }
        if index(of: activeTabID) == nil { activeTabID = tabs[0].id }
        if let pair = split, pair.count != 2 || pair[0] == pair[1] || pair.contains(where: { index(of: $0) == nil }) { split = nil }
    }

    // MARK: Tabs

    /// At the end of the strip, or at the end of a group.
    @discardableResult
    mutating func addTab(url: String? = nil, inGroup groupID: UUID? = nil, activate: Bool = true) -> UUID {
        let tab = BrowserTab(title: url ?? "New tab", url: url, groupID: groupID)
        if let groupID, let last = tabs.lastIndex(where: { $0.groupID == groupID }) {
            tabs.insert(tab, at: last + 1)
        } else {
            tabs.append(tab)
        }
        finishAdding(tab, activate: activate)
        return tab.id
    }

    /// Right after another tab and in its group, the way links open.
    @discardableResult
    mutating func addTab(url: String?, after otherID: UUID, activate: Bool) -> UUID {
        guard let at = index(of: otherID) else { return addTab(url: url, activate: activate) }
        let tab = BrowserTab(title: url ?? "New tab", url: url, groupID: tabs[at].groupID)
        tabs.insert(tab, at: at + 1)
        finishAdding(tab, activate: activate)
        return tab.id
    }

    private mutating func finishAdding(_ tab: BrowserTab, activate: Bool) {
        if activate {
            activeTabID = tab.id
            if let i = groups.firstIndex(where: { $0.id == tab.groupID }) { groups[i].isOpen = true }
        }
        normalize()
    }

    /// Closes tabs. If the active one goes, the next tab after it is shown, or the one before it.
    @discardableResult
    mutating func closeTabs(_ ids: Set<UUID>) -> [BrowserTab] {
        let closed = tabs.filter { ids.contains($0.id) }
        if ids.contains(activeTabID), let at = index(of: activeTabID) {
            let next = tabs[at...].first { !ids.contains($0.id) } ?? tabs[..<at].last { !ids.contains($0.id) }
            if let next { activeTabID = next.id }
        }
        tabs.removeAll { ids.contains($0.id) }
        normalize()
        return closed
    }

    /// Dropping a tab on another one puts it in that place and in that tab's group.
    mutating func moveTab(_ id: UUID, onto targetID: UUID) {
        guard id != targetID, let from = index(of: id), let to = index(of: targetID) else { return }
        var tab = tabs.remove(at: from)
        guard let target = index(of: targetID) else { return }
        tab.groupID = tabs[target].groupID
        // Moving down lands after the target, moving up lands before it.
        tabs.insert(tab, at: from < to ? target + 1 : target)
        normalize()
    }

    /// nil takes the tab out of its group and puts it at the end of the strip.
    mutating func moveTab(_ id: UUID, toGroup groupID: UUID?) {
        guard let from = index(of: id), tabs[from].groupID != groupID else { return }
        var tab = tabs.remove(at: from)
        tab.groupID = groupID
        if let groupID, let last = tabs.lastIndex(where: { $0.groupID == groupID }) {
            tabs.insert(tab, at: last + 1)
        } else {
            tabs.append(tab)
        }
        normalize()
    }

    // MARK: Groups

    @discardableResult
    mutating func makeGroup(with tabID: UUID, name: String, color: GroupColor) -> UUID? {
        guard let i = index(of: tabID) else { return nil }
        let group = TabGroup(name: name, color: color)
        groups.append(group)
        // Taking a tab out of the middle of a group must not split that group.
        if let old = tabs[i].groupID, let last = tabs.lastIndex(where: { $0.groupID == old }) {
            var tab = tabs.remove(at: i)
            tab.groupID = group.id
            tabs.insert(tab, at: last)
        } else {
            tabs[i].groupID = group.id
        }
        normalize()
        return group.id
    }

    mutating func ungroup(_ groupID: UUID) {
        for i in tabs.indices where tabs[i].groupID == groupID { tabs[i].groupID = nil }
        normalize()
    }

    mutating func updateGroup(_ groupID: UUID, _ change: (inout TabGroup) -> Void) {
        guard let i = groups.firstIndex(where: { $0.id == groupID }) else { return }
        change(&groups[i])
    }
}

enum SearchEngine: String, Codable, CaseIterable {
    case google, bing, duckDuckGo, brave

    var name: String {
        switch self {
        case .google: return "Google"
        case .bing: return "Bing"
        case .duckDuckGo: return "DuckDuckGo"
        case .brave: return "Brave Search"
        }
    }

    func url(for text: String) -> URL? {
        let base: String
        switch self {
        case .google: base = "https://www.google.com/search"
        case .bing: base = "https://www.bing.com/search"
        case .duckDuckGo: base = "https://duckduckgo.com/"
        case .brave: base = "https://search.brave.com/search"
        }
        // URLComponents leaves "+" alone, but servers read it as a space.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let query = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: base + "?q=" + query)
    }
}

struct Favorite: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: String
    var title: String
}

/// Buttons that can be shown in the top bar. All of them are in the menu too.
enum BarItem: String, CaseIterable, Identifiable {
    case extensions, favorites, history, downloads, split, share, find, newTab, reopenTab, zoomIn, zoomOut, mobileSite, print, pageOnly

    static let standard: [BarItem] = [.extensions, .favorites, .history, .downloads, .split, .pageOnly]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .extensions: return "Extensions"
        case .split: return "Split screen"
        case .favorites: return "Favorites"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .share: return "Share"
        case .find: return "Find on page"
        case .newTab: return "New tab"
        case .reopenTab: return "Reopen closed tab"
        case .zoomIn: return "Zoom in"
        case .zoomOut: return "Zoom out"
        case .mobileSite: return "Desktop or mobile site"
        case .print: return "Print"
        case .pageOnly: return "Hide everything but the page"
        }
    }

    var symbol: String {
        switch self {
        case .extensions: return "puzzlepiece.extension"
        case .split: return "rectangle.split.2x1"
        case .favorites: return "star.square.on.square"
        case .history: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.to.line"
        case .share: return "square.and.arrow.up"
        case .find: return "doc.text.magnifyingglass"
        case .newTab: return "plus"
        case .reopenTab: return "arrow.uturn.backward"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .mobileSite: return "ipad.and.iphone"
        case .print: return "printer"
        case .pageOnly: return "arrow.up.left.and.arrow.down.right"
        }
    }
}

struct Visit: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: String
    var title: String
    var date: Date
}

/// Visited pages, newest first. A page visited again on the same day moves up and isn't listed twice.
struct History: Codable, Equatable {
    static let limit = 3000
    private(set) var visits: [Visit] = []

    mutating func add(url: String, title: String, date: Date = Date(), calendar: Calendar = .current) {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return }
        visits.removeAll { $0.url == url && calendar.isDate($0.date, inSameDayAs: date) }
        visits.insert(Visit(url: url, title: title.isEmpty ? url : title, date: date), at: 0)
        if visits.count > Self.limit { visits.removeLast(visits.count - Self.limit) }
    }

    /// Titles often arrive after the page does.
    mutating func rename(url: String, title: String) {
        if let i = visits.firstIndex(where: { $0.url == url }), visits[i].title != title { visits[i].title = title }
    }

    mutating func remove(_ id: UUID) { visits.removeAll { $0.id == id } }
    mutating func clear(since date: Date) { visits.removeAll { $0.date >= date } }

    func matching(_ text: String) -> [Visit] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return visits }
        return visits.filter { visit in
            let all = (visit.title + " " + visit.url).lowercased()
            return words.allSatisfy { all.contains($0) }
        }
    }
}

/// Links handed over by other apps or a Shortcut: plain web links, or lindero://open?url=…
enum ExternalLink {
    static func webAddress(in url: URL) -> URL? {
        if isWeb(url) { return url }
        guard url.scheme?.lowercased() == "lindero",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let target = URL(string: value), isWeb(target) else { return nil }
        return target
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host() ?? "").isEmpty
    }
}

struct ClosedTab: Codable, Equatable {
    var url: String
    var title: String
    var workspaceID: UUID
}

struct BrowserState: Codable, Equatable {
    var version = 1
    var workspaces: [Workspace]
    var activeWorkspaceID: UUID
    var isTabListPinned = false
    var searchEngine = SearchEngine.google
    var hidesStatusBar: Bool?
    var recentlyClosed: [ClosedTab] = []
    var favorites: [Favorite]?
    /// Page zoom by site.
    var zoom: [String: Double]?
    /// Buttons in the top bar, in order. Plain text, so a name from a newer version can't make the file unreadable.
    var barItems: [String]?

    var bar: [BarItem] {
        get { barItems?.compactMap(BarItem.init(rawValue:)) ?? BarItem.standard }
        set { barItems = newValue.map(\.rawValue) }
    }

    func isFavorite(_ url: String) -> Bool { favorites?.contains { $0.url == url } ?? false }

    mutating func toggleFavorite(url: String, title: String) {
        if isFavorite(url) {
            favorites?.removeAll { $0.url == url }
        } else {
            favorites = (favorites ?? []) + [Favorite(url: url, title: title)]
        }
    }

    init() {
        let first = Workspace(name: "Default window", color: .graphite, icon: "macwindow", isDefault: true)
        workspaces = [first]
        activeWorkspaceID = first.id
    }

    var activeIndex: Int { workspaces.firstIndex { $0.id == activeWorkspaceID } ?? 0 }

    var active: Workspace {
        get { workspaces[activeIndex] }
        set { workspaces[activeIndex] = newValue }
    }

    mutating func normalize() {
        if workspaces.isEmpty { self = BrowserState() }
        for i in workspaces.indices { workspaces[i].normalize() }
        if !workspaces.contains(where: { $0.id == activeWorkspaceID }) { activeWorkspaceID = workspaces[0].id }
    }

    mutating func updateTab(_ id: UUID, _ change: (inout BrowserTab) -> Void) {
        for w in workspaces.indices {
            if let t = workspaces[w].index(of: id) {
                change(&workspaces[w].tabs[t])
                return
            }
        }
    }

    mutating func closeTabs(_ ids: Set<UUID>, in workspaceID: UUID) {
        guard let w = workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        for tab in workspaces[w].closeTabs(ids) {
            if let url = tab.url {
                recentlyClosed.append(ClosedTab(url: url, title: tab.title, workspaceID: workspaceID))
            }
        }
        recentlyClosed = Array(recentlyClosed.suffix(25))
    }

    mutating func reopenLastClosed() {
        guard let last = recentlyClosed.popLast() else { return }
        if workspaces.contains(where: { $0.id == last.workspaceID }) { activeWorkspaceID = last.workspaceID }
        let id = active.addTab(url: last.url)
        updateTab(id) { $0.title = last.title }
    }

    mutating func moveTab(_ id: UUID, toWorkspace targetID: UUID) {
        guard let from = workspaces.firstIndex(where: { $0.index(of: id) != nil }),
              let to = workspaces.firstIndex(where: { $0.id == targetID }), from != to,
              var tab = workspaces[from].closeTabs([id]).first else { return }
        tab.groupID = nil
        workspaces[to].tabs.append(tab)
        workspaces[to].normalize()
    }

    mutating func deleteWorkspace(_ id: UUID) {
        guard let workspace = workspaces.first(where: { $0.id == id }), !workspace.isDefault else { return }
        workspaces.removeAll { $0.id == id }
        normalize()
    }
}

/// What the Edge extension in edge-extension/ writes: the tabs and groups of one or more windows.
struct EdgeExport: Codable, Equatable {
    struct Group: Codable, Equatable {
        var id: Int
        var title: String
        var color: String
        var collapsed: Bool?
    }
    struct Tab: Codable, Equatable {
        var url: String
        var title: String
        var group: Int?
        var active: Bool?
    }
    struct Window: Codable, Equatable {
        var name: String
        var groups: [Group]
        var tabs: [Tab]
    }
    var kind: String
    var windows: [Window]

    static let expectedKind = "lindero-edge-export"
}

extension BrowserState {
    /// Each window becomes a workspace. One that already has that name gets its tabs replaced and keeps its color and icon.
    @discardableResult
    mutating func add(_ export: EdgeExport) -> (workspaces: Int, tabs: Int) {
        let colors: [WorkspaceColor] = [.green, .slate, .teal, .purple, .orange, .blue, .pink, .red]
        var result = (workspaces: 0, tabs: 0)
        for window in export.windows {
            // Edge's own pages (edge://…) mean nothing here.
            let usable = window.tabs.filter { $0.url.hasPrefix("http://") || $0.url.hasPrefix("https://") }
            guard !usable.isEmpty else { continue }
            let name = window.name.trimmingCharacters(in: .whitespaces)
            var groups: [Int: TabGroup] = [:]
            for group in window.groups {
                groups[group.id] = TabGroup(name: group.title.isEmpty ? "Group" : group.title,
                                            color: GroupColor(rawValue: group.color) ?? .grey, isOpen: group.collapsed != true)
            }
            let tabs = usable.map { tab in
                BrowserTab(title: tab.title.isEmpty ? tab.url : tab.title, url: tab.url, groupID: tab.group.flatMap { groups[$0]?.id })
            }
            let at: Int
            if let same = workspaces.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                at = same
            } else {
                workspaces.append(Workspace(name: name.isEmpty ? "From Edge" : name, color: colors[workspaces.count % colors.count],
                                            icon: "square.grid.2x2.fill"))
                at = workspaces.count - 1
            }
            workspaces[at].tabs = tabs
            workspaces[at].groups = window.groups.compactMap { groups[$0.id] }
            workspaces[at].activeTabID = usable.firstIndex { $0.active == true }.map { tabs[$0].id } ?? tabs[0].id
            workspaces[at].normalize()
            result.workspaces += 1
            result.tabs += tabs.count
        }
        return result
    }
}

/// Chrome Web Store addresses and files.
enum ChromeStore {
    static let home = "https://chromewebstore.google.com/category/extensions"

    /// The extension's ID from a store page such as chromewebstore.google.com/detail/name/abcdefghijklmnopabcdefghijklmnop
    static func id(in address: String?) -> String? {
        guard let address, let url = URL(string: address), let host = url.host(),
              host == "chromewebstore.google.com" || (host == "chrome.google.com" && url.path().hasPrefix("/webstore")) else { return nil }
        return url.path().split(separator: "/").map(String.init).last(where: isID)
    }

    static func isID(_ text: String) -> Bool { text.count == 32 && text.allSatisfy { ("a"..."p").contains($0) } }

    static func download(_ id: String) -> URL? {
        URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0.0.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")
    }

    /// A .crx file is a zip file with a signature in front. Returns the zip, or nil if it's neither.
    static func zip(in file: Data) -> Data? {
        let bytes = [UInt8](file.prefix(16))
        guard bytes.count == 16 else { return nil }
        if bytes[0] == 0x50 && bytes[1] == 0x4b { return file }
        guard bytes[0...3].elementsEqual(Array("Cr24".utf8)) else { return nil }
        func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        let start = number(4) == 2 ? 16 + number(8) + number(12) : 12 + number(8)
        guard start < file.count - 1 else { return nil }
        let zip = file.dropFirst(start)
        return zip.starts(with: [0x50, 0x4b]) ? Data(zip) : nil
    }
}

enum Emoji {
    /// The last emoji in some typed text, or nil if it has none.
    static func last(in text: String) -> String? {
        text.last(where: isEmoji).map(String.init)
    }

    static func isEmoji(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        guard let first = scalars.first?.properties else { return false }
        // Digits and a few signs count as emoji only when something after them makes them one.
        return first.isEmojiPresentation || (first.isEmoji && scalars.count > 1)
    }
}

/// Decides whether typed text is an address or a search.
enum AddressParser {
    static func url(for input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower == "about:blank" || lower.hasPrefix("webkit-extension://") {
            if let url = URL(string: text) { return url }
            return engine.url(for: text)
        }
        guard !text.contains(where: \.isWhitespace), !text.contains("@") else { return engine.url(for: text) }

        let hostAndPort = text.prefix { !"/?#".contains($0) }
        let pieces = hostAndPort.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count <= 2, let host = pieces.first?.lowercased(), !host.isEmpty else { return engine.url(for: text) }
        var hasPort = false
        if pieces.count == 2 {
            guard let port = Int(pieces[1]), (1...65535).contains(port) else { return engine.url(for: text) }
            hasPort = true
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let valid = labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
        guard valid else { return engine.url(for: text) }

        let isIP = labels.count == 4 && labels.allSatisfy { UInt8($0) != nil }
        let isLocal = isIP || host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".lan")
            || (labels.count == 1 && hasPort)
        if isLocal { return URL(string: "http://" + text) }
        // "3.5" is a search, "example.com" is an address.
        guard labels.count > 1, let last = labels.last, last.contains(where: \.isLetter) else { return engine.url(for: text) }
        return URL(string: "https://" + text)
    }
}
