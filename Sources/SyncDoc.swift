import CryptoKit
import Foundation

// What is synced, and the rules for it. edge-extension/sync-core.js has the same rules in JavaScript,
// and Tests/sync-vectors.json checks that both agree. Only Foundation and CryptoKit, so it can be tested without an iPad.

/// Workspaces, groups and tabs as separate records. Each has the time it was last changed, and the newest wins.
struct SyncDoc: Codable, Equatable {
    struct Space: Codable, Equatable {
        /// Name, color (a name or #rrggbb) and icon.
        var n: String
        var c: String?
        var i: String?
        /// When it was changed, in milliseconds.
        var m: Double
        /// Deleted.
        var d: Bool?
    }
    struct Group: Codable, Equatable {
        var w: String
        var n: String
        var c: String
        var m: Double
    }
    struct Tab: Codable, Equatable {
        var w: String
        var u: String
        var n: String
        var g: String?
        var p: Bool?
        /// Its place: tabs are sorted by this.
        var o: Double
        var m: Double
        /// When it was opened, or opened again after being closed.
        var b: Double
        /// When it was last known to be open in Edge. Before `b` means a PC still has to open it.
        var e: Double?
        var d: Bool?
    }
    var v = 1
    var w: [String: Space] = [:]
    var g: [String: Group] = [:]
    var t: [String: Tab] = [:]

    var newest: Double { max(w.values.map(\.m).max() ?? 0, g.values.map(\.m).max() ?? 0, t.values.map(\.m).max() ?? 0) }

    /// The same result whichever side asks. Nothing that only one side has is lost.
    static func merge(_ a: SyncDoc, _ b: SyncDoc) -> SyncDoc {
        var result = a
        result.v = max(a.v, b.v)
        for (id, other) in b.w {
            guard let mine = a.w[id] else { result.w[id] = other; continue }
            result.w[id] = wins(mine.m, other.m, [mine.d == true ? "1" : "0", mine.n], [other.d == true ? "1" : "0", other.n]) ? mine : other
        }
        for (id, other) in b.g {
            guard let mine = a.g[id] else { result.g[id] = other; continue }
            result.g[id] = wins(mine.m, other.m, [mine.n, mine.c], [other.n, other.c]) ? mine : other
        }
        for (id, other) in b.t {
            guard let mine = a.t[id] else { result.t[id] = other; continue }
            var best = wins(mine.m, other.m, [mine.d == true ? "1" : "0", mine.u, mine.n], [other.d == true ? "1" : "0", other.u, other.n]) ? mine : other
            // Edge having opened it isn't a change, and must not be forgotten by one.
            if mine.e != nil || other.e != nil { best.e = max(mine.e ?? 0, other.e ?? 0) }
            result.t[id] = best
        }
        return result
    }

    private static func wins(_ mine: Double, _ other: Double, _ myText: [String], _ otherText: [String]) -> Bool {
        if mine != other { return mine > other }
        return !myText.joined(separator: "|").utf16.lexicographicallyPrecedes(otherText.joined(separator: "|").utf16)
    }

    /// Closed things are remembered for a month, so a device that was off that long still hears about them.
    mutating func forgetOld(now: Double) {
        let limit = now - 30 * 86_400_000
        t = t.filter { !($0.value.d == true && $0.value.m < limit) }
        w = w.filter { !($0.value.d == true && $0.value.m < limit) }
        t = t.filter { w[$0.value.w] != nil }
        let used = Set(t.values.compactMap(\.g))
        g = g.filter { used.contains($0.key) || $0.value.m >= limit }
    }

    /// Open tabs of a workspace, in order.
    func openTabs(in space: String) -> [(id: String, tab: Tab)] {
        t.filter { $0.value.w == space && $0.value.d != true }.map { (id: $0.key, tab: $0.value) }
            .sorted { $0.tab.o != $1.tab.o ? $0.tab.o < $1.tab.o : $0.id.utf16.lexicographicallyPrecedes($1.id.utf16) }
    }

    /// A place right after another tab, or at the top.
    func place(after previous: String?, in space: String, except: Set<String>) -> Double {
        let low = previous.flatMap { t[$0]?.o }
        let others = t.filter { $0.value.w == space && $0.value.d != true && !except.contains($0.key) }.map(\.value.o)
        guard let low else { return (others.min() ?? 2048) - 1024 }
        guard let high = others.filter({ $0 > low }).min() else { return low + 1024 }
        return (low + high) / 2
    }
}

