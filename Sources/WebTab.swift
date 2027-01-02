import Combine
import UIKit
import WebKit

/// WebKit's own view with one more entry in the menu for selected text.
final class PageView: WKWebView {
    var search: ((String) -> Void)?
    /// The places in the interface that want to show it. During a change there can be two for a moment.
    let holders = NSHashTable<PageHolder>.weakObjects()

    func showAgain() { holders.allObjects.forEach { $0.claim() } }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard search != nil else { return }
        let entry = UIAction(title: "Search in \(AppInfo.name)", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
            self?.evaluateJavaScript("String(getSelection())") { text, _ in
                if let text = text as? String, !text.isEmpty { self?.search?(text) }
            }
        }
        builder.insertSibling(UIMenu(options: .displayInline, children: [entry]), afterMenu: .standardEdit)
    }
}

/// One loaded web page. Tabs that haven't been opened yet have none, so a long strip costs nothing.
@MainActor
final class WebTab: NSObject, ObservableObject {
    let id: UUID
    let webView: PageView
    /// It was made with an extension's settings, so it can show that extension's pages.
    let isExtensionPage: Bool
    private weak var store: BrowserStore?

    @Published private(set) var url: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isSecure = false
    @Published private(set) var failure: String?
    @Published private(set) var usesMobileSite = false
    @Published private(set) var isPlayingSound = false
    private var isWatchingSound = false

    private var watchers = Set<AnyCancellable>()
    private var lastRequest: URL?
    private var landingEnd = Date.distantPast
    /// Hosts whose bad certificate the user accepted, until the app closes.
    private static var trustedHosts = Set<String>()

