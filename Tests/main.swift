import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if !ok { failures += 1; print("FAILED line \(line): \(what)") }
}

// Addresses
func address(_ text: String) -> String { AddressParser.url(for: text, engine: .google)?.absoluteString ?? "nil" }
let search = "https://www.google.com/search?q="
check(address("example.com") == "https://example.com", "plain host")
check(address(" example.com/a?b=c ") == "https://example.com/a?b=c", "path and spaces around")
check(address("192.168.1.10:8096/web") == "http://192.168.1.10:8096/web", "LAN address")
check(address("server:8080") == "http://server:8080", "one word with a port")
check(address("nas.local") == "http://nas.local", "local name")
check(address("https://a.b/c") == "https://a.b/c", "full address")
check(address("cats and dogs") == search + "cats%20and%20dogs", "search")
check(address("c++") == search + "c%2B%2B", "plus signs survive")
check(address("3.5") == search + "3.5", "number is a search")
check(address("sonarr") == search + "sonarr", "one word is a search")
check(address("me@example.com") == search + "me%40example.com", "email is a search")
check(address("   ") == "nil", "empty")

// Tabs and groups
var w = Workspace(name: "Test", color: .green, icon: "star")
let a = w.tabs[0].id
let b = w.addTab(url: "https://b.example")
let c = w.addTab(url: "https://c.example")
let d = w.addTab(url: "https://d.example")
check(w.activeTabID == d, "new tab becomes active")
let g = w.makeGroup(with: [b], name: "G", color: .blue)!
w.moveTab(d, toGroup: g)
check(w.tabs.map(\.id) == [a, b, d, c], "a group stays together")
check(w.sections.count == 3, "loose, group, loose")
let e = w.addTab(url: "https://e.example", after: b, activate: false)
check(w.tabs.map(\.id) == [a, b, e, d, c] && w.tabs[2].groupID == g, "links open next to their tab, in its group")
check(w.activeTabID == d, "background tab does not take over")
w.closeTabs([d])
check(w.activeTabID == c, "next tab after closing")
w.closeTabs([c])
check(w.activeTabID == e, "previous tab when there is no next one")
w.moveTab(a, onto: e)
check(w.tabs.map(\.id) == [b, e, a] && w.tabs[2].groupID == g, "moving down lands after, in the group")
w.moveTab(a, onto: b)
check(w.tabs.map(\.id) == [a, b, e], "moving up lands before")
let g2 = w.makeGroup(with: [b], name: "H", color: .red)!
check(w.tabs.map(\.id) == [a, e, b] && w.groups.count == 2, "new group from the middle of another")
w.ungroup(g)
check(w.groups.map(\.id) == [g2] && w.tabs.count == 3, "ungroup keeps the tabs")
w.closeTabs([b])
check(w.groups.isEmpty, "empty groups go away")
w.closeTabs(Set(w.tabs.map(\.id)))
check(w.tabs.count == 1 && w.tabs[0].url == nil && w.activeTabID == w.tabs[0].id, "closing everything leaves a new tab")

// Workspaces
var s = BrowserState()
let home = s.workspaces[0].id
s.deleteWorkspace(home)
check(s.workspaces.count == 1, "default window can't be deleted")
let other = Workspace(name: "Other", color: .slate, icon: "bolt")
s.workspaces.append(other)
let moved = s.active.addTab(url: "https://moved.example")
s.moveTab(moved, toWorkspace: other.id)
check(s.workspaces[1].index(of: moved) != nil && s.active.index(of: moved) == nil, "tab moves between workspaces")
s.closeTabs([moved], in: other.id)
check(s.recentlyClosed.count == 1, "closed tab remembered")
s.reopenLastClosed()
check(s.activeWorkspaceID == other.id && s.active.activeTab?.url == "https://moved.example", "reopen goes back to its workspace")
let copy = try JSONDecoder().decode(BrowserState.self, from: JSONEncoder().encode(s))
check(copy == s, "saving and loading keeps everything")
s.deleteWorkspace(other.id)
check(s.activeWorkspaceID == home, "deleting the active workspace goes back to the default window")

