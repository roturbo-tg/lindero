import Foundation

// Everything the app saves, and every rule about tabs, groups and workspaces.
// Only Foundation is used, so Tests/main.swift can check it without an iPad.

struct BrowserTab: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "New tab"
    /// nil means the new tab page.
    var url: String?
    var groupID: UUID?
    /// A name the user gave it. The page's own title keeps changing underneath.
    var customTitle: String?
    var isPinned: Bool?
    var isMuted: Bool?

    var name: String { customTitle ?? title }
    var pinned: Bool { isPinned == true }
}

/// Two tabs that share one place in the strip and the screen.
struct TabPair: Codable, Equatable {
    var first: UUID
    var second: UUID
    /// How much of the screen the first of them gets.
    var share: Double?
    /// nil goes by how the iPad is held.
    var isStacked: Bool?
    /// Links tapped in the first half open in the second.
    var sendsLinks: Bool?
    /// The one that was brought in. It stands beside the other in the strip, and nil means the second.
    var guest: UUID?
    /// Where the guest was before. nil if it was opened in the split.
    var guestHome: TabHome?

    var ids: [UUID] { [first, second] }
    func partner(of id: UUID) -> UUID? { id == first ? second : id == second ? first : nil }
}

/// A tab's place in the strip, so it can go back there.
struct TabHome: Codable, Equatable {
    /// The tab above it. nil is the top.
    var after: UUID?
    /// Used when the tab above it is gone too.
    var index: Int
    var group: TabGroup?
    var isPinned: Bool?
    /// The one it shared the screen with, if any. A list, because a pair can have a home in it itself.
    var pair: [TabPair]?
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

/// One row in the tab strip: a tab, or a pair of them.
enum StripItem: Identifiable, Equatable {
    case tab(BrowserTab)
    case pair(BrowserTab, BrowserTab)

    var tabs: [BrowserTab] {
        switch self {
        case .tab(let tab): return [tab]
        case .pair(let first, let second): return [first, second]
        }
    }
    var id: UUID { tabs[0].id }
}

/// A loose row, or a group with its rows.
enum StripSection: Identifiable, Equatable {
    case item(StripItem)
    case group(TabGroup, [StripItem])