    static func makeConfiguration(data: WKWebsiteDataStore? = nil) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        if let data { configuration.websiteDataStore = data }
        configuration.allowsInlineMediaPlayback = true
        configuration.webExtensionController = Extensions.shared.controller
        configuration.userContentController = Extensions.shared.pageContent
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        // Without a Safari version, some sites treat the page as an in-app view and refuse to sign in.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        return configuration
    }

    init(id: UUID, store: BrowserStore, configuration: WKWebViewConfiguration? = nil, isExtensionPage: Bool = false) {
        self.id = id
        self.store = store
        self.isExtensionPage = isExtensionPage
        webView = PageView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration ?? Self.makeConfiguration())
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        followSwipeSettings()
        webView.isFindInteractionEnabled = true
        webView.search = { [weak self] text in
            guard let self, let store = self.store, let url = store.state.searchEngine.url(for: text) else { return }
            store.openLink(url, from: self.id, activate: true)
        }
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            self?.reload()
            refresh?.endRefreshing()
        }, for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        followSystemAppearance()
        watch()
    }

    /// WebKit's own swipe shows the page underneath, but only knows both directions together.
    func followSwipeSettings() {
        guard let state = store?.state else { return }
        webView.allowsBackForwardNavigationGestures = state.onLeftSwipe == .back && state.onRightSwipe == .forward
    }

    /// The interface is always dark, but pages should go by the iPad's own light or dark setting.
    func followSystemAppearance() {
        webView.overrideUserInterfaceStyle = UIScreen.main.traitCollection.userInterfaceStyle
    }

    private func watch() {
        webView.publisher(for: \.url).sink { [weak self] value in
            guard let self, let value else { return }
            url = value
            checkDirectionsSoon()
            store?.pageChanged(id, url: value, title: nil)
            Extensions.shared.pageChanged(id, .URL)
            // Sites that change the address without loading a page.
            if !webView.isLoading { store?.visited(value, title: webView.title ?? "", in: id) }
        }.store(in: &watchers)
        webView.publisher(for: \.title).sink { [weak self] value in
            guard let self, let value, !value.isEmpty else { return }
            store?.pageChanged(id, url: nil, title: value)
            Extensions.shared.pageChanged(id, .title)
        }.store(in: &watchers)
        webView.publisher(for: \.isLoading).sink { [weak self] value in
            guard let self else { return }
            isLoading = value
            checkDirectionsSoon()
            Extensions.shared.pageChanged(id, .loading)
        }.store(in: &watchers)
        webView.publisher(for: \.estimatedProgress).sink { [weak self] in self?.progress = $0 }.store(in: &watchers)
        webView.publisher(for: \.canGoBack).sink { [weak self] _ in self?.checkDirectionsSoon() }.store(in: &watchers)
        webView.publisher(for: \.canGoForward).sink { [weak self] _ in self?.checkDirectionsSoon() }.store(in: &watchers)
        webView.publisher(for: \.hasOnlySecureContent).sink { [weak self] in self?.isSecure = $0 }.store(in: &watchers)
        webView.scrollView.publisher(for: \.contentOffset).sink { [weak self] in self?.scrolled(to: $0.y) }.store(in: &watchers)
        if webView.responds(to: Selector((Self.soundKey))) {
            isWatchingSound = true
            webView.addObserver(self, forKeyPath: Self.soundKey, options: [], context: nil)
        }
    }

    /// Where the finger last turned around.
    private var turn: CGFloat = 0

    private func scrolled(to y: CGFloat) {
        let view = webView.scrollView
        guard view.isDragging || view.isDecelerating, y >= 0, y <= view.contentSize.height - view.bounds.height else { return }
        let isTop = y < 8, far = y - turn
        guard isTop || abs(far) > 44 else { return }
        turn = y
        // The page's own place on screen changes with the bar. Moving the same way in the page keeps the text where it is.
        let shift = store?.pageScrolled(id, down: !isTop && far > 0) ?? 0
        if shift != 0, !isTop {
            turn = y - shift
            view.contentOffset.y = max(0, y - shift)
        }
    }

    // MARK: Sound

    // WebKit has both of these, but not among what Apple lists for app developers. Without them, muting does nothing.
    private static let soundKey = "_isPlayingAudio"
    private static let muteSelector = NSSelectorFromString("_setPageMuted:")
    static let canMute = WKWebView.instancesRespond(to: muteSelector)

    override nonisolated func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                                           context: UnsafeMutableRawPointer?) {
        Task { @MainActor [weak self] in
            guard let self, self.isWatchingSound else { return }
            self.isPlayingSound = self.webView.value(forKey: Self.soundKey) as? Bool ?? false
        }
    }

    func setMuted(_ muted: Bool) {
        guard Self.canMute, let method = webView.method(for: Self.muteSelector) else { return }
        typealias Mute = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: Mute.self)(webView, Self.muteSelector, muted ? 1 : 0)
    }

    /// WebKit doesn't always say so when there's a page to go back to, which left the button gray. So its list is looked at
    /// after everything that could have changed it, a moment later, when the list is up to date.
    private func checkDirectionsSoon() {
        DispatchQueue.main.async { [weak self] in self?.checkDirections() }
    }

    private func checkDirections() {
        let list = webView.backForwardList
        // After an address that didn't open, going back means the page that is still underneath.
        let back = webView.canGoBack || list.backItem != nil || (failure != nil && list.currentItem != nil)
        let forward = webView.canGoForward || list.forwardItem != nil
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
    }

    // MARK: Actions

    /// The page is opening by itself, so where a site sends it isn't the user's choice.
    var isLanding: Bool { landingEnd > Date() }
    func startLanding() { landingEnd = Date().addingTimeInterval(12) }

    /// Pages to go back to, the nearest first.
    var backPages: [WKBackForwardListItem] {
        let list = webView.backForwardList
        return Array(((failure != nil ? list.currentItem.map { [$0] } : nil) ?? []) + list.backList.reversed()).prefix(25).map { $0 }
    }
    var forwardPages: [WKBackForwardListItem] { Array(webView.backForwardList.forwardList.prefix(25)) }

    func go(to item: WKBackForwardListItem) {
        landingEnd = .distantPast
        if failure != nil, item === webView.backForwardList.currentItem { return goBack() }
        failure = nil
        webView.go(to: item)
        checkDirectionsSoon()
    }

    func load(_ url: URL) {
        landingEnd = .distantPast
        failure = nil
        lastRequest = url
        self.url = url
        webView.load(URLRequest(url: url))
    }

    /// Brings back history and scroll position, or just loads the address.
    func restore(session: Data?, url: URL?) {
        if let session { webView.interactionState = session }
        if webView.backForwardList.currentItem == nil, let url { load(url) }
        startLanding()
    }

    func reload() {
        webView.showAgain()
        if failure != nil, let target = lastRequest ?? url {
            load(target)
        } else if webView.url == nil, let url {
            load(url)
        } else {
            webView.reload()
        }
    }

    func stop() { webView.stopLoading() }
    func goBack() {
        landingEnd = .distantPast
        if failure != nil, let current = webView.backForwardList.currentItem {
            failure = nil
            url = current.url
            lastRequest = current.url
            store?.pageChanged(id, url: current.url, title: current.title)
        } else if webView.canGoBack {
            webView.goBack()
        } else if let item = webView.backForwardList.backItem {
            webView.go(to: item)
        }
        checkDirectionsSoon()
    }

    func goForward() {
        landingEnd = .distantPast
        failure = nil
        if webView.canGoForward { webView.goForward() } else if let item = webView.backForwardList.forwardItem { webView.go(to: item) }
        checkDirectionsSoon()
    }
    func find() { webView.findInteraction?.presentFindNavigator(showingReplace: false) }

    private static let zoomSteps = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    var zoom: Double { store?.zoom(for: webView.url?.host()) ?? 1 }

    func changeZoom(_ step: Int) {
        let at = Self.zoomSteps.firstIndex { $0 >= zoom } ?? 5
        let next = min(max(at + step, 0), Self.zoomSteps.count - 1)
        store?.setZoom(Self.zoomSteps[next], for: webView.url?.host())
    }

    func resetZoom() { store?.setZoom(1, for: webView.url?.host()) }
    func applyZoom() { webView.pageZoom = zoom }

    func printPage() {
        let printer = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = webView.title ?? AppInfo.name
        printer.printInfo = info
        printer.printFormatter = webView.viewPrintFormatter()
        printer.present(animated: true)
    }

    func toggleMobileSite() {
        usesMobileSite.toggle()
        webView.reloadFromOrigin()
    }

    func saveSession() {
        if let data = webView.interactionState as? Data { Storage.saveSession(data, for: id) }
    }

    func close() {
        watchers.removeAll()
        if isWatchingSound {
            isWatchingSound = false
            webView.removeObserver(self, forKeyPath: Self.soundKey)
        }
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    private func fetchIcon() {
        // Icons are kept on disk, which would show where someone has been.
        guard let page = webView.url, store?.isPrivate(id) == false else { return }
        let script = """
        Array.from(document.querySelectorAll('link[rel~="icon"],link[rel="apple-touch-icon"]'))
          .filter(l => l.href && !l.href.startsWith('data:') && !/\\.svg($|\\?)/.test(l.href) && l.type !== 'image/svg+xml')
          .sort((a, b) => (parseInt(b.sizes.value) || 0) - (parseInt(a.sizes.value) || 0))
          .map(l => l.href)
        """
        webView.evaluateJavaScript(script) { result, _ in
            Favicons.shared.fetch(for: page, candidates: result as? [String] ?? [])
        }
    }
}

