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
let g = w.makeGroup(with: b, name: "G", color: .blue)!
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
let g2 = w.makeGroup(with: b, name: "H", color: .red)!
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
check(p.split == nil && p.visibleTabIDs == [p.activeTabID], "closing a half ends the split")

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

print(failures == 0 ? "All checks passed" : "\(failures) checks failed")
exit(failures == 0 ? 0 : 1)
