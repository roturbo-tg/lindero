import Combine
import UIKit
import WebKit

/// One loaded web page. Tabs that haven't been opened yet have none, so a long strip costs nothing.
@MainActor
final class WebTab: NSObject, ObservableObject {
    let id: UUID
    let webView: WKWebView
    private weak var store: BrowserStore?

    @Published private(set) var url: URL?
    @Published private(set) var isLoading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isSecure = false
    @Published private(set) var failure: String?
    @Published private(set) var usesMobileSite = false

    private var watchers = Set<AnyCancellable>()
    private var lastRequest: URL?
    private var downloadFiles: [ObjectIdentifier: URL] = [:]
    /// Hosts whose bad certificate the user accepted, until the app closes.
    private static var trustedHosts = Set<String>()

    static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        // Without a Safari version, some sites treat the page as an in-app view and refuse to sign in.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        return configuration
    }

    init(id: UUID, store: BrowserStore, configuration: WKWebViewConfiguration? = nil) {
        self.id = id
        self.store = store
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration ?? Self.makeConfiguration())
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isFindInteractionEnabled = true
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            self?.reload()
            refresh?.endRefreshing()
        }, for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        followSystemAppearance()
        watch()
    }

    /// The interface is always dark, but pages should go by the iPad's own light or dark setting.
    func followSystemAppearance() {
        webView.overrideUserInterfaceStyle = UIScreen.main.traitCollection.userInterfaceStyle
    }

    private func watch() {
        webView.publisher(for: \.url).sink { [weak self] value in
            guard let self, let value else { return }
            url = value
            store?.pageChanged(id, url: value, title: nil)
        }.store(in: &watchers)
        webView.publisher(for: \.title).sink { [weak self] value in
            guard let self, let value, !value.isEmpty else { return }
            store?.pageChanged(id, url: nil, title: value)
        }.store(in: &watchers)
        webView.publisher(for: \.isLoading).sink { [weak self] in self?.isLoading = $0 }.store(in: &watchers)
        webView.publisher(for: \.estimatedProgress).sink { [weak self] in self?.progress = $0 }.store(in: &watchers)
        webView.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watchers)
        webView.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watchers)
        webView.publisher(for: \.hasOnlySecureContent).sink { [weak self] in self?.isSecure = $0 }.store(in: &watchers)
    }

    // MARK: Actions

    func load(_ url: URL) {
        failure = nil
        lastRequest = url
        self.url = url
        webView.load(URLRequest(url: url))
    }

    /// Brings back history and scroll position, or just loads the address.
    func restore(session: Data?, url: URL?) {
        if let session { webView.interactionState = session }
        if webView.backForwardList.currentItem == nil, let url { load(url) }
    }

    func reload() {
        if failure != nil, let target = lastRequest ?? url {
            load(target)
        } else if webView.url == nil, let url {
            load(url)
        } else {
            webView.reload()
        }
    }

    func stop() { webView.stopLoading() }
    func goBack() { failure = nil; webView.goBack() }
    func goForward() { failure = nil; webView.goForward() }
    func find() { webView.findInteraction?.presentFindNavigator(showingReplace: false) }

    func toggleMobileSite() {
        usesMobileSite.toggle()
        webView.reloadFromOrigin()
    }

    func saveSession() {
        if let data = webView.interactionState as? Data { Storage.saveSession(data, for: id) }
    }

    func close() {
        watchers.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    private func fetchIcon() {
        guard let page = webView.url else { return }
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
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = usesMobileSite ? .mobile : .desktop
        guard let target = action.request.url, let scheme = target.scheme?.lowercased() else { return (.cancel, preferences) }
        guard ["http", "https", "about", "blob", "data", "javascript"].contains(scheme) else {
            // mailto:, tel:, app links. Only when tapped, so a page can't open other apps by itself.
            if action.navigationType == .linkActivated { _ = await UIApplication.shared.open(target) }
            return (.cancel, preferences)
        }
        if action.shouldPerformDownload { return (.download, preferences) }
        if action.targetFrame?.isMainFrame == true {
            failure = nil
            lastRequest = target
        }
        return (.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        if !response.canShowMIMEType || header.lowercased().hasPrefix("attachment") { return .download }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { fetchIcon() }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let error = error as NSError
        // Stopped by the user, or turned into a download.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        failure = error.localizedDescription
        if let lastRequest {
            url = lastRequest
            store?.pageChanged(id, url: lastRequest, title: nil)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if store?.activeTabID == id {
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

    private var isActive: Bool { store?.activeTabID == id }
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
            return UIMenu(children: [UIMenu(options: .displayInline, children: [open, show])] + suggested)
        }
    }
}

// MARK: - Downloads

extension WebTab: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let name = (suggestedFilename as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ending = (name as NSString).pathExtension
        var file = Storage.downloads.appendingPathComponent(name)
        var copy = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = Storage.downloads.appendingPathComponent("\(base) \(copy)" + (ending.isEmpty ? "" : ".\(ending)"))
            copy += 1
        }
        downloadFiles[ObjectIdentifier(download)] = file
        store?.show(Notice(text: "Downloading \(file.lastPathComponent)"))
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloadFiles.removeValue(forKey: ObjectIdentifier(download)) else { return }
        store?.show(Notice(text: "Downloaded \(file.lastPathComponent)", file: file))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = downloadFiles.removeValue(forKey: ObjectIdentifier(download))?.lastPathComponent ?? "file"
        store?.show(Notice(text: "Couldn't download \(name): \(error.localizedDescription)"))
    }
}