// MARK: - Navigation

extension WebTab: WKNavigationDelegate {
    /// Allowed, and opened in this browser. With a plain "allow", iPadOS hands links to apps that claim them, such as Google's.
    /// WebKit has this as "allow without trying app link", and other browsers use it the same way.
    private static let allowHere = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = usesMobileSite ? .mobile : .desktop
        guard let target = action.request.url, let scheme = target.scheme?.lowercased() else { return (.cancel, preferences) }
        guard ["http", "https", "about", "blob", "data", "javascript", "webkit-extension"].contains(scheme) else {
            // mailto:, tel:, app links. Only when tapped, so a page can't open other apps by itself.
            if action.navigationType == .linkActivated { _ = await UIApplication.shared.open(target) }
            return (.cancel, preferences)
        }
        if action.shouldPerformDownload { return (.download, preferences) }
        if [.linkActivated, .formSubmitted].contains(action.navigationType) { landingEnd = .distantPast }
        let isPage = scheme == "http" || scheme == "https"
        // A middle click, or a click with Command or Control held down.
        if isPage, action.navigationType == .linkActivated,
           !action.buttonNumber.subtracting([.primary, .secondary]).isEmpty || !action.modifierFlags.isDisjoint(with: [.command, .control]) {
            store?.openLink(target, from: id, activate: action.modifierFlags.contains(.shift))
            return (.cancel, preferences)
        }
        guard action.targetFrame?.isMainFrame == true else { return (.allow, preferences) }
        // A jump within the same page stays where it is.
        if isPage, action.navigationType == .linkActivated, let other = store?.halfForLinks(from: id),
           target.fragment() == nil || Suggestions.bare(target.absoluteString).prefix(while: { $0 != "#" })
            != Suggestions.bare(webView.url?.absoluteString ?? "").prefix(while: { $0 != "#" }) {
            Task { store?.navigate(other, to: target) }
            return (.cancel, preferences)
        }
        if scheme != "about", isExtensionPage != (Extensions.shared.configuration(for: target) != nil) {
            // A link from an extension's page to the web, or the other way around.
            Task { store?.navigate(id, to: target) }
            return (.cancel, preferences)
        }
        failure = nil
        lastRequest = target
        return (Self.allowHere, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        if !response.canShowMIMEType || header.lowercased().hasPrefix("attachment") { return .download }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        Downloads.shared.start(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Downloads.shared.start(download)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        applyZoom()
        checkDirectionsSoon()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url { store?.visited(url, title: webView.title ?? "", in: id) }
        fetchIcon()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        // Stopped by the user, or turned into a download.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        failure = error.localizedDescription
        checkDirectionsSoon()
        if let lastRequest {
            url = lastRequest
            store?.pageChanged(id, url: lastRequest, title: nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if store?.isVisible(id) == true {
            webView.reload()
        } else {
            store?.unload(id)
        }
    }

    func webView(_ webView: WKWebView,
                 respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
            // Checking can use the network, so it stays off the main thread.
            let isGood = await Task.detached { SecTrustEvaluateWithError(trust, nil) }.value
            if isGood { return (.performDefaultHandling, nil) }
            let host = "\(space.host):\(space.port)"
            if Self.trustedHosts.contains(host) { return (.useCredential, URLCredential(trust: trust)) }
            // Ask only about the page itself, never about something it loads from elsewhere.
            guard lastRequest?.host() == space.host, isActive else { return (.performDefaultHandling, nil) }
            let goOn = await Dialogs.confirm(
                title: "This connection isn't private",
                message: "\(space.host) has a certificate that can't be checked. That's normal for a server at home. Anywhere else, someone could be reading what you send.",
                yes: "Open anyway", isDestructive: true)
            guard goOn else { return (.cancelAuthenticationChallenge, nil) }
            Self.trustedHosts.insert(host)
            return (.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest:
            guard isActive, challenge.previousFailureCount < 3,
                  let login = await Dialogs.login(host: space.host) else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(user: login.user, password: login.password, persistence: .forSession))
        default:
            return (.performDefaultHandling, nil)
        }
    }

    private var isActive: Bool { store?.isVisible(id) == true }
}

// MARK: - Pop-ups, dialogs and long-press menus

extension WebTab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        store?.openPopup(from: id, configuration: configuration, url: action.request.url)
    }

