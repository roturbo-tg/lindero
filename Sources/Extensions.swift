import SwiftUI
import UIKit
import WebKit

/// Browser extensions, run by WebKit itself. This keeps the installed ones, answers their questions about tabs and
/// windows, and asks before they get access to anything.
@MainActor
final class Extensions: NSObject, ObservableObject {
    static let shared = Extensions()

    struct Item: Codable, Identifiable, Equatable {
        /// The Chrome Web Store ID, or one made up for a file.
        var id: String
        var name: String
        var version: String
        var isOn = true
        var isPinned = false
        var isFromStore: Bool
        /// Allowed later on, beyond what was agreed to when it was added.
        var extraPermissions: [String] = []
        var extraSites: [String] = []
    }

    static let adBlockerID = "ddkjiahejlhfcafbddmgiahcphecmpfh"

    let controller = WKWebExtensionController(configuration: .default())
    /// Every tab uses this one. WebKit looks up the block lists again for each new one, and by then a page would
    /// already have loaded its ads.
    let pageContent = WKUserContentController()
    /// Keeps the block lists attached to `pageContent` while no tab is open.
    private var keeper: WKWebView?
    private var preparedRules: [String: WKContentRuleList] = [:]
    weak var store: BrowserStore?
    @Published private(set) var items: [Item] = []
    /// What went wrong with an extension, by ID.
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var isBusy = false
    /// Goes up when an extension changes its icon or badge.
    @Published private(set) var iconChanges = 0

    private var contexts: [String: WKWebExtensionContext] = [:]
    /// Where each extension's button is on screen, so its pop-up can point at it.
    var buttonFrames: [String: CGRect] = [:]
    /// The pop-up on screen. It goes away when it opens a page, or that page would be hidden under it.
    private weak var popup: UIViewController?
    private var popupSizes: [String: CGSize] = [:]
    private var tabs: [UUID: ExtensionTab] = [:]
    private var windows: [UUID: ExtensionWindow] = [:]
    /// What the extensions were last told: windows with their tabs, active tab, and which window is in front.
    private var known: [(id: UUID, tabs: [UUID], active: UUID)] = []
    private var knownFocus: UUID?
    private var isTellingSoon = false
    private let folder = Storage.folder("Extensions")
    private var list: URL { folder.appendingPathComponent("extensions.json") }

    override private init() {
        super.init()
        controller.delegate = self
        items = (try? JSONDecoder().decode([Item].self, from: Data(contentsOf: list))) ?? []
    }

    // MARK: Loading

    func loadAll() async {
        tellAboutTabs()
        for item in items where item.isOn { await load(item) }
        keeper = WKWebView(frame: .zero, configuration: WebTab.makeConfiguration())
        for (id, context) in contexts where context.webExtension.hasContentModificationRules { await attachPreparedRules(id) }
    }

    /// At launch, WebKit goes through an ad blocker's lists again before it uses them, and until then ads get through.
    /// The result of last time is still on the iPad, so that is used right away. WebKit then replaces it with its own,
    /// because both have the same name. If WebKit ever keeps this file elsewhere, blocking only starts a bit later.
    private func attachPreparedRules(_ id: String) async {
        let files = FileManager.default
        let start = Date()
        guard let library = files.urls(for: .libraryDirectory, in: .userDomainMask).first,
              let found = files.enumerator(at: library.appendingPathComponent("WebKit"), includingPropertiesForKeys: nil)?
                .compactMap({ $0 as? URL })
                .first(where: { $0.lastPathComponent == "DeclarativeNetRequestContentRuleList.data" && $0.deletingLastPathComponent().lastPathComponent == id })
        else { return log("No prepared block lists for \(id)") }
        let place = folder.appendingPathComponent("Prepared")
        let link = place.appendingPathComponent("ContentRuleList-" + id)
        do {
            try files.createDirectory(at: place, withIntermediateDirectories: true)
            try? files.removeItem(at: link)
            try files.linkItem(at: found, to: link)
            guard let rules = try await WKContentRuleListStore(url: place)?.contentRuleList(forIdentifier: id) else { return log("The prepared block lists can't be used") }
            pageContent.add(rules)
            preparedRules[id] = rules
            log("Prepared block lists attached after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        } catch {
            log("Couldn't use the prepared block lists", errors: [error])
        }
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".zip") }