// Emoji
check(Emoji.last(in: "a\u{1F600}b") == "\u{1F600}", "plain emoji")
check(Emoji.last(in: "\u{2764}\u{FE0F}") == "\u{2764}\u{FE0F}", "heart")
check(Emoji.last(in: "\u{1F1F2}\u{1F1FD}") == "\u{1F1F2}\u{1F1FD}", "flag")
check(Emoji.last(in: "\u{1F468}\u{200D}\u{1F4BB}") == "\u{1F468}\u{200D}\u{1F4BB}", "joined emoji stays whole")
check(Emoji.last(in: "abc 123 #") == nil, "text and digits are not emoji")

// A file saved by 0.1 must open in every later version: losing tabs on an update is the worst bug this app can have.
let old = try JSONDecoder().decode(BrowserState.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/state.json")))
check(old.workspaces.first?.tabs.count == 3 && old.workspaces.first?.groups.count == 1, "0.1 save opens")

// History
var h = History()
let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
h.add(url: "https://a.example", title: "Apple pie", date: noon.addingTimeInterval(-86400))
h.add(url: "https://b.example", title: "", date: noon)
h.add(url: "https://a.example", title: "Apple pie", date: noon.addingTimeInterval(60))
h.add(url: "https://b.example", title: "", date: noon.addingTimeInterval(120))
h.add(url: "about:blank", title: "", date: noon)
check(h.visits.map(\.url) == ["https://b.example", "https://a.example", "https://a.example"], "once per day, newest first")
h.rename(url: "https://b.example", title: "Bread")
check(h.visits[0].title == "Bread", "late title")
check(h.matching("pie apple").count == 2 && h.matching("b.example bread").count == 1, "search")
h.clear(since: noon)
check(h.visits.count == 1, "clearing today keeps yesterday")

// Links from other apps
func external(_ text: String) -> String { ExternalLink.webAddress(in: URL(string: text)!)?.absoluteString ?? "nil" }
check(external("https://a.example/x?y=1") == "https://a.example/x?y=1", "web link")
check(external("lindero://open?url=https%3A%2F%2Fa.example%2Fx%3Fy%3D1%26z%3D2") == "https://a.example/x?y=1&z=2", "own scheme")
check(external("lindero://open?url=javascript%3Aalert(1)") == "nil", "only web links get in")
check(external("lindero://open") == "nil", "nothing to open")

// Favorites and the top bar
var f = BrowserState()
f.toggleFavorite(url: "https://a.example", title: "A")
check(f.isFavorite("https://a.example"), "favorite added")
f.toggleFavorite(url: "https://a.example", title: "A")
check(!f.isFavorite("https://a.example"), "favorite removed")
check(f.bar == BarItem.standard, "standard buttons")
f.barItems = ["history", "fromTheFuture"]
check(f.bar == [.history], "unknown buttons are skipped")

// Split screen
var p = Workspace(name: "Split", color: .blue, icon: "star")
let p1 = p.tabs[0].id
let p2 = p.addTab(url: "https://two.example")
let p3 = p.addTab(url: "https://three.example")
p.openSplit(p1, p2)
check(p.visibleTabIDs == [p1, p2] && p.activeTabID == p2, "both halves show")
p.activeTabID = p3
check(p.visibleTabIDs == [p3], "another tab shows alone")
p.activeTabID = p1
check(p.visibleTabIDs == [p1, p2], "going back to a half shows both")
p.closeTabs([p2])
check(p.pairs == nil && p.visibleTabIDs == [p.activeTabID], "closing a half ends the split")

// Pairs: one row in the strip, moved and closed as a whole
var q = Workspace(name: "Pairs", color: .blue, icon: "star")
let q0 = q.tabs[0].id
let q1 = q.addTab(url: "https://one.example"), q2 = q.addTab(url: "https://two.example"), q3 = q.addTab(url: "https://three.example")
q.openSplit(q3, q1)
check(q.tabs.map(\.id) == [q0, q2, q3, q1] && q.sections.count == 3, "the second half stands right after the first")
q.moveTab(q1, onto: q0)
check(q.tabs.map(\.id) == [q3, q1, q0, q2], "a pair moves whole, up")
q.moveTab(q3, onto: q2)
check(q.tabs.map(\.id) == [q0, q2, q3, q1], "and down")
q.moveTab(q0, onto: q1)
check(q.tabs.map(\.id) == [q2, q3, q1, q0], "nothing lands inside a pair")
let qg = q.makeGroup(with: [q1], name: "G", color: .red)!
check(q.tabs.filter { $0.groupID == qg }.map(\.id) == [q3, q1], "a pair is grouped whole")
q.updatePair(of: q3) { $0.sendsLinks = true; ($0.first, $0.second) = ($0.second, $0.first) }
check(q.visibleTabIDs == [q1, q3] && q.tabs.filter { $0.groupID == qg }.map(\.id) == [q1, q3], "swapped")
q.activeTabID = q3
q.closeTabs([q3])
check(q.activeTabID == q1 && q.pairs == nil && q.tabs.contains { $0.id == q1 }, "closing a half shows the other one")
let empty = q.addTab(url: nil, after: q1, activate: true)
q.openSplit(q1, empty)
q.fillHalf(empty, with: q2)
check(q.visibleTabIDs == [q1, q2] && q.index(of: empty) == nil && q.activeTabID == q2, "an open tab fills the empty half")
q.separate(q2)
check(q.pairs == nil && q.tabs.count == 3, "separated tabs stay")
var older = Workspace(name: "0.4", color: .blue, icon: "star")
let o1 = older.tabs[0].id, o2 = older.addTab(url: "https://x.example")
older.split = [o1, o2]
older.splitShare = 0.3
older.normalize()
check(older.pairs == [TabPair(first: o1, second: o2, share: 0.3)] && older.split == nil, "a split saved by 0.4")

// Pinned tabs
var n = Workspace(name: "Pins", color: .blue, icon: "star")
let n0 = n.tabs[0].id, n1 = n.addTab(url: "https://one.example"), n2 = n.addTab(url: "https://one.example"), n3 = n.addTab(url: "https://one.example")
let ng = n.makeGroup(with: [n2, n3], name: "G", color: .red)!
n.setPinned(n2, true)
check(n.tabs.map(\.id) == [n2, n0, n1, n3] && n.tabs[0].groupID == nil && n.groups.count == 1, "pinned tabs are first and leave their group")
check(n.pinnedItems.count == 1 && n.sections.count == 3, "and have a place of their own")
n.activeTabID = n0
check(n.duplicates == [n1, n3], "the pinned one of the duplicates is kept")
check(n.below(n0) == [n1, n3] && n.below(n2) == [n0, n1, n3], "below")
n.moveTab(n1, onto: n2)
check(n.tabs[1].id == n1 || n.tabs[0].id == n1, "dropped among the pinned")
check(n.tabs.filter(\.pinned).count == 2, "and pinned by that")
n.setPinned(n2, false)
check(n.tabs.first { !$0.pinned }?.id == n2, "unpinned goes to the top of the rest")
n.moveTabs([n0, n2], toGroup: ng)
check(n.tabs.filter { $0.groupID == ng }.count == 3, "several into a group")

// Groups move whole
var m = Workspace(name: "Groups", color: .blue, icon: "star")
let m0 = m.tabs[0].id, m1 = m.addTab(url: "https://1.example"), m2 = m.addTab(url: "https://2.example"), m3 = m.addTab(url: "https://3.example")
let mg = m.makeGroup(with: [m1], name: "A", color: .red)!, mh = m.makeGroup(with: [m3], name: "B", color: .blue)!
m.moveGroup(mh, onto: m1)
check(m.tabs.map(\.id) == [m0, m3, m1, m2] && m.groups.count == 2, "in front of a group, never inside it")
m.moveGroup(mg, onto: m2)
check(m.tabs.map(\.id) == [m0, m3, m2, m1], "past a tab")
var two = BrowserState()
two.workspaces = [m, Workspace(name: "Target", color: .red, icon: "star")]
two.activeWorkspaceID = m.id
two.moveGroup(mg, toWorkspace: two.workspaces[1].id)
check(two.workspaces[1].groups.map(\.name) == ["A"] && two.workspaces[1].tabs.last?.id == m1 && two.workspaces[1].tabs.last?.groupID == mg, "to another workspace with its name")
check(two.workspaces[0].groups.map(\.id) == [mh], "and gone from the first")

// Private workspaces are never written down
var v = BrowserState()
var secret = Workspace(name: "Private", color: .purple, icon: "star")
secret.isPrivate = true
v.workspaces.append(secret)
v.activeWorkspaceID = secret.id
let hiddenTab = v.active.addTab(url: "https://secret.example")
check(v.withoutPrivate.workspaces.count == 1 && v.withoutPrivate.activeWorkspaceID == v.workspaces[0].id, "left out of saves")
v.closeTabs([hiddenTab], in: secret.id)
check(v.recentlyClosed.isEmpty, "and of the closed tabs")

// Favorites in folders
var k = BrowserState()
let outer = k.addFolder("Outer", in: nil), inner = k.addFolder("Inner", in: outer)
k.favorites = [Favorite(url: "https://1.example", title: "One"), Favorite(url: "https://2.example", title: "Two", folderID: inner), Favorite(url: "https://3.example", title: "Three")]
k.orderFavorites(in: nil, k.favorites(in: nil).reversed().map(\.id))
check(k.favorites!.map(\.title) == ["Three", "Two", "One"], "one folder's order")
check(k.favorites(matching: "two example").count == 1, "search looks in every folder")
k.removeFolder(outer)
check(k.favorites!.map(\.title) == ["Three", "One"] && k.favoriteFolders!.isEmpty, "a folder goes with what's in it")

// Sites with a workspace of their own
check(SiteRule.host(in: "https://www.Example.com/a") == "example.com" && SiteRule.host(in: "192.168.1.10:8096") == "192.168.1.10", "host")
check(SiteRule.host(in: " ") == nil, "no host")
var r = BrowserState()
let server = Workspace(name: "Server", color: .green, icon: "star")
r.workspaces.append(server)
r.setRule(for: "192.168.1.10", workspace: server.id)
r.setRule(for: "example.com", workspace: server.id)
r.setRule(for: "mail.example.com", workspace: r.workspaces[0].id)
check(r.workspaceWanted(for: URL(string: "http://192.168.1.10:8096/web")!) == server.id, "any port")
check(r.workspaceWanted(for: URL(string: "http://2.192.168.1.10/")!) == nil, "addresses have no subdomains")
check(r.workspaceWanted(for: URL(string: "https://shop.example.com/")!) == server.id, "subdomain")
check(r.workspaceWanted(for: URL(string: "https://mail.example.com/")!) == nil, "the closer rule wins, and it's already there")
check(r.workspaceWanted(for: URL(string: "https://notexample.com/")!) == nil, "other site")
r.activeWorkspaceID = server.id
r.deleteWorkspace(server.id)
check(r.siteRules?.count == 1, "rules go with their workspace")

// Suggestions
var t = BrowserState()
let open1 = t.active.addTab(url: "https://www.jellyfin.org/docs")
t.updateTab(open1) { $0.title = "Jellyfin docs" }
t.active.addTab()
t.favorites = [Favorite(url: "https://jellyfin.org/docs/", title: "Same page"), Favorite(url: "https://jelly.example/", title: "Jam")]
var seenPages = History()
seenPages.add(url: "https://other.example/jellyfish", title: "Sea", date: noon)
seenPages.add(url: "https://jellyfin.org/blog", title: "Blog", date: noon)
let hints = Suggestions.local("jelly", state: t, history: seenPages)
check(hints.map(\.text) == ["https://www.jellyfin.org/docs", "https://jelly.example/", "https://jellyfin.org/blog", "https://other.example/jellyfish"], "order, each page once: \(hints.map(\.text))")
check(Suggestions.local("  ", state: t, history: seenPages).isEmpty, "nothing typed")
check(Suggestions.words(in: Data(#"["ca",["cats","cars"],[],{"x":1}]"#.utf8)) == ["cats", "cars"], "search engine's answer")
check(Suggestions.words(in: Data("<html>".utf8)).isEmpty, "not an answer")
check(Suggestions.address(for: "a&b c", engine: .google)?.absoluteString.hasSuffix("q=a%26b%20c") == true, "escaped")

// Downloads by kind
check(FileKind(name: "Movie.MKV") == .videos && FileKind(name: "Lindero.ipa") == .apps && FileKind(name: "README") == .other, "kinds")

// Import from Edge
let export = try JSONDecoder().decode(EdgeExport.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/edge-export.json")))
var i = BrowserState()
i.workspaces.append(Workspace(name: "Alpha", color: .red, icon: "\u{1F600}"))
let added = i.add(export)
check(added.workspaces == 2 && added.tabs == 5, "web tabs only: \(added)")
check(i.workspaces.map(\.name) == ["Default window", "Alpha", "Beta"], "same name is reused, new names are added")
check(i.workspaces[1].color == .red && i.workspaces[1].icon == "\u{1F600}", "look is kept")
check(i.workspaces[1].groups.map(\.name) == ["TOOLS", "Group"] && i.workspaces[1].groups.map(\.color) == [.cyan, .pink], "groups and colors")
check(!i.workspaces[1].groups[1].isOpen, "collapsed groups stay collapsed")
check(i.workspaces[1].activeTab?.url == "https://b.example/", "active tab")
check(i.favorites?.map(\.title) == ["F1", "F2"] && i.folders(in: nil).map(\.name) == ["From Edge"], "favorites")
i.toggleFavorite(url: "https://mine.example/", title: "Mine")
i.add(export)
check(i.favorites?.count == 3 && i.favorites(in: nil).map(\.title) == ["Mine"], "importing again replaces only what came from Edge")

// Chrome extensions
let someID = "ddkjiahejlhfcafbddmgiahcphecmpfh"
check(ChromeStore.id(in: "https://chromewebstore.google.com/detail/ublock-origin-lite/\(someID)?hl=en") == someID, "store page")
check(ChromeStore.id(in: "https://example.com/detail/x/\(someID)") == nil, "only the real store")
let zipBytes = Data([0x50, 0x4b, 3, 4] + Array(repeating: 7, count: 20))
check(ChromeStore.zip(in: zipBytes) == zipBytes, "plain zip")
check(ChromeStore.zip(in: Data("Cr24".utf8) + Data([3, 0, 0, 0, 5, 0, 0, 0, 1, 2, 3, 4, 5]) + zipBytes) == zipBytes, "signature removed")
check(ChromeStore.zip(in: Data("Cr24".utf8) + Data([3, 0, 0, 0, 255, 255, 255, 255, 1, 2, 3, 4, 5, 6])) == nil, "broken length")
check(ChromeStore.zip(in: Data("<html>not found</html>".utf8)) == nil, "not an extension")

// Zip files, and stand-ins for what WebKit doesn't have
let sample = try! Data(contentsOf: URL(fileURLWithPath: "Tests/extension.zip"))
check(Zip(Data("no zip".utf8)) == nil, "not a zip")
var archive = Zip(sample)!
check(archive.names.sorted() == ["app/background.js", "manifest.json", "popup.html"], "zip list \(archive.names)")
check(archive.read("app/background.js").map { String(decoding: $0, as: UTF8.self) }?.hasPrefix("// background") == true, "packed file")
archive.write("popup.html", Data("new".utf8))
archive.write("more.txt", Data("more".utf8))
let again = Zip(archive.data)!
check(again.read("popup.html") == Data("new".utf8) && again.read("more.txt") == Data("more".utf8), "changed zip")
check(again.read("manifest.json") == archive.read("manifest.json") && again.names.count == 4, "the rest stays")
let filledData = MissingFeatures.filled(sample)
try! filledData.write(to: URL(fileURLWithPath: "build/filled.zip"))
let filled = Zip(filledData)!
let manifest = try! JSONSerialization.jsonObject(with: filled.read("manifest.json")!) as! [String: Any]
let background = manifest["background"] as! [String: Any]
check(background["scripts"] as? [String] == ["lindero-missing.js", "lindero-worker.js", "app/background.js"], "own script after the additions")
check(background["service_worker"] == nil && background["type"] as? String == "module", "page instead of a service worker")
var plain = Zip(sample)!
plain.write("manifest.json", Data(#"{"manifest_version":3,"name":"Plain","version":"1","background":{"service_worker":"/app/background.js"}}"#.utf8))
let plainFilled = Zip(MissingFeatures.filled(plain.data))!
check(plainFilled.names.contains("lindero-worker.js") && !plainFilled.names.contains("lindero-missing.js"), "no stand-ins unless needed")
plain.write("manifest.json", Data(#"{"manifest_version":3,"name":"Plain","version":"1"}"#.utf8))
check(MissingFeatures.filled(plain.data) == plain.data, "nothing to change")
check(String(decoding: filled.read("popup.html")!, as: UTF8.self).contains("<head><script src=\"/lindero-missing.js\"></script>"), "script in pages")
check(MissingFeatures.withScript("<!DOCTYPE html><p>x") == "<!DOCTYPE html><script src=\"/lindero-missing.js\"></script><p>x", "page without a head")
check(MissingFeatures.filled(zipBytes) == zipBytes, "unreadable zip stays as it is")


// Split: what was open before goes back to its place, what was opened in the split closes
var z = Workspace(name: "Home", color: .blue, icon: "star")
let z0 = z.tabs[0].id, z1 = z.addTab(url: "https://1.example"), z2 = z.addTab(url: "https://2.example"), z3 = z.addTab(url: "https://3.example")
z.updateTabURL(z0, "https://0.example")
let zg = z.makeGroup(with: [z3], name: "Solo", color: .red)!
z.activeTabID = z0
z.openSplit(z0, z3, guest: z3)
check(z.tabs.map(\.id) == [z0, z3, z1, z2] && z.groups.isEmpty, "the guest comes along")
check(!z.closesWithHalf(z3) && !z.closesWithHalf(z0), "neither closes")
z.leaveSplit(z3)
check(z.tabs.map(\.id) == [z0, z1, z2, z3] && z.activeTabID == z0 && z.groups.map(\.id) == [zg] && z.tabs[3].groupID == zg, "back in its place and group")
z.openSplit(z2, z0, guest: z2)
check(z.tabs.map(\.id) == [z2, z0, z1, z3] && z.visibleTabIDs == [z2, z0], "a guest on the left doesn't move its host")
z.leaveSplit(z0)
check(z.tabs.map(\.id) == [z0, z1, z2, z3] && z.activeTabID == z2, "closing the host's half sends the guest home too")
let zn = z.addTab(url: nil, after: z1, activate: true)
z.openSplit(z1, zn, isNew: true)
check(z.closesWithHalf(zn), "an empty half closes")
z.updateTabURL(zn, "https://new.example")
check(z.closesWithHalf(zn) && !z.closesWithHalf(z1), "a page opened in the split closes, the other one doesn't")

// Dropping in the strip
z.separate(zn)
z.moveTab(z3, above: nil)
check(z.tabs.last?.id == z3 && z.tabs.last?.groupID == nil && z.groups.isEmpty, "out of a group at the very end")
let zh = z.makeGroup(with: [z1, z2], name: "Two", color: .blue)!
z.moveTab(z3, beside: z1, below: true)
check(z.tabs.filter { $0.groupID == zh }.map(\.id) == [z1, z3, z2], "below a tab, in its group")
z.moveTab(z3, above: zh)
check(z.tabs.first { $0.id == z3 }?.groupID == nil && z.index(of: z3)! + 1 == z.index(of: z1)!, "above a group, outside it")
z.moveTab(z2, above: nil)
check(z.tabs.last?.id == z2 && z.tabs.last?.groupID == nil, "the last tab of a group can leave it downwards")

// Closed things come back where they were
var back = BrowserState()
var full = Workspace(name: "Full", color: .teal, icon: "star")
full.updateTabURL(full.tabs[0].id, "https://0.example")
let b0 = full.tabs[0].id, b1 = full.addTab(url: "https://1.example"), b2 = full.addTab(url: "https://2.example"), b3 = full.addTab(url: "https://3.example"), b4 = full.addTab(url: "https://4.example")
let bg = full.makeGroup(with: [b1, b2], name: "Pair", color: .pink)!
full.setPinned(b4, true)
back.workspaces.append(full)
back.activeWorkspaceID = full.id
let whole = back.active
for ids in [Set([b2]), [b1], [b1, b2], [b4], [b0], [b0, b3], [b1, b2, b3], [b0, b1, b2, b3, b4]] {
    back.recentlyClosed = []
    back.closeTabs(ids, in: full.id)
    let entries = back.recentlyClosed.count
    check(entries == (ids.isSuperset(of: [b1, b2]) ? ids.count - 1 : ids.count), "a whole group is one entry: \(entries) for \(ids.count)")
    while !back.recentlyClosed.isEmpty { back.reopenLastClosed() }
    check(back.active.tabs.filter { $0.url != nil } == whole.tabs && back.active.groups.map(\.id) == [bg], "closed \(ids.count), all back in place: \(back.active.tabs.map(\.title))")
    back.active.closeTabs(Set(back.active.tabs.filter { $0.url == nil }.map(\.id)))
}
back.active.openSplit(b0, b3)
back.closeTabs([b3], in: full.id)
back.reopenLastClosed()
check(back.active.visibleTabIDs == [b0, b3], "back into its split")
back.active.separate(b3)
back.deleteWorkspace(full.id)
check(back.workspaces.count == 1 && back.recentlyClosed.last?.detail == "Workspace, 5 tabs", "a deleted workspace is listed")
back.reopenLastClosed()
check(back.active.id == full.id && back.active.tabs.count == 5 && back.active.groups.count == 1, "and comes back whole")
let closedBefore = #"{"url":"https://old.example","title":"Old","workspaceID":"\#(full.id.uuidString)"}"#
back.recentlyClosed = [try JSONDecoder().decode(ClosedTab.self, from: Data(closedBefore.utf8))]
back.reopenLastClosed()
check(back.active.activeTab?.url == "https://old.example", "what 0.5 remembered still opens")

// Sync, with the same file as Tests/sync.mjs
struct Vectors: Decodable { var code, token, locked: String; var a, b, merged: SyncDoc }
let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/sync-vectors.json")))
let code = SyncCode(vectors.code)!
check(code.token == vectors.token, "same token as the extension")
check(try code.open(vectors.locked) == vectors.a, "opens what the extension locked")
check(try code.open(code.lock(vectors.b)) == vectors.b, "and its own")
check(SyncCode(code.text) == code && SyncCode("lindero-sync:abc") == nil && SyncCode("x") == nil, "codes")
check(SyncDoc.merge(vectors.a, vectors.b) == vectors.merged && SyncDoc.merge(vectors.b, vectors.a) == vectors.merged, "merges the same way")

var padState = back
padState.workspaces[0].isDefault = true
var shared = SyncDoc(), padShadow = SyncShadow()
var time = 1000.0
@discardableResult func padSync(_ force: Bool = false) throws -> Set<UUID> {
    time += 1000
    try shared.absorb(padState, since: padShadow, now: time, force: force)
    let moved = shared.apply(to: &padState)
    padShadow = SyncShadow(padState)
    return moved
}
func sharedList() -> [String] { shared.openTabs(in: full.id.syncID).map { String($0.tab.u.dropFirst(8).prefix { $0 != "." }) } }
try padSync()
check(shared.w.count == 1 && sharedList() == ["4", "0", "1", "2", "3", "old"], "the default window isn't shared: \(sharedList())")
let firstDoc = shared, firstState = padState
try padSync()
check(shared == firstDoc && padState == firstState, "nothing changed, nothing to say")
padState.active.moveTab(b3, beside: b0, below: false)
try padSync()
check(sharedList() == ["4", "3", "0", "1", "2", "old"] && shared.t.values.filter { $0.m > 2500 && $0.m >= time }.count == 1, "only the moved tab is written")
padState.closeTabs([b0], in: full.id)
try padSync()
check(shared.t[b0.syncID]?.d == true, "closed here")
padState.reopenLastClosed()
try padSync()
check(shared.t[b0.syncID]?.d == nil && shared.t[b0.syncID]!.b == shared.t[b0.syncID]!.m, "reopened here, so Edge has to open it again")
// From elsewhere
func other(_ id: UUID, _ change: (inout SyncDoc.Tab) -> Void) { time += 1000; change(&shared.t[id.syncID]!); shared.t[id.syncID]!.m = time }
other(b1) { $0.u = "https://changed.example" }
other(b2) { $0.d = true }
let fresh = UUID()
shared.t[fresh.syncID] = SyncDoc.Tab(w: full.id.syncID, u: "https://fresh.example", n: "Fresh", o: shared.t[b4.syncID]!.o + 1, m: time, b: time, e: time)
check(try padSync() == [b1], "tells which page has to load")
check(padState.active.tabs.first { $0.id == b1 }?.url == "https://changed.example" && padState.active.index(of: b2) == nil && padState.active.tabs.contains { $0.id == fresh }, "changes from elsewhere")
check(padState.recentlyClosed.last?.tabs?.first?.id == b2, "what another device closes can be reopened")
let settled = padState
try padSync()
check(padState == settled, "settled")
let emptyTab = padState.active.addTab(url: nil, after: b1, activate: true)
other(b3) { $0.o = 999_999 }
try padSync()
check(padState.active.index(of: emptyTab) == padState.active.index(of: b1)! + 1 && padState.active.activeTabID == emptyTab, "an empty tab stays where it is")
check(!sharedList().contains(""), "and isn't shared")
padState.active.closeTabs([emptyTab])
let aliases = [b3.syncID: SyncAlias(synced: "https://3.example", here: "https://3.example/login")]
padState.updateTab(b3) { $0.url = "https://3.example/login" }
try shared.absorb(padState, since: padShadow, aliases: aliases, now: time + 1)
check(shared.t[b3.syncID]?.u == "https://3.example" && shared.apply(to: &padState, aliases: aliases).isEmpty && padState.active.tabs.first { $0.id == b3 }?.url == "https://3.example/login", "a page that moved by itself")
padState.updateTab(b3) { $0.url = "https://3.example" }
// Many at once
for n in 0..<20 { padState.active.addTab(url: "https://many\(n).example") }
try padSync()
let manyState = padState
padState.closeTabs(Set(padState.active.tabs.dropFirst(4).map(\.id)), in: full.id)
do { try padSync(); check(false, "has to ask") } catch let many as SyncDoc.TooManyClosed { check(many.count >= 10, "asks") }
padShadow = SyncShadow(padState)
try padSync()
check(Set(padState.active.tabs.map(\.id)) == Set(manyState.active.tabs.map(\.id)), "or brings them back")
// Joining
var joining = BrowserState()
var mine = Workspace(name: "full", color: .red, icon: "star")
mine.updateTabURL(mine.tabs[0].id, "https://changed.example")
let onlyMine = mine.addTab(url: "https://mine.example")
joining.workspaces.append(mine)
var combined = joining
let renamed = joining.join(shared, keepsMine: false)
check(joining.workspaces[1].id == full.id && renamed.values.contains(b1) && joining.workspaces[1].index(of: onlyMine) == nil, "same name, same workspace")
_ = shared.apply(to: &joining)
check(SyncShadow(joining).order == SyncShadow(padState).order, "and the same tabs")
_ = combined.join(shared, keepsMine: true)
let joinShadow = SyncShadow(combined)
var grown = shared
try grown.absorb(combined, since: joinShadow, now: time + 5000)
_ = grown.apply(to: &combined)
check(combined.workspaces[1].index(of: onlyMine) != nil && combined.workspaces[1].tabs.count == padState.active.tabs.count + 1, "or both together")
padState.deleteWorkspace(full.id)
try padSync()
check(shared.w[full.id.syncID]?.d == true, "a deleted workspace is deleted")
_ = shared.apply(to: &joining)
check(!joining.workspaces.contains { $0.id == full.id } && joining.recentlyClosed.last?.workspace != nil, "everywhere, and can come back")
var vivid = Set<String>()
for id in keptInOrder(["a", "b", "c", "d"], ["d", "a", "b", "c"]) { vivid.insert(id) }
check(vivid == ["a", "b", "c"], "only what moved")

// Links that aren't escaped
check(external("lindero://open?url=https://a.example/x?y=1&z=2") == "https://a.example/x?y=1&z=2", "unescaped link keeps everything")
check(external("lindero://open?url=file:///etc") == "nil", "still only web links")

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