    func webViewDidClose(_ webView: WKWebView) { store?.closeTab(id) }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        guard isActive else { return }
        await Dialogs.tell(title: frame.securityOrigin.host, message: message)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard isActive else { return false }
        return await Dialogs.confirm(title: frame.securityOrigin.host, message: message, yes: "OK")
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        guard isActive else { return nil }
        return await Dialogs.ask(title: frame.securityOrigin.host, message: prompt, text: defaultText ?? "")
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision {
        guard let store else { return .deny }
        let kinds = type == .camera ? ["camera"] : type == .microphone ? ["microphone"] : ["camera", "microphone"]
        let known = kinds.map { store.permission($0, for: origin.host) }
        if known.contains(false) { return .deny }
        if known.allSatisfy({ $0 == true }) { return .grant }
        guard isActive else { return .deny }
        let allowed = await Dialogs.confirm(title: "Let \(origin.host) use your \(kinds.joined(separator: " and "))?",
                                            message: "You can change this later with the lock in the address bar.", yes: "Allow")
        // Nothing about private tabs is remembered.
        if !store.isPrivate(id) { for kind in kinds { store.setPermission(kind, for: origin.host, allowed) } }
        return allowed ? .grant : .deny
    }

    func webView(_ webView: WKWebView, contextMenuConfigurationFor element: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
        guard let link = element.linkURL, link.scheme == "http" || link.scheme == "https" else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
            let open = UIAction(title: "Open in new tab", image: UIImage(systemName: "plus.square.on.square")) { _ in
                guard let self else { return }
                self.store?.openLink(link, from: self.id, activate: false)
            }
            let show = UIAction(title: "Open in new tab and show it", image: UIImage(systemName: "arrow.up.forward.square")) { _ in
                guard let self else { return }
                self.store?.openLink(link, from: self.id, activate: true)
            }
            guard let self else { return UIMenu(children: suggested) }
            let isSplit = self.store?.workspace.pair(of: self.id) != nil
            let beside = UIAction(title: isSplit ? "Open in the other half" : "Open in split screen",
                                  image: UIImage(systemName: "rectangle.split.2x1")) { _ in
                self.store?.openBeside(link, from: self.id)
            }
            let hidden = UIAction(title: "Open in private tab", image: UIImage(systemName: "eyeglasses")) { _ in
                self.store?.newPrivateTab(link)
            }
            return UIMenu(children: [UIMenu(options: .displayInline, children: [open, show, beside, hidden])] + suggested)
        }
    }
}