    private func load(_ item: Item) async {
        unload(item.id)
        do {
            let found = try await WKWebExtension(resourceBaseURL: file(item.id))
            let context = WKWebExtensionContext(for: found)
            // The same identity on every launch, or the extension would lose its settings.
            context.uniqueIdentifier = item.id
            if let base = URL(string: "webkit-extension://\(item.id)") { context.baseURL = base }
            // Ads are blocked in private tabs too. Other extensions don't get to see those.
            context.hasAccessToPrivateData = item.id == Self.adBlockerID
            context.isInspectable = true
            for permission in found.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
            for pattern in found.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
            for name in item.extraPermissions { context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: name)) }
            for site in item.extraSites {
                if let pattern = try? WKWebExtension.MatchPattern(string: site) { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
            }
            try controller.load(context)
            contexts[item.id] = context
            problems[item.id] = nil
            // Only how many: reading the texts of these crashed with 1Password (iPadOS 18.5 simulator, 2026-12-31).
            log("Loaded \(item.name) \(item.version), \(found.errors.count) warnings")
        } catch {
            problems[item.id] = error.localizedDescription
            log("Couldn't load \(item.name)", errors: [error])
        }
        iconChanges += 1
    }

    private func unload(_ id: String) {
        // WebKit drops its own lists by itself, but not one that was attached here.
        removePreparedRules(id)
        guard let context = contexts.removeValue(forKey: id) else { return }
        try? controller.unload(context)
        iconChanges += 1
    }

    private func removePreparedRules(_ id: String) {
        guard let rules = preparedRules.removeValue(forKey: id) else { return }
        pageContent.remove(rules)
    }

    private func save() { try? JSONEncoder().encode(items).write(to: list, options: .atomic) }

    /// Kept for finding out why an extension misbehaves, and read by Tests/launch.sh.
    func log(_ text: String, errors: [Error] = []) {
        let file = folder.appendingPathComponent("log.txt")
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let lines = ["\(Date().formatted(.iso8601)) \(text)"] + errors.map { "    \($0.localizedDescription)" }
        try? (String(old.suffix(20000)) + lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// For Tests/extensions.sh: what each extension has running, and what goes wrong in its pop-up and its background script.
    func logState() async {
        for (id, context) in contexts {
            let manifest = context.webExtension.manifest
            let background = manifest["background"] as? [String: Any]
            let popup = (manifest["action"] as? [String: Any])?["default_popup"] as? String
            log("State of \(id): \(context.errors.count) errors, permissions \(manifest["permissions"] ?? "none"), background \(background ?? [:]), pop-up \(popup ?? "none")")
            await ask(context, page: "manifest.json", """
            await import('/\(MissingFeatures.file)').catch(() => 0);
            const rules = browser.declarativeNetRequest;
            return JSON.stringify({ rulesets: rules ? await rules.getEnabledRulesets() : null, apis: Object.keys(browser).join(' ') });
            """)
            await ask(context, page: "manifest.json", """
            const all = await browser.storage.local.get(null);
            return 'own log: ' + Object.entries(all).filter(([name]) => name.startsWith('linderoLog')).map(([name, lines]) => name + '\\n' + lines.join('\\n')).join('\\n');
            """)
            if let popup {
                await ask(context, page: popup, "return 'pop-up: ' + document.body.innerText.slice(0, 200) + ' | ' + window.problems.join(' | ')", after: 12)
            }
            if id == Self.adBlockerID {
                await ask(context, page: "manifest.json", """
                const late = new Promise(done => setTimeout(() => done('no answer'), 8000));
                return 'background: ' + JSON.stringify(await Promise.race([late, browser.runtime.sendMessage({ what: 'getOptionsPageData' })])).slice(0, 300);
                """)
            }
        }
    }

    private func ask(_ context: WKWebExtensionContext, page path: String, _ script: String, after seconds: Int = 3) async {
        guard let configuration = context.webViewConfiguration, let url = URL(string: path, relativeTo: context.baseURL) else { return }
        let listen = """
        window.problems = [];
        const note = (kind, what) => window.problems.push(kind + ': ' + String(what && what.stack ? what + ' ' + what.stack : what).slice(0, 400));
        addEventListener('error', event => note('error', event.error || event.message));
        addEventListener('unhandledrejection', event => note('rejection', event.reason));
        for (const kind of ['error', 'warn']) { console[kind] = (...all) => note(kind, all.map(one => one && one.stack ? one + ' ' + one.stack : typeof one == 'object' ? JSON.stringify(one) : one).join(' ')) }
        """
        configuration.userContentController.addUserScript(WKUserScript(source: listen, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 500), configuration: configuration)
        page.load(URLRequest(url: url.absoluteURL))
        try? await Task.sleep(for: .seconds(seconds))
        do {
            log("    " + (try await page.callAsyncJavaScript(script, contentWorld: .page) as? String ?? "no answer"))
        } catch {
            log("    couldn't ask", errors: [error])
        }
    }

    // MARK: Adding and removing

    func addFromStore(_ id: String, asks: Bool = true) async {
        guard !isBusy, let address = ChromeStore.download(id) else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: address)
            try await add(data, id: id, isFromStore: true, asks: asks)
        } catch {
            log("Couldn't add \(id)", errors: [error])
            store?.show(Notice(text: "Couldn't add the extension: \(error.localizedDescription)"))
        }
    }

    func add(file: URL, asks: Bool = true) async {
        isBusy = true
        defer { isBusy = false }
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        do {
            let letters = Array("abcdefghijklmnop")
            let id = String((0..<32).map { _ in letters[Int.random(in: 0..<16)] })
            try await add(Data(contentsOf: file), id: id, isFromStore: false, asks: asks)
        } catch {
            store?.show(Notice(text: "Couldn't add the extension: \(error.localizedDescription)"))
        }
    }

    private struct NotAnExtension: LocalizedError {
        var errorDescription: String? { "that isn't an extension file" }
    }

    private func add(_ data: Data, id: String, isFromStore: Bool, asks: Bool) async throws {
        guard let original = ChromeStore.zip(in: data) else { throw NotAnExtension() }
        let zip = await Task.detached { MissingFeatures.filled(original) }.value
        let trial = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try zip.write(to: trial)
        defer { try? FileManager.default.removeItem(at: trial) }
        let found = try await WKWebExtension(resourceBaseURL: trial)
        let name = found.displayName ?? "Extension"
        let old = items.first { $0.id == id }
        if asks {
            let yes = await Dialogs.confirm(title: "\(old == nil ? "Add" : "Update") \(name)?", message: Self.summary(of: found),
                                            yes: old == nil ? "Add" : "Update")
            guard yes else { return }
        }
        unload(id)
        try zip.write(to: file(id), options: .atomic)
        var item = old ?? Item(id: id, name: name, version: "", isPinned: true, isFromStore: isFromStore)
        item.name = name
        item.version = found.displayVersion ?? found.version ?? ""
        if let at = items.firstIndex(where: { $0.id == id }) { items[at] = item } else { items.append(item) }
        save()
        if item.isOn { await load(item) }
        store?.show(Notice(text: problems[id].map { "\(name) was added but didn't start: \($0)" } ?? "\(name) is ready"))
    }

    private static func summary(of found: WKWebExtension) -> String {
        let patterns = found.allRequestedMatchPatterns
        let sites: String
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            sites = "It can read and change everything on every website you visit, including what you type."
        } else if patterns.isEmpty {
            sites = "It doesn't ask for access to any website."
        } else {
            sites = "It can read and change these sites: " + patterns.compactMap(\.host).sorted().prefix(6).joined(separator: ", ") + "."
        }
        let others = found.requestedPermissions.map(\.rawValue).sorted()
        return sites + (others.isEmpty ? "" : "\n\nIt also uses: " + others.joined(separator: ", ") + ".")
    }

    func update(_ item: Item) async {
        let before = items.first { $0.id == item.id }?.version
        await addFromStore(item.id)
        if items.first(where: { $0.id == item.id })?.version == before { store?.show(Notice(text: "\(item.name) is up to date")) }
    }

    func remove(_ item: Item) {
        unload(item.id)
        items.removeAll { $0.id == item.id }
        problems[item.id] = nil
        try? FileManager.default.removeItem(at: file(item.id))
        save()
    }

    func setOn(_ isOn: Bool, _ item: Item) {
        guard let at = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[at].isOn = isOn
        save()
        if isOn { Task { await load(items[at]) } } else { unload(item.id) }
    }

    func setPinned(_ isPinned: Bool, _ item: Item) {
        guard let at = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[at].isPinned = isPinned
        save()
    }

    // MARK: Using

    private var activeTab: ExtensionTab? { store.map { tab($0.activeTabID) } }

    /// What tapping the extension's button does: usually opens its pop-up.
    func run(_ item: Item) {
        guard let context = contexts[item.id] else {
            store?.show(Notice(text: problems[item.id] ?? "\(item.name) is turned off"))
            return
        }
        context.performAction(for: activeTab)
    }

    func icon(_ item: Item) -> UIImage? {
        guard let context = contexts[item.id] else { return nil }
        let size = CGSize(width: 24, height: 24)
        return context.action(for: activeTab)?.icon(for: size) ?? context.webExtension.actionIcon(for: size) ?? context.webExtension.icon(for: size)
    }

    func badge(_ item: Item) -> String { contexts[item.id]?.action(for: activeTab)?.badgeText ?? "" }

    func optionsPage(_ item: Item) -> URL? { contexts[item.id]?.optionsPageURL }

    /// Pages that belong to an extension need its own settings to work.
    func configuration(for url: URL) -> WKWebViewConfiguration? {
        guard url.scheme == "webkit-extension" else { return nil }
        return controller.extensionContext(for: url)?.webViewConfiguration
    }

    func closePopup() {
        popup?.presentingViewController?.dismiss(animated: true)
        popup = nil
    }

    // MARK: Telling extensions about tabs

    func tab(_ id: UUID) -> ExtensionTab {
        if let old = tabs[id] { return old }
        let new = ExtensionTab(id: id, owner: self)
        tabs[id] = new
        return new
    }

    func window(_ id: UUID) -> ExtensionWindow {
        if let old = windows[id] { return old }
        let new = ExtensionWindow(id: id, owner: self)
        windows[id] = new
        return new
    }

    /// Waits for the change that is being made to finish.
    func tabsChanged() {
        guard !isTellingSoon else { return }
        isTellingSoon = true
        Task { [weak self] in
            self?.isTellingSoon = false
            self?.tellAboutTabs()
        }
    }

    private func tellAboutTabs() {
        guard let store else { return }
        let now = store.state.workspaces.map { (id: $0.id, tabs: $0.tabs.map(\.id), active: $0.activeTabID) }
        let before = known
        let focus = store.state.activeWorkspaceID
        known = now

        let oldTabs = Set(before.flatMap(\.tabs)), newTabs = Set(now.flatMap(\.tabs))
        for window in now where !before.contains(where: { $0.id == window.id }) { controller.didOpenWindow(self.window(window.id)) }
        for window in now { for id in window.tabs where !oldTabs.contains(id) { controller.didOpenTab(tab(id)) } }
        for window in now {
            let old = before.first { $0.id == window.id }?.active
            if old != window.active {
                controller.didActivateTab(tab(window.active), previousActiveTab: old.flatMap { newTabs.contains($0) ? tab($0) : nil })
            }
        }
        for old in before {
            let isClosing = !now.contains { $0.id == old.id }
            for id in old.tabs where !newTabs.contains(id) {
                controller.didCloseTab(tab(id), windowIsClosing: isClosing)
                tabs[id] = nil
            }
            if isClosing {
                controller.didCloseWindow(window(old.id))
                windows[old.id] = nil
            }
        }
        if knownFocus != focus {
            knownFocus = focus
            controller.didFocusWindow(window(focus))
        }
    }

    func pageChanged(_ id: UUID, _ what: WKWebExtension.TabChangedProperties) {
        guard known.contains(where: { $0.tabs.contains(id) }) else { return }
        controller.didChangeTabProperties(what, for: tab(id))
    }

    fileprivate func item(for context: WKWebExtensionContext) -> Item? { items.first { $0.id == context.uniqueIdentifier } }

    fileprivate func remember(_ context: WKWebExtensionContext, permissions: [String] = [], sites: [String] = []) {
        guard let at = items.firstIndex(where: { $0.id == context.uniqueIdentifier }) else { return }
        items[at].extraPermissions = Array(Set(items[at].extraPermissions + permissions)).sorted()
        items[at].extraSites = Array(Set(items[at].extraSites + sites)).sorted()
        save()
    }
}