/// The longest run of things that kept their order, so only what really moved counts as moved.
func keptInOrder(_ old: [String], _ new: [String]) -> Set<String> {
    let places = Dictionary(old.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    let list = new.compactMap { id in places[id].map { (id, $0) } }
    var best = Array(repeating: 1, count: list.count), from = Array(repeating: -1, count: list.count)
    for i in list.indices { for j in 0..<i where list[j].1 < list[i].1 && best[j] + 1 > best[i] { best[i] = best[j] + 1; from[i] = j } }
    var at = best.indices.max { best[$0] < best[$1] } ?? -1
    var result = Set<String>()
    while at >= 0 { result.insert(list[at].0); at = from[at] }
    return result
}

/// What this iPad and the doc agreed on last time. Whatever differs from it now was changed here.
struct SyncShadow: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var w: String
        var u: String
        var g: String?
        var p: Bool?
    }
    struct Group: Codable, Equatable { var n: String; var c: String }
    struct Space: Codable, Equatable { var n: String; var c: String; var i: String }
    var spaces: [String: Space] = [:]
    var groups: [String: Group] = [:]
    var tabs: [String: Tab] = [:]
    var order: [String: [String]] = [:]

    /// `aliases` are addresses that a page moved to by itself while opening. Those count as the address it was opened with.
    init(_ state: BrowserState, aliases: [String: SyncAlias] = [:]) {
        for workspace in state.workspaces where workspace.isSynced {
            let w = workspace.id.syncID
            spaces[w] = Space(n: workspace.name, c: workspace.customColor.map { String(format: "#%06x", $0) } ?? workspace.color.rawValue, i: workspace.icon)
            for group in workspace.groups { groups[group.id.syncID] = Group(n: group.name, c: group.color.rawValue) }
            for tab in workspace.tabs {
                guard let url = tab.url, SyncDoc.isPage(url) else { continue }
                let id = tab.id.syncID
                let shown = aliases[id].flatMap { $0.here == url ? $0.synced : nil } ?? url
                tabs[id] = Tab(w: w, u: shown, g: tab.groupID?.syncID, p: tab.pinned ? true : nil)
                order[w, default: []].append(id)
            }
        }
    }
    init() {}
}

struct SyncAlias: Codable, Equatable { var synced: String; var here: String }

extension UUID { var syncID: String { uuidString.lowercased() } }

extension Workspace {
    /// The default window and private tabs stay on the iPad.
    var isSynced: Bool { !isDefault && !hidden }
}

extension SyncDoc {
    static func isPage(_ url: String) -> Bool { url.hasPrefix("http://") || url.hasPrefix("https://") }

    /// So many tabs went at once that it may be a mistake.
    struct TooManyClosed: Error { var count: Int }