    var id: UUID {
        switch self {
        case .item(let item): return item.id
        case .group(let group, _): return group.id
        }
    }
    var tabs: [BrowserTab] {
        switch self {
        case .item(let item): return item.tabs
        case .group(_, let items): return items.flatMap(\.tabs)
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
    /// Written by 0.4, which had one split per workspace. Read once, then kept in `pairs`.
    var split: [UUID]?
    var splitShare: Double?
    var pairs: [TabPair]?
    /// Its tabs, history and logins are never written down.
    var isPrivate: Bool?

    var hidden: Bool { isPrivate == true }

    func pair(of id: UUID) -> TabPair? { pairs?.first { $0.partner(of: id) != nil } }

    /// The tabs on screen: one, or the two halves of a split.
    var visibleTabIDs: [UUID] { pair(of: activeTabID)?.ids ?? [activeTabID] }

    mutating func updatePair(of id: UUID, _ change: (inout TabPair) -> Void) {
        guard let i = pairs?.firstIndex(where: { $0.partner(of: id) != nil }) else { return }
        change(&pairs![i])
        normalize()
    }

    /// Whoever they shared the screen with before becomes a normal tab. `guest` is the one that comes along, the second if not given.
    /// A guest that is new has no place to go back to.
    mutating func openSplit(_ first: UUID, _ second: UUID, guest: UUID? = nil, isNew: Bool = false) {
        guard first != second, index(of: first) != nil, index(of: second) != nil else { return }
        separate(first)
        separate(second)
        let guest = guest ?? second
        pairs = (pairs ?? []) + [TabPair(first: first, second: second, guest: guest, guestHome: isNew ? nil : home(of: guest))]
        activeTabID = second
        normalize()
    }

    /// Both stay as normal tabs, and the one that was brought in goes back to its place.
    mutating func separate(_ id: UUID) {
        guard let pair = pair(of: id) else { return }
        pairs?.removeAll { $0.partner(of: id) != nil }
        if let guest = pair.guest, let home = pair.guestHome, let tab = tabs.first(where: { $0.id == guest }) { place(tab, at: home) }
        normalize()
    }

    /// Whether closing this half closes its tab too. One that had a place of its own before the split only leaves the screen.
    func closesWithHalf(_ id: UUID) -> Bool {
        guard let pair = pair(of: id) else { return true }
        return tabs.first { $0.id == id }?.url == nil || (pair.guest == id && pair.guestHome == nil)
    }

    /// Takes a half off the screen. The other one gets all of it.
    mutating func leaveSplit(_ id: UUID) {
        guard let partner = pair(of: id)?.partner(of: id) else { return }
        separate(id)
        activeTabID = partner
    }

    /// Puts an open tab in a half that was still empty.
    mutating func fillHalf(_ empty: UUID, with id: UUID) {
        guard pair(of: empty) != nil, pair(of: empty)?.partner(of: id) == nil, index(of: id) != nil else { return }
        separate(id)
        guard var pair = pair(of: empty) else { return }
        pairs?.removeAll { $0.partner(of: empty) != nil }
        pair.guest = id
        pair.guestHome = home(of: id, ignoring: [empty])
        if pair.first == empty { pair.first = id } else { pair.second = id }
        pairs = (pairs ?? []) + [pair]
        if activeTabID == empty { activeTabID = id }
        tabs.removeAll { $0.id == empty }
        normalize()
    }

    /// Where a tab is now. Tabs that are about to go as well can't be what it's remembered by.
    func home(of id: UUID, ignoring others: Set<UUID> = []) -> TabHome? {
        guard let at = index(of: id) else { return nil }
        return TabHome(after: tabs[..<at].last { !others.contains($0.id) }?.id, index: at, group: groups.first { $0.id == tabs[at].groupID },
                       isPinned: tabs[at].isPinned, pair: pair(of: id).map { [$0] })
    }

    /// Puts a tab in a place it had before, with its group if that is gone by now. Follow with `normalize`.
    private mutating func place(_ tab: BrowserTab, at home: TabHome) {
        var tab = tab
        tabs.removeAll { $0.id == tab.id }
        tab.isPinned = home.isPinned
        tab.groupID = home.group?.id
        if let group = home.group, !groups.contains(where: { $0.id == group.id }) { groups.append(group) }
        let at = home.after == nil ? 0 : home.after.flatMap(index(of:)).map { $0 + 1 } ?? min(home.index, tabs.count)
        tabs.insert(tab, at: at)
    }

    /// Brings closed tabs back to where they were.
    mutating func bringBack(_ closed: [BrowserTab], homes: [TabHome]) {
        // From the last to the first, because tabs closed together remember the same tab above them.
        for (tab, home) in zip(closed, homes).reversed() {
            place(tab, at: home)
            if let pair = home.pair?.first, let partner = pair.partner(of: tab.id), index(of: partner) != nil, self.pair(of: partner) == nil {
                pairs = (pairs ?? []) + [pair]
            }
        }
        normalize()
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

    /// Tabs in strip order, with the two of a pair as one.
    private func items(_ list: [BrowserTab]) -> [StripItem] {
        var done = Set<UUID>()
        return list.compactMap { tab in
            guard done.insert(tab.id).inserted else { return nil }
            guard let pair = pair(of: tab.id), let partner = list.first(where: { $0.id == pair.partner(of: tab.id) }) else { return .tab(tab) }
            done.insert(partner.id)
            return pair.first == tab.id ? .pair(tab, partner) : .pair(partner, tab)
        }
    }

    var pinnedItems: [StripItem] { items(tabs.filter(\.pinned)) }

    /// Everything below the pinned tabs.
    var sections: [StripSection] {
        var result: [StripSection] = []
        var done = Set<UUID>()
        for item in items(tabs.filter { !$0.pinned }) {
            guard let groupID = item.tabs[0].groupID, let group = groups.first(where: { $0.id == groupID }) else {
                result.append(.item(item))
                continue
            }
            if done.insert(groupID).inserted {
                result.append(.group(group, items(tabs.filter { $0.groupID == groupID })))
            }
        }
        return result
    }

    func index(of tabID: UUID) -> Int? { tabs.firstIndex { $0.id == tabID } }

    /// Puts the saved rules back in force: pinned tabs first, groups and pairs together, no empty groups, always an active tab.
    mutating func normalize() {
        if let old = split, old.count == 2, pairs == nil { pairs = [TabPair(first: old[0], second: old[1], share: splitShare)] }
        split = nil
        splitShare = nil
        if tabs.isEmpty { tabs = [BrowserTab()] }

        var taken = Set<UUID>()
        pairs = pairs?.filter { pair in
            guard pair.first != pair.second, index(of: pair.first) != nil, index(of: pair.second) != nil,
                  taken.isDisjoint(with: pair.ids) else { return false }
            taken.formUnion(pair.ids)
            return true
        }
        if pairs?.isEmpty == true { pairs = nil }

        let known = Set(groups.map(\.id))
        for i in tabs.indices {
            if tabs[i].pinned { tabs[i].groupID = nil }
            if let groupID = tabs[i].groupID, !known.contains(groupID) { tabs[i].groupID = nil }
        }
        // The guest goes wherever its host is.
        for pair in pairs ?? [] {
            let moves = pair.guest == pair.first ? pair.first : pair.second
            guard let from = index(of: moves), let host = pair.partner(of: moves) else { continue }
            var guest = tabs.remove(at: from)
            guard let at = index(of: host) else { continue }
            guest.groupID = tabs[at].groupID
            guest.isPinned = tabs[at].isPinned
            tabs.insert(guest, at: moves == pair.first ? at : at + 1)
        }
        tabs = pinnedItems.flatMap(\.tabs) + sections.flatMap(\.tabs)
        let used = Set(tabs.compactMap(\.groupID))
        groups.removeAll { !used.contains($0.id) }
        if index(of: activeTabID) == nil { activeTabID = tabs[0].id }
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

    mutating func updateTabURL(_ id: UUID, _ url: String) { if let i = index(of: id) { tabs[i].url = url } }

    /// Closes tabs. If the active one goes, the next tab after it is shown, or the one before it.
    @discardableResult
    mutating func closeTabs(_ ids: Set<UUID>) -> [BrowserTab] {
        let closed = tabs.filter { ids.contains($0.id) }
        if let partner = pair(of: activeTabID)?.partner(of: activeTabID), ids.contains(activeTabID), !ids.contains(partner) {
            // The other half stays and gets the whole screen.
            activeTabID = partner
        } else if ids.contains(activeTabID), let at = index(of: activeTabID) {
            let next = tabs[at...].first { !ids.contains($0.id) } ?? tabs[..<at].last { !ids.contains($0.id) }
            if let next { activeTabID = next.id }
        }
        tabs.removeAll { ids.contains($0.id) }
        normalize()
        return closed
    }

    /// A tab with the one it shares the screen with, since they only move together.
    private func whole(_ id: UUID) -> Set<UUID> { Set(pair(of: id)?.ids ?? [id]) }

    /// Dropping a tab on another one puts it in that place, and in that tab's group or among the pinned ones.
    mutating func moveTab(_ id: UUID, onto targetID: UUID) {
        let moving = whole(id), around = whole(targetID)
        guard !moving.contains(targetID), let from = tabs.firstIndex(where: { moving.contains($0.id) }), let to = index(of: targetID) else { return }
        let target = tabs[to]
        var taken = tabs.filter { moving.contains($0.id) }
        tabs.removeAll { moving.contains($0.id) }
        for i in taken.indices {
            taken[i].groupID = target.groupID
            taken[i].isPinned = target.isPinned
        }
        // Moving down lands after the target, moving up lands before it.
        let at = from < to ? (tabs.lastIndex { around.contains($0.id) } ?? 0) + 1 : tabs.firstIndex { around.contains($0.id) } ?? 0
        tabs.insert(contentsOf: taken, at: at)
        normalize()
    }

    /// Dropping a tab above or below another one, as the line in the strip shows it.
    mutating func moveTab(_ id: UUID, beside targetID: UUID, below: Bool) {
        let moving = whole(id), around = whole(targetID)
        guard moving.isDisjoint(with: around), let target = tabs.first(where: { $0.id == targetID }) else { return }
        var taken = tabs.filter { moving.contains($0.id) }
        tabs.removeAll { moving.contains($0.id) }
        for i in taken.indices {
            taken[i].groupID = target.groupID
            taken[i].isPinned = target.isPinned
        }
        let at = below ? (tabs.lastIndex { around.contains($0.id) } ?? 0) + 1 : tabs.firstIndex { around.contains($0.id) } ?? 0
        tabs.insert(contentsOf: taken, at: at)
        normalize()
    }

    /// Outside any group: right above one, or at the very end.
    mutating func moveTab(_ id: UUID, above groupID: UUID?) {
        let moving = whole(id)
        var taken = tabs.filter { moving.contains($0.id) }
        // The group may go with its last tab, so its place is looked up first.
        let others = tabs.filter { !moving.contains($0.id) }
        let at = groupID.flatMap { group in others.firstIndex { $0.groupID == group } } ?? others.count
        for i in taken.indices {
            taken[i].groupID = nil
            taken[i].isPinned = nil
        }
        tabs = others
        tabs.insert(contentsOf: taken, at: at)
        normalize()
    }

    /// nil takes them out of their group and puts them at the end of the strip.
    mutating func moveTabs(_ ids: Set<UUID>, toGroup groupID: UUID?) {
        let ids = ids.reduce(into: Set<UUID>()) { $0.formUnion(whole($1)) }
        var taken = tabs.filter { ids.contains($0.id) && ($0.groupID != groupID || $0.pinned) }
        let moving = Set(taken.map(\.id))
        tabs.removeAll { moving.contains($0.id) }
        for i in taken.indices {
            taken[i].groupID = groupID
            taken[i].isPinned = nil
        }
        if let groupID, let last = tabs.lastIndex(where: { $0.groupID == groupID }) {
            tabs.insert(contentsOf: taken, at: last + 1)
        } else {
            tabs += taken
        }
        normalize()
    }

    mutating func moveTab(_ id: UUID, toGroup groupID: UUID?) { moveTabs([id], toGroup: groupID) }

    /// Pinned tabs go to the end of the pinned ones. An unpinned tab becomes the first normal one.
    mutating func setPinned(_ id: UUID, _ on: Bool) {
        let moving = whole(id)
        var taken = tabs.filter { moving.contains($0.id) }
        guard !taken.isEmpty else { return }
        tabs.removeAll { moving.contains($0.id) }
        for i in taken.indices {
            taken[i].isPinned = on ? true : nil
            taken[i].groupID = nil
        }
        tabs.insert(contentsOf: taken, at: tabs.firstIndex { !$0.pinned } ?? tabs.count)
        normalize()
    }

    /// The tabs under this one in the strip, without pinned ones.
    func below(_ id: UUID) -> Set<UUID> {
        let own = whole(id)
        guard let at = tabs.lastIndex(where: { own.contains($0.id) }) else { return [] }
        return Set(tabs[(at + 1)...].filter { !$0.pinned }.map(\.id))
    }

    /// Every tab with the same address as another one. The tab on screen and pinned ones are kept, or else the first.
    var duplicates: Set<UUID> {
        var seen = Set(tabs.filter { $0.id == activeTabID || $0.pinned }.compactMap(\.url))
        return Set(tabs.filter { tab in
            guard let url = tab.url, !tab.pinned, tab.id != activeTabID else { return false }
            return !seen.insert(url).inserted
        }.map(\.id))
    }

    // MARK: Groups

    /// The new group stands where the first of its tabs was, or right after the group that tab came from.
    @discardableResult
    mutating func makeGroup(with ids: Set<UUID>, name: String, color: GroupColor) -> UUID? {
        let ids = ids.reduce(into: Set<UUID>()) { $0.formUnion(whole($1)) }
        var taken = tabs.filter { ids.contains($0.id) }
        guard let first = taken.first else { return nil }
        let group = TabGroup(name: name, color: color)
        groups.append(group)
        var at = index(of: first.id) ?? 0
        if let old = first.groupID, let last = tabs.lastIndex(where: { $0.groupID == old }) { at = last + 1 }
        at -= tabs[..<at].filter { ids.contains($0.id) }.count
        tabs.removeAll { ids.contains($0.id) }
        for i in taken.indices {
            taken[i].groupID = group.id
            taken[i].isPinned = nil
        }
        tabs.insert(contentsOf: taken, at: at)
        normalize()
        return group.id
    }

    /// Dropping a group on a tab or on another group. It never lands inside another group.
    mutating func moveGroup(_ groupID: UUID, onto targetID: UUID) {
        var order = sections
        guard let from = order.firstIndex(where: { $0.id == groupID }),
              let to = order.firstIndex(where: { section in section.id == targetID || section.tabs.contains { $0.id == targetID } }),
              from != to else { return }
        order.insert(order.remove(at: from), at: to)
        tabs = tabs.filter(\.pinned) + order.flatMap(\.tabs)
        normalize()
    }

    /// Above or below a loose tab or another group, or at the very end.
    mutating func moveGroup(_ groupID: UUID, beside targetID: UUID?, below: Bool) {
        var order = sections
        guard let from = order.firstIndex(where: { $0.id == groupID }) else { return }
        let group = order.remove(at: from)
        if let targetID {
            guard let to = order.firstIndex(where: { section in section.id == targetID || section.tabs.contains { $0.id == targetID } }) else { return }
            order.insert(group, at: below ? to + 1 : to)
        } else {
            order.append(group)
        }
        tabs = tabs.filter(\.pinned) + order.flatMap(\.tabs)
        normalize()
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
    /// nil is the top level.
    var folderID: UUID?
}

struct FavoriteFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var parentID: UUID?
}

/// A site that always opens in one workspace.
struct SiteRule: Codable, Identifiable, Equatable {
    var id = UUID()
    /// A host such as example.com, which covers its subdomains, or an IP address.
    var site: String
    var workspaceID: UUID

    /// The host in whatever was typed or pasted.
    static func host(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty, let host = URL(string: text.contains("://") ? text : "http://" + text)?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func covers(_ host: String) -> Bool {
        let host = host.lowercased(), isAddress = site.allSatisfy { $0.isNumber || $0 == "." }
        return host == site || (!isAddress && host.hasSuffix("." + site))
    }
}

enum DownloadPlace: String, Codable, CaseIterable { case lindero, folder, ask }

/// Folders that downloads can be sorted into.
enum FileKind: String {
    case pictures = "Pictures", videos = "Videos", music = "Music", documents = "Documents", archives = "Archives", apps = "Apps", other = "Other"

    init(name: String) {
        switch (name as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "svg", "tif", "tiff", "bmp", "avif", "raw", "rw2": self = .pictures
        case "mp4", "mov", "m4v", "mkv", "webm", "avi": self = .videos
        case "mp3", "m4a", "flac", "wav", "aac", "ogg", "opus": self = .music
        case "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "csv", "rtf", "epub", "json", "pages", "numbers", "key": self = .documents
        case "zip", "rar", "7z", "gz", "tar", "xz", "bz2": self = .archives
        case "ipa", "tipa", "exe", "msi", "dmg", "pkg", "apk", "deb", "rpm", "appimage": self = .apps
        default: self = .other
        }
    }
}

/// Buttons that can be shown in the top bar. All of them are in the menu too.
enum BarItem: String, CaseIterable, Identifiable {
    case extensions, closeTab, tabSearch, favorites, history, downloads, split, privateTab, screenshot, share, find, newTab, reopenTab, zoomIn, zoomOut, mobileSite, print, pageOnly

    static let standard: [BarItem] = [.extensions, .closeTab, .split, .favorites, .history, .downloads, .pageOnly]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .extensions: return "Extensions"
        case .closeTab: return "Close tab"
        case .tabSearch: return "Search tabs"
        case .privateTab: return "New private tab"
        case .screenshot: return "Screenshot"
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
        case .closeTab: return "xmark.square"
        case .tabSearch: return "rectangle.stack"
        case .privateTab: return "eyeglasses"
        case .screenshot: return "camera.viewfinder"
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
        guard url.scheme?.lowercased() == "lindero" else { return nil }
        // Redirect apps and shortcuts don't always escape the address, and then everything after url= belongs to it.
        let whole = url.absoluteString
        if let start = whole.range(of: "url=http", options: .caseInsensitive), whole[start.upperBound...].hasPrefix("://") || whole[start.upperBound...].hasPrefix("s://"),
           let target = URL(string: String(whole[whole.index(start.lowerBound, offsetBy: 4)...])), isWeb(target) { return target }
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
              let target = URL(string: value), isWeb(target) else { return nil }
        return target
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !(url.host() ?? "").isEmpty
    }
}

/// Something that was closed: a tab, a whole group, or a workspace.
struct ClosedTab: Codable, Equatable {
    /// Empty for groups and workspaces.
    var url: String
    var title: String
    var workspaceID: UUID
    /// Everything below is missing in what 0.5 and older saved.
    var tabs: [BrowserTab]?
    var homes: [TabHome]?
    var group: TabGroup?
    var workspace: Workspace?
    /// Where the workspace was in the list.
    var place: Int?

    /// Tab IDs in here, whose page histories have to be kept.
    var tabIDs: [UUID] { (tabs ?? workspace?.tabs ?? []).map(\.id) }
    /// For the list: how much comes back. nil for a single tab.
    var detail: String? {
        let count = (workspace?.tabs ?? tabs ?? []).filter { $0.url != nil }.count
        if workspace != nil { return count == 1 ? "Workspace, 1 tab" : "Workspace, \(count) tabs" }
        return group == nil ? nil : "Group, \(count) tabs"
    }
}

/// What a swipe from the edge of the screen does.
enum EdgeSwipe: String, CaseIterable {
    case tabs, back, forward, search, nothing

    var title: String {
        switch self {
        case .tabs: return "Show the tabs"
        case .back: return "Go back"
        case .forward: return "Go forward"
        case .search: return "Search tabs"
        case .nothing: return "Nothing"
        }
    }
}

/// What a swipe along the address bar does.
enum BarSwipe: String, CaseIterable {
    case nothing, tabs, workspaces

    var title: String {
        switch self {
        case .nothing: return "Nothing"
        case .tabs: return "Next or previous tab"
        case .workspaces: return "Next or previous workspace"
        }
    }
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
    var favoriteFolders: [FavoriteFolder]?
    var siteRules: [SiteRule]?
    /// false keeps what's typed from going to the search engine before Go is pressed.
    var asksForSuggestions: Bool?
    /// false stops the tab strip from opening under a mouse pointer.
    var opensOnHover: Bool?
    var downloadPlace: DownloadPlace?
    var sortsDownloads: Bool?
    var showsDownloadsWhenDone: Bool?
    /// What was chosen for a site's camera and microphone: "camera" or "microphone", a space, the host. true is allowed.
    var sitePermissions: [String: Bool]?
    /// How wide the tab strip is with names.
    var stripWidth: Double?
    /// The icons go away too, until they're asked for.
    var hidesStrip: Bool?
    var barAtBottom: Bool?
    /// The address bar makes room while scrolling down.
    var hidesBarOnScroll: Bool?
    /// The X on a half of a split closes its tab for good, as in Edge.
    var closesHalves: Bool?
    /// Plain text, like `barItems`.
    var leftSwipe: String?
    var rightSwipe: String?
    var barSwipe: String?

    var onLeftSwipe: EdgeSwipe { leftSwipe.flatMap(EdgeSwipe.init(rawValue:)) ?? .tabs }
    var onRightSwipe: EdgeSwipe { rightSwipe.flatMap(EdgeSwipe.init(rawValue:)) ?? .nothing }
    var onBarSwipe: BarSwipe { barSwipe.flatMap(BarSwipe.init(rawValue:)) ?? .nothing }

    var bar: [BarItem] {
        get { barItems?.compactMap(BarItem.init(rawValue:)) ?? BarItem.standard }
        set { barItems = newValue.map(\.rawValue) }
    }

    // MARK: Favorites

    func isFavorite(_ url: String) -> Bool { favorites?.contains { $0.url == url } ?? false }

    mutating func toggleFavorite(url: String, title: String) {
        if isFavorite(url) {
            favorites?.removeAll { $0.url == url }
        } else {
            favorites = (favorites ?? []) + [Favorite(url: url, title: title)]
        }
    }

    func favorites(in folder: UUID?) -> [Favorite] { (favorites ?? []).filter { $0.folderID == folder } }
    func folders(in folder: UUID?) -> [FavoriteFolder] { (favoriteFolders ?? []).filter { $0.parentID == folder } }

    @discardableResult
    mutating func addFolder(_ name: String, in parent: UUID?) -> UUID {
        let new = FavoriteFolder(name: name, parentID: parent)
        favoriteFolders = (favoriteFolders ?? []) + [new]
        return new.id
    }

    /// The folder itself and everything below it.
    func folderTree(_ id: UUID) -> Set<UUID> {
        var found: Set<UUID> = [id], next = [id]
        while let one = next.popLast() {
            for folder in folders(in: one) where found.insert(folder.id).inserted { next.append(folder.id) }
        }
        return found
    }

    mutating func removeFolder(_ id: UUID) {
        let gone = folderTree(id)
        favorites?.removeAll { $0.folderID.map(gone.contains) ?? false }
        favoriteFolders?.removeAll { gone.contains($0.id) }
    }

    /// Puts one folder's favorites in a new order. The others keep their places.
    mutating func orderFavorites(in folder: UUID?, _ ids: [UUID]) {
        guard let all = favorites else { return }
        var queue = ids.compactMap { id in all.first { $0.id == id && $0.folderID == folder } }
        guard queue.count == favorites(in: folder).count else { return }
        favorites = all.map { $0.folderID == folder ? queue.removeFirst() : $0 }
    }

    func favorites(matching text: String) -> [Favorite] {
        let words = text.lowercased().split(separator: " ")
        return (favorites ?? []).filter { item in words.allSatisfy { (item.title + " " + item.url).lowercased().contains($0) } }
    }

    // MARK: Sites with a workspace of their own

    func rule(for host: String) -> SiteRule? {
        siteRules?.filter { $0.covers(host) }.max { $0.site.count < $1.site.count }
    }

    /// nil if there is no rule, or if the site is already where it belongs.
    func workspaceWanted(for url: URL) -> UUID? {
        guard !active.hidden, let wanted = url.host().flatMap(rule(for:))?.workspaceID,
              wanted != activeWorkspaceID, workspaces.contains(where: { $0.id == wanted }) else { return nil }
        return wanted
    }

    /// nil removes the rule.
    mutating func setRule(for site: String, workspace: UUID?) {
        siteRules?.removeAll { $0.site == site }
        if let workspace { siteRules = (siteRules ?? []) + [SiteRule(site: site, workspaceID: workspace)] }
        if siteRules?.isEmpty == true { siteRules = nil }
    }

    /// What may be written to disk: everything but private workspaces.
    var withoutPrivate: BrowserState {
        guard workspaces.contains(where: \.hidden) else { return self }
        var copy = self
        copy.workspaces.removeAll(where: \.hidden)
        copy.normalize()
        return copy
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
        if workspaces.isEmpty {
            // Settings and favorites stay.
            let new = BrowserState()
            workspaces = new.workspaces
            activeWorkspaceID = new.activeWorkspaceID
        }
        if let rules = siteRules { siteRules = rules.filter { rule in workspaces.contains { $0.id == rule.workspaceID } } }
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

    static let closedLimit = 200

    /// Whole groups are remembered as one, other tabs one by one.
    mutating func closeTabs(_ ids: Set<UUID>, in workspaceID: UUID) {
        guard let w = workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        let before = workspaces[w]
        workspaces[w].closeTabs(ids)
        guard !before.hidden else { return }
        for section in before.pinnedItems.map(StripSection.item) + before.sections {
            let gone = section.tabs.filter { ids.contains($0.id) }
            var parts = gone.map { [$0] }, group: TabGroup?
            if case .group(let whole, _) = section, gone.count > 1, gone.count == section.tabs.count { parts = [gone]; group = whole }
            for part in parts {
                guard part.contains(where: { $0.url != nil }) else { continue }
                recentlyClosed.append(ClosedTab(url: group == nil ? part[0].url ?? "" : "", title: group?.name ?? part[0].name, workspaceID: workspaceID,
                                                tabs: part, homes: part.compactMap { before.home(of: $0.id, ignoring: ids) }, group: group))
            }
        }
        recentlyClosed = Array(recentlyClosed.suffix(Self.closedLimit))
    }

    mutating func reopenLastClosed() { reopenClosed(at: recentlyClosed.count - 1) }

    /// Puts it back where it was. Without its old workspace, the one on screen takes it.
    mutating func reopenClosed(at i: Int) {
        guard recentlyClosed.indices.contains(i) else { return }
        let closed = recentlyClosed.remove(at: i)
        if let workspace = closed.workspace {
            if !workspaces.contains(where: { $0.id == workspace.id }) { workspaces.insert(workspace, at: min(closed.place ?? workspaces.count, workspaces.count)) }
            activeWorkspaceID = workspace.id
            return
        }
        if workspaces.contains(where: { $0.id == closed.workspaceID && !$0.hidden }) { activeWorkspaceID = closed.workspaceID }
        guard var tabs = closed.tabs, let homes = closed.homes, tabs.count == homes.count else {
            let id = active.addTab(url: closed.url)
            updateTab(id) { $0.title = closed.title }
            return
        }
        // Something else may have brought the same tab back already, such as a backup.
        for t in tabs.indices where workspaces.contains(where: { $0.index(of: tabs[t].id) != nil }) { tabs[t].id = UUID() }
        active.bringBack(tabs, homes: homes)
        active.activeTabID = tabs[0].id
        if let group = active.tabs.first(where: { $0.id == tabs[0].id })?.groupID { active.updateGroup(group) { $0.isOpen = true } }
    }

    /// Pairs go along whole. Groups are left behind.
    mutating func moveTabs(_ ids: Set<UUID>, toWorkspace targetID: UUID) {
        guard let from = workspaces.firstIndex(where: { owner in owner.tabs.contains { ids.contains($0.id) } }),
              let to = workspaces.firstIndex(where: { $0.id == targetID }), from != to else { return }
        let pairs = (workspaces[from].pairs ?? []).filter { !ids.isDisjoint(with: $0.ids) }
        var tabs = workspaces[from].closeTabs(ids.union(pairs.flatMap(\.ids)))
        for i in tabs.indices { tabs[i].groupID = nil }
        workspaces[to].tabs += tabs
        workspaces[to].pairs = (workspaces[to].pairs ?? []) + pairs
        workspaces[to].normalize()
    }

    mutating func moveTab(_ id: UUID, toWorkspace targetID: UUID) { moveTabs([id], toWorkspace: targetID) }

    /// With its name, color and tabs.
    mutating func moveGroup(_ groupID: UUID, toWorkspace targetID: UUID) {
        guard let from = workspaces.firstIndex(where: { owner in owner.groups.contains { $0.id == groupID } }),
              let to = workspaces.firstIndex(where: { $0.id == targetID }), from != to,
              let group = workspaces[from].groups.first(where: { $0.id == groupID }) else { return }
        let members = Set(workspaces[from].tabs.filter { $0.groupID == groupID }.map(\.id))
        moveTabs(members, toWorkspace: targetID)
        workspaces[to].groups.append(group)
        for i in workspaces[to].tabs.indices where members.contains(workspaces[to].tabs[i].id) { workspaces[to].tabs[i].groupID = groupID }
        workspaces[to].normalize()
    }

    mutating func deleteWorkspace(_ id: UUID) {
        guard let at = workspaces.firstIndex(where: { $0.id == id }), !workspaces[at].isDefault else { return }
        let workspace = workspaces.remove(at: at)
        if !workspace.hidden, workspace.tabs.contains(where: { $0.url != nil }) {
            recentlyClosed.append(ClosedTab(url: "", title: workspace.name, workspaceID: id, workspace: workspace, place: at))
            recentlyClosed = Array(recentlyClosed.suffix(Self.closedLimit))
        }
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
    /// A favorite, or a folder when it has children.
    struct Bookmark: Codable, Equatable {
        var title: String
        var url: String?
        var children: [Bookmark]?
    }
    var kind: String
    var windows: [Window]
    var favorites: [Bookmark]?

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
            workspaces[at].pairs = nil
            workspaces[at].groups = window.groups.compactMap { groups[$0.id] }
            workspaces[at].activeTabID = usable.firstIndex { $0.active == true }.map { tabs[$0].id } ?? tabs[0].id
            workspaces[at].normalize()
            result.workspaces += 1
            result.tabs += tabs.count
        }
        if let favorites = export.favorites { add(favorites) }
        return result
    }

    /// They get a folder of their own, so importing again replaces them and never touches the ones made here.
    private mutating func add(_ bookmarks: [EdgeExport.Bookmark]) {
        let name = "From Edge"
        if let old = folders(in: nil).first(where: { $0.name == name }) { removeFolder(old.id) }
        add(bookmarks, to: addFolder(name, in: nil))
    }

    private mutating func add(_ list: [EdgeExport.Bookmark], to folder: UUID) {
        for item in list {
            if let children = item.children {
                if !children.isEmpty { add(children, to: addFolder(item.title.isEmpty ? "Folder" : item.title, in: folder)) }
            } else if let url = item.url, url.hasPrefix("http://") || url.hasPrefix("https://") {
                favorites = (favorites ?? []) + [Favorite(url: url, title: item.title.isEmpty ? url : item.title, folderID: folder)]
            }
        }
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

// MARK: - Address bar suggestions

struct Suggestion: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Words from the search engine.
        case search
        case favorite, history
        case tab(UUID, workspace: String)
    }
    var kind: Kind
    var title: String
    /// An address, or the words to search for.
    var text: String

    var id: String {
        if case .tab(let id, _) = kind { return id.uuidString }
        return "\(kind) \(text)"
    }
}

enum Suggestions {
    /// Open tabs, favorites and history that have every typed word. Best first, each address once.
    static func local(_ typed: String, state: BrowserState, history: History, limit: Int = 6) -> [Suggestion] {
        let text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return [] }

        /// Higher is better, nil is no match.
        func score(_ title: String, _ url: String) -> Int? {
            let title = title.lowercased(), plain = bare(url)
            guard words.allSatisfy({ title.contains($0) || plain.contains($0) }) else { return nil }
            if plain.hasPrefix(text) { return 3 }
            if title.hasPrefix(text) || title.contains(" " + text) { return 2 }
            return 1
        }

        var found: [(Suggestion, Int)] = []
        var seen = Set<String>()
        for workspace in state.workspaces where workspace.hidden == state.active.hidden {
            for tab in workspace.tabs where tab.id != state.active.activeTabID {
                guard let url = tab.url, let points = score(tab.name, url), seen.insert(bare(url)).inserted else { continue }
                found.append((Suggestion(kind: .tab(tab.id, workspace: workspace.name), title: tab.name, text: url), points * 10 + 6))
            }
        }
        for item in state.favorites ?? [] {
            guard let points = score(item.title, item.url), seen.insert(bare(item.url)).inserted else { continue }
            found.append((Suggestion(kind: .favorite, title: item.title, text: item.url), points * 10 + 5))
        }
        // A page visited on several days counts for more.
        var days: [String: Int] = [:]
        for visit in history.visits { days[visit.url, default: 0] += 1 }
        for visit in history.visits {
            guard let points = score(visit.title, visit.url), seen.insert(bare(visit.url)).inserted else { continue }
            found.append((Suggestion(kind: .history, title: visit.title, text: visit.url), points * 10 + min(days[visit.url] ?? 1, 5)))
        }
        // Equals stay in order, so newer history is in front.
        return found.enumerated().sorted { ($0.element.1, $1.offset) > ($1.element.1, $0.offset) }.prefix(limit).map(\.element.0)
    }

    /// An address the way people type it.
    static func bare(_ url: String) -> String {
        var text = url.lowercased()
        for start in ["https://", "http://", "www."] where text.hasPrefix(start) { text.removeFirst(start.count) }
        return text.hasSuffix("/") ? String(text.dropLast()) : text
    }

    /// Where a search engine answers with suggestions. All four use the same form.
    static func address(for typed: String, engine: SearchEngine) -> URL? {
        let base: String
        switch engine {
        case .google: base = "https://suggestqueries.google.com/complete/search?client=firefox&q="
        case .bing: base = "https://api.bing.com/osjson.aspx?query="
        case .duckDuckGo: base = "https://duckduckgo.com/ac/?type=list&q="
        case .brave: base = "https://search.brave.com/api/suggest?q="
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return typed.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URL(string: base + $0) }
    }

    /// ["typed", ["first", "second", …], …]
    static func words(in data: Data) -> [String] {
        // Google may answer in Latin-1 for this client.
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        guard let all = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any], all.count > 1 else { return [] }
        return all[1] as? [String] ?? []
    }
}