// MARK: - What extensions ask for

extension Extensions: WKWebExtensionControllerDelegate {
    private struct NotPossible: LocalizedError {
        var errorDescription: String? { "Not available in \(AppInfo.name)" }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        guard let store else { return [] }
        let front = store.state.activeWorkspaceID
        return [window(front)] + store.state.workspaces.map(\.id).filter { $0 != front }.map(window)
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        store.map { window($0.state.activeWorkspaceID) }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for context: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let store else { throw NotPossible() }
        let target = (configuration.window as? ExtensionWindow)?.id
        if configuration.shouldBeActive { closePopup() }
        return tab(store.openFromExtension(configuration.url, inWorkspace: target, activate: configuration.shouldBeActive))
    }

    /// There is only one window here, so what an extension wants in a new one opens in tabs.
    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for context: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        guard let store else { throw NotPossible() }
        closePopup()
        for url in configuration.tabURLs { store.openFromExtension(url, inWorkspace: nil, activate: true) }
        return window(store.state.activeWorkspaceID)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext) async throws {
        guard let store, let url = context.optionsPageURL else { throw NotPossible() }
        closePopup()
        store.openFromExtension(url, inWorkspace: nil, activate: true)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let names = permissions.map(\.rawValue).sorted()
        let yes = await Dialogs.confirm(title: "Allow \(item(for: context)?.name ?? "the extension") to do more?",
                                        message: "It asks for: " + names.joined(separator: ", "), yes: "Allow")
        guard yes else { return ([], nil) }
        remember(context, permissions: names)
        return (permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        let hosts = Set(urls.compactMap { $0.host() }).sorted()
        let yes = await Dialogs.confirm(title: "Allow \(item(for: context)?.name ?? "the extension") on \(hosts.joined(separator: ", "))?",
                                        message: "It can read and change what's on the page.", yes: "Allow")
        return (yes ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        let isAll = patterns.contains { $0.matchesAllHosts || $0.matchesAllURLs }
        let sites = isAll ? "every website" : patterns.compactMap(\.host).sorted().joined(separator: ", ")
        let yes = await Dialogs.confirm(title: "Allow \(item(for: context)?.name ?? "the extension") on \(sites)?",
                                        message: "It can read and change what's on the page, including what you type.", yes: "Allow")
        guard yes else { return ([], nil) }
        remember(context, sites: patterns.map(\.string))
        return (patterns, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        iconChanges += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        guard let popup = action.popupViewController, let host = Dialogs.topController() else { throw NotPossible() }
        store?.panel = nil
        let id = context.uniqueIdentifier
        popup.modalPresentationStyle = .popover
        popup.popoverPresentationController?.sourceView = host.view
        // From its own button if that's in the top bar, otherwise from the corner with the menu.
        let bounds = host.view.bounds
        let isBottom = store?.state.barAtBottom == true
        let corner = CGRect(x: bounds.maxX - 34, y: isBottom ? bounds.maxY - host.view.safeAreaInsets.bottom - 48 : host.view.safeAreaInsets.top + 48, width: 1, height: 1)
        popup.popoverPresentationController?.sourceRect = buttonFrames[id].map { host.view.convert($0, from: nil) } ?? corner
        popup.popoverPresentationController?.permittedArrowDirections = isBottom ? .down : .up
        if let size = popupSizes[id] { popup.preferredContentSize = size }
        self.popup = popup
        host.present(popup, animated: true)
        Task { await helpLinks(in: action, popup) }
        Task { await fitPopup(popup, of: action, id: id) }
    }

    /// WebKit ignores links that a pop-up wants in a new tab or window. They go the way that it does listen to.
    private func helpLinks(in action: WKWebExtension.Action, _ popup: UIViewController) async {
        for wait in [50, 150, 300, 600, 1000, 2000] {
            try? await Task.sleep(for: .milliseconds(wait))
            guard self.popup === popup, !popup.isBeingDismissed, let page = action.popupWebView else { return }
            _ = try? await page.evaluateJavaScript("""
            if (!window.linderoLinks && /^(http|webkit-ext)/.test(location.href)) {
              window.linderoLinks = true;
              const api = globalThis.browser ?? globalThis.chrome;
              const show = url => api?.tabs?.create({ url: new URL(url, location.href).href });
              window.open = url => { if (url) show(url); return null; };
              document.addEventListener('click', event => {
                const link = event.composedPath().find(one => one.tagName === 'A' && one.href);
                if (!link || event.defaultPrevented || !/^(https?|webkit-extension):/.test(link.href)) return;
                if (link.target === '_blank' || /^https?:/.test(link.href)) { event.preventDefault(); show(link.href); }
              });
            }
            0
            """)
        }
    }

    /// Some pop-ups grow after they open, and WebKit then keeps the size from before. The size that fits is used right away next time.
    private func fitPopup(_ popup: UIViewController, of action: WKWebExtension.Action, id: String) async {
        for wait in [150, 250, 400, 700, 1200, 2000] {
            try? await Task.sleep(for: .milliseconds(wait))
            // Asking a closed pop-up for its page would load it again, out of sight.
            guard self.popup === popup, !popup.isBeingDismissed, popup.viewIfLoaded?.window != nil, let page = action.popupWebView,
                  let size = try? await page.evaluateJavaScript("""
                  [Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0),
                   Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)]
                  """) as? [Double], size.count == 2 else { return }
            let shown = page.bounds.size
            // The same limits that Chrome has.
            let width = min(max(size[0], shown.width), 800), height = min(max(size[1], shown.height), 600)
            if width > shown.width + 1 || height > shown.height + 1 { popup.preferredContentSize = CGSize(width: width, height: height) }
            if shown.width > 50, shown.height > 50 { popupSizes[id] = CGSize(width: width, height: height) }
        }
    }

    /// Some extensions look for a companion app on the computer. There is none, and saying so lets them carry on without it.
    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier name: String?,
                                for context: WKWebExtensionContext) async throws -> Any? {
        throw NotPossible()
    }

    func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort,
                                for context: WKWebExtensionContext) async throws {
        throw NotPossible()
    }
}