    /// Writes down what changed on this iPad since last time.
    mutating func absorb(_ state: BrowserState, since shadow: SyncShadow, aliases: [String: SyncAlias] = [:], now time: Double, force: Bool = false) throws {
        let current = SyncShadow(state, aliases: aliases), now = max(time, newest + 1)
        for (w, old) in shadow.order where current.spaces[w] != nil {
            let gone = old.filter { current.tabs[$0] == nil }.count
            if !force, gone >= 10, gone * 2 > old.count { throw TooManyClosed(count: gone) }
        }
        for (id, space) in current.spaces where shadow.spaces[id] != space || self.w[id] == nil {
            self.w[id] = Space(n: space.n, c: space.c, i: space.i, m: now)
        }
        for id in shadow.spaces.keys where current.spaces[id] == nil {
            self.w[id]?.d = true
            self.w[id]?.m = now
        }
        for (id, group) in current.groups where shadow.groups[id] != group || g[id] == nil {
            guard let owner = current.tabs.values.first(where: { $0.g == id })?.w else { continue }
            g[id] = Group(w: owner, n: group.n, c: group.c, m: now)
        }
        let titles = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.id.syncID, $0.title) }, uniquingKeysWith: { first, _ in first })
        for (w, ids) in current.order {
            let kept = keptInOrder(shadow.order[w] ?? [], ids)
            var placed = Set(ids).subtracting(kept)
            for (at, id) in ids.enumerated() {
                let tab = current.tabs[id]!, old = shadow.tabs[id], moved = !kept.contains(id)
                // Unchanged here but closed elsewhere stays closed.
                guard old != tab || moved || t[id] == nil else { continue }
                // In another workspace it has to be opened there, as if it were new.
                let isBack = t[id] == nil || t[id]?.d == true || t[id]?.w != w
                let order = moved || t[id] == nil ? place(after: at == 0 ? nil : ids[at - 1], in: w, except: placed) : t[id]!.o
                placed.remove(id)
                t[id] = Tab(w: w, u: tab.u, n: titles[id] ?? tab.u, g: tab.g, p: tab.p, o: order, m: now, b: isBack ? now : t[id]?.b ?? now, e: t[id]?.e)
            }
        }
        for (id, old) in shadow.tabs where current.tabs[id] == nil && current.spaces[old.w] != nil {
            t[id]?.d = true
            t[id]?.m = now
        }
    }

    /// Makes the workspaces on this iPad match. Returns the tabs that got another address.
    func apply(to state: inout BrowserState, aliases: [String: SyncAlias] = [:]) -> Set<UUID> {
        var changed = Set<UUID>()
        for workspace in state.workspaces where workspace.isSynced {
            let w = workspace.id.syncID
            if self.w[w]?.d == true { state.deleteWorkspace(workspace.id); continue }
            let gone = Set(workspace.tabs.filter { tab in
                guard let url = tab.url, Self.isPage(url) else { return false }
                let record = t[tab.id.syncID]
                return record == nil || record?.d == true || record?.w != w
            }.map(\.id))
            // Moved to another workspace isn't closed.
            let moved = gone.filter { id in t[id.syncID].map { $0.d != true && self.w[$0.w]?.d != true && self.w[$0.w] != nil } ?? false }
            if !gone.subtracting(moved).isEmpty { state.closeTabs(gone.subtracting(moved), in: workspace.id) }
        }
        let known = Dictionary(state.workspaces.flatMap(\.tabs).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for (key, space) in w.sorted(by: { $0.value.m < $1.value.m }) where space.d != true {
            guard let id = UUID(uuidString: key) else { continue }
            let open = openTabs(in: key)
            if !state.workspaces.contains(where: { $0.id == id }) {
                guard !open.isEmpty else { continue }
                var new = Workspace(name: space.n, color: .slate, icon: "square.grid.2x2.fill")
                new.id = id
                state.workspaces.append(new)
            }
            let at = state.workspaces.firstIndex { $0.id == id }!
            var workspace = state.workspaces[at]
            guard workspace.isSynced else { continue }
            workspace.name = space.n
            if let icon = space.i { workspace.icon = icon }
            if let color = space.c {
                if let named = WorkspaceColor(rawValue: color) { workspace.color = named; workspace.customColor = nil }
                else if color.hasPrefix("#"), let number = UInt32(color.dropFirst(), radix: 16) { workspace.customColor = number }
            }
            var groups: [TabGroup] = []
            for groupKey in Set(open.compactMap(\.tab.g)) {
                guard let record = g[groupKey], let groupID = UUID(uuidString: groupKey) else { continue }
                let isOpen = workspace.groups.first { $0.id == groupID }?.isOpen ?? false
                groups.append(TabGroup(id: groupID, name: record.n, color: GroupColor(rawValue: record.c) ?? .grey, isOpen: isOpen))
            }
            workspace.groups = groups

            let synced: [BrowserTab] = open.compactMap { key, record in
                guard let tabID = UUID(uuidString: key) else { return nil }
                var tab = known[tabID] ?? BrowserTab(id: tabID, title: record.n.isEmpty ? record.u : record.n, url: record.u)
                let isAlias = aliases[key].map { $0.synced == record.u && $0.here == tab.url } ?? false
                if tab.url != record.u, !isAlias {
                    tab.url = record.u
                    tab.title = record.n.isEmpty ? record.u : record.n
                    changed.insert(tabID)
                }
                tab.groupID = record.g.flatMap(UUID.init(uuidString:))
                tab.isPinned = record.p == true ? true : nil
                return tab
            }
            // Tabs that only this iPad has, such as an empty one, keep their place behind the same tab.
            let ids = Set(synced.map(\.id))
            var result = synced, previous: UUID?
            for tab in workspace.tabs {
                if !ids.contains(tab.id), !(tab.url.map(Self.isPage) ?? false) {
                    let place = previous.flatMap { p in result.firstIndex { $0.id == p } }.map { $0 + 1 } ?? 0
                    result.insert(tab, at: place)
                }
                previous = tab.id
            }
            // The first tab of a new workspace is an empty one that nobody asked for.
            if synced.count > 0, known[workspace.activeTabID] == nil, !ids.contains(workspace.activeTabID) { result.removeAll { $0.id == workspace.activeTabID } }
            workspace.tabs = result
            workspace.normalize()
            state.workspaces[at] = workspace
        }
        state.normalize()
        return changed
    }
}