/// A tab as extensions see it. It exists even while the page isn't loaded.
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    let id: UUID
    private weak var owner: Extensions?
    private var store: BrowserStore? { owner?.store }
    private var page: WebTab? { store?.loaded[id] }
    private var workspace: Workspace? { store?.state.workspaces.first { $0.index(of: id) != nil } }
    private var saved: BrowserTab? { workspace?.tabs.first { $0.id == id } }

    init(id: UUID, owner: Extensions) {
        self.id = id
        self.owner = owner
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { workspace.flatMap { owner?.window($0.id) } }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { workspace?.index(of: id) ?? NSNotFound }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { page?.webView }
    func title(for context: WKWebExtensionContext) -> String? { saved?.title }
    func url(for context: WKWebExtensionContext) -> URL? { page?.webView.url ?? saved?.url.flatMap { URL(string: $0) } }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { page.map { !$0.isLoading } ?? true }
    func isSelected(for context: WKWebExtensionContext) -> Bool { workspace?.activeTabID == id }
    func size(for context: WKWebExtensionContext) -> CGSize { page?.webView.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { page?.zoom ?? 1 }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }

    func activate(for context: WKWebExtensionContext) async throws { store?.reveal(id) }
    func setSelected(_ selected: Bool, for context: WKWebExtensionContext) async throws { if selected { store?.reveal(id) } }
    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws { store?.navigate(id, to: url) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        if fromOrigin { page?.webView.reloadFromOrigin() } else { page?.reload() }
    }
    func goBack(for context: WKWebExtensionContext) async throws { page?.goBack() }
    func goForward(for context: WKWebExtensionContext) async throws { page?.goForward() }
    func close(for context: WKWebExtensionContext) async throws { store?.closeTab(id) }
}

/// A workspace as extensions see it.
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    let id: UUID
    private weak var owner: Extensions?
    private var workspace: Workspace? { owner?.store?.state.workspaces.first { $0.id == id } }

    init(id: UUID, owner: Extensions) {
        self.id = id
        self.owner = owner
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        guard let owner, let workspace else { return [] }
        return workspace.tabs.map { owner.tab($0.id) }
    }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { workspace.flatMap { owner?.tab($0.activeTabID) } }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { workspace?.hidden == true }
    func frame(for context: WKWebExtensionContext) -> CGRect { UIScreen.main.bounds }
    func focus(for context: WKWebExtensionContext) async throws { owner?.store?.selectWorkspace(id) }
}