extension BrowserState {
    /// Before the first sync: workspaces with the same name become the same workspace, and pages that both have the same tab.
    /// Returns the tabs that got another ID, old to new.
    mutating func join(_ doc: SyncDoc, keepsMine: Bool) -> [UUID: UUID] {
        var renamed: [UUID: UUID] = [:]
        for (key, space) in doc.w.sorted(by: { $0.key < $1.key }) where space.d != true {
            guard let new = UUID(uuidString: key), !workspaces.contains(where: { $0.id == new }),
                  let w = workspaces.firstIndex(where: { $0.isSynced && doc.w[$0.id.syncID] == nil && $0.name.caseInsensitiveCompare(space.n) == .orderedSame }) else { continue }
            let old = workspaces[w].id
            var theirs = doc.openTabs(in: key), ids: [UUID: UUID] = [:]
            for tab in workspaces[w].tabs {
                guard let at = theirs.firstIndex(where: { $0.tab.u == tab.url }), let id = UUID(uuidString: theirs[at].id) else { continue }
                theirs.remove(at: at)
                ids[tab.id] = id
            }
            if !keepsMine {
                let extra = workspaces[w].tabs.filter { ids[$0.id] == nil && SyncDoc.isPage($0.url ?? "") }.map(\.id)
                if !extra.isEmpty { closeTabs(Set(extra), in: old) }
            }
            func swap(_ id: UUID) -> UUID { ids[id] ?? id }
            // Groups with the same name become one.
            for groupKey in Set(doc.openTabs(in: key).compactMap(\.tab.g)) {
                guard let record = doc.g[groupKey], let newGroup = UUID(uuidString: groupKey),
                      let g = workspaces[w].groups.firstIndex(where: { $0.name == record.n }) else { continue }
                let oldGroup = workspaces[w].groups[g].id
                workspaces[w].groups[g].id = newGroup
                for t in workspaces[w].tabs.indices where workspaces[w].tabs[t].groupID == oldGroup { workspaces[w].tabs[t].groupID = newGroup }
            }
            workspaces[w].id = new
            for t in workspaces[w].tabs.indices { workspaces[w].tabs[t].id = swap(workspaces[w].tabs[t].id) }
            workspaces[w].activeTabID = swap(workspaces[w].activeTabID)
            workspaces[w].pairs = workspaces[w].pairs?.map { pair in
                var pair = pair
                pair.first = swap(pair.first)
                pair.second = swap(pair.second)
                pair.guest = pair.guest.map(swap)
                return pair
            }
            if activeWorkspaceID == old { activeWorkspaceID = new }
            for i in (siteRules ?? []).indices where siteRules![i].workspaceID == old { siteRules![i].workspaceID = new }
            for i in recentlyClosed.indices where recentlyClosed[i].workspaceID == old { recentlyClosed[i].workspaceID = new }
            renamed.merge(ids) { $1 }
        }
        normalize()
        return renamed
    }
}

/// The code that connects devices: where the server is, and the secret that only the devices know.
struct SyncCode: Equatable {
    var servers: [String]
    var secret: Data

    static let start = "lindero-sync:"

    private struct Inside: Codable { var s: [String]; var k: String }

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(Self.start), let data = Data(urlSafe: String(text.dropFirst(Self.start.count))),
              let inside = try? JSONDecoder().decode(Inside.self, from: data), let secret = Data(urlSafe: inside.k), secret.count == 32,
              !inside.s.isEmpty, inside.s.allSatisfy(SyncDoc.isPage) else { return nil }
        servers = inside.s
        self.secret = secret
    }

    init?(servers: [String], secret: Data) {
        guard secret.count == 32, !servers.isEmpty, servers.allSatisfy({ SyncDoc.isPage($0) && URL(string: $0)?.host() != nil }) else { return nil }
        self.servers = servers
        self.secret = secret
    }

    var text: String { Self.start + ((try? JSONEncoder().encode(Inside(s: servers, k: secret.urlSafe)))?.urlSafe ?? "") }

    private func key(for use: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(), info: Data(use.utf8), outputByteCount: 32)
    }

    /// Shows the server that this device belongs to the account. It says nothing about the secret.
    var token: String { key(for: "lindero token v1").withUnsafeBytes { Data($0) }.urlSafe }

    func lock(_ doc: SyncDoc) throws -> String {
        let plain = try JSONEncoder().encode(doc)
        return try AES.GCM.seal(plain, using: key(for: "lindero data v1")).combined!.base64EncodedString()
    }

    func open(_ text: String) throws -> SyncDoc {
        guard let data = Data(base64Encoded: text) else { throw CocoaError(.coderReadCorrupt) }
        return try JSONDecoder().decode(SyncDoc.self, from: AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(for: "lindero data v1")))
    }
}

extension Data {
    init?(urlSafe text: String) {
        var plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while plain.count % 4 != 0 { plain += "=" }
        self.init(base64Encoded: plain)
    }
    var urlSafe: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
