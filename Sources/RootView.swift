import SwiftUI

/// The whole screen: address bar on top, tab strip on the left, page in the rest.
struct RootView: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var showsWorkspaces = false
    /// Names are showing without being pinned, floating over the page.
    @State private var isFloating = false
    /// A mouse pointer opened the names, so they go away again when it leaves.
    @State private var isHovering = false
    @State private var hoverTask: Task<Void, Never>?
    /// Where the address bar is, so suggestions can hang under it.
    @State private var addressFrame = CGRect.zero

    /// How much of the bottom the keyboard covers.
    @State private var keyboard: CGFloat = 0
    @State private var size = CGSize.zero

    private var theme: Theme { store.theme }
    private var isPinned: Bool { store.state.isTabListPinned }
    private var isFull: Bool { store.isPageOnly }
    private var isBottom: Bool { store.state.barAtBottom == true }
    /// The strip has a place of its own beside the page, and isn't just floating over it.
    private var hasStrip: Bool { !isFull && (isPinned || store.state.hidesStrip != true) }

    private var page: some View {
        PageArea()
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: hasStrip && !isBottom ? 12 : 0, bottomLeadingRadius: hasStrip && isBottom ? 12 : 0, style: .continuous))
            // While the strip's edge is being dragged, the page waits. It gets its new width at the end.
            .padding(.leading, !hasStrip ? 0 : isPinned ? CGFloat(store.state.stripWidth ?? Double(TabStrip.standard)) : TabStrip.narrow)
            .ignoresSafeArea(.container, edges: isFull ? .all : isBottom ? .trailing : [.bottom, .trailing])
            // The strip moves smoothly over the page. The page itself changes width in one step, because web pages stutter otherwise.
            .transaction { $0.animation = nil }
    }

    @ViewBuilder private var bar: some View {
        if !isFull {
            TopBar(showsWorkspaces: $showsWorkspaces, addressFrame: $addressFrame)
                .background(theme.bar)
                // Typing at the bottom needs the bar above the keyboard.
                .offset(y: isBottom && store.isEditingAddress ? -keyboard : 0)
                .frame(height: store.isBarAway ? 0 : 52, alignment: isBottom ? .top : .bottom)
                .opacity(store.isBarAway ? 0 : 1)
                .allowsHitTesting(!store.isBarAway)
                .transaction { $0.animation = nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isBottom { bar }
            ZStack(alignment: .leading) {
                page
                if isFloating && !isHovering && !isPinned {
                    Color.black.opacity(0.38)
                        .ignoresSafeArea()
                        .onTapGesture { setFloating(false) }
                        .accessibilityLabel("Close tab names")
                        .accessibilityAddTraits(.isButton)
                        .transition(.opacity)
                        .zIndex(1)
                }
                if hasStrip || isFloating {
                    TabStrip(isWide: (isPinned && !isFull) || isFloating, toggle: toggleStrip, togglePin: togglePin, picked: { if !isHovering { setFloating(false) } })
                        // The shadow belongs to the background alone, or every label would cast one too.
                        .background {
                            (isFloating ? theme.side : theme.bar)
                                .shadow(color: .black.opacity(isFloating ? 0.35 : 0), radius: 17, x: 10)
                                .ignoresSafeArea(.container, edges: isFull ? [.vertical, .leading] : isBottom ? .leading : [.bottom, .leading])
                        }
                        .onHover(perform: hover)
                        .simultaneousGesture(stripSwipe)
                        .transition(.move(edge: .leading))
                        .zIndex(2)
                } else if isFull {
                    handle.zIndex(3)
                }
            }
            if isBottom { bar.zIndex(4) }
        }
        .overlay(alignment: isBottom ? .bottomLeading : .topLeading) {
            if showsWorkspaces && !isFull {
                ZStack(alignment: isBottom ? .bottomLeading : .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { showsWorkspaces = false }
                    WorkspaceMenu(isShown: $showsWorkspaces).padding(.leading, 12)
                }
                .padding(isBottom ? .bottom : .top, 54)
            }
        }
        .overlay(alignment: isBottom ? .bottomTrailing : .topTrailing) {
            if let panel = store.panel, !isFull {
                ZStack(alignment: isBottom ? .bottomTrailing : .topTrailing) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { store.panel = nil }
                    PanelView(panel: panel).padding(.trailing, 12).padding(isBottom ? .top : .bottom, 12)
                }
                .padding(isBottom ? .bottom : .top, 54)
            }
        }
        .overlay(alignment: isBottom ? .bottomLeading : .topLeading) {
            if let typed = store.typed, !isFull {
                ZStack(alignment: isBottom ? .bottomLeading : .topLeading) {
                    // Next to the suggestions there's still the page: a tap there stops typing.
                    Color.clear.contentShape(Rectangle()).onTapGesture { store.stopTyping() }
                        .padding(isBottom ? .bottom : .top, isBottom ? max(size.height - addressFrame.minY, 54) + 6 : 54)
                    SuggestionList(typed: typed)
                        .frame(width: max(addressFrame.width, 300))
                        .offset(x: addressFrame.minX, y: isBottom ? addressFrame.minY - 6 - size.height : addressFrame.maxY + 6)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .coordinateSpace(name: "root")
        .overlay(alignment: .bottom) { if store.notice == nil { StoreOffer() } }
        .overlay(alignment: .bottom) { noticeBar }
        .foregroundStyle(theme.text)
        .tint(theme.tint)
        .background(theme.bar.ignoresSafeArea())
        .background { shortcuts }
        .background {
            EdgeSwipes(left: swipes.left != .nothing, right: swipes.right != .nothing) { isLeft in swiped(isLeft ? swipes.left : swipes.right) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            // A small floating keyboard doesn't reach the bottom, and covers nothing that matters.
            let screen = UIScreen.main.bounds
            keyboard = frame.maxY >= screen.maxY - 1 ? max(0, screen.maxY - frame.minY - (Dialogs.topController()?.view.safeAreaInsets.bottom ?? 0)) : 0
        }
        // Web pages move themselves out of the keyboard's way.
        .ignoresSafeArea(.keyboard)
        .animation(.easeOut(duration: 0.18), value: store.notice)
        .onChange(of: store.picked == nil) { _, isDone in if !isPinned { isHovering = false; setFloating(!isDone) } }
        .onChange(of: isPinned) { if isPinned { isFloating = false } }
        .onChange(of: showsWorkspaces) { if showsWorkspaces { store.panel = nil } }
        .statusBarHidden(isFull || store.state.hidesStatusBar == true)
        .task {
            store.start()
            showForScreenshot()
        }
        .sheet(item: $store.editor) { editor in
            EditorSheet(editor: editor).environmentObject(store)
        }
    }

    /// What the edges do. Going back and forward together is WebKit's own swipe, so nothing else may listen then.
    private var swipes: (left: EdgeSwipe, right: EdgeSwipe) {
        let left = store.state.onLeftSwipe, right = store.state.onRightSwipe
        return left == .back && right == .forward ? (.nothing, .nothing) : (left, right)
    }

    private func swiped(_ action: EdgeSwipe) {
        switch action {
        case .tabs: if !isPinned || isFull { isHovering = false; setFloating(true) }
        case .back: store.activePage?.goBack()
        case .forward: store.activePage?.goForward()
        case .search:
            store.isPageOnly = false
            store.panel = .tabSearch
        case .nothing: break
        }
    }

    /// A finger across the strip: to the right opens the names, to the left closes them, or puts the icons away.
    private var stripSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                let across = drag.translation.width
                guard abs(across) > 40, abs(across) > 1.5 * abs(drag.translation.height), store.dragged == nil, store.liveStripWidth == nil,
                      drag.startLocation.x < store.stripWidth - 24 else { return }
                if across > 0 {
                    if !isPinned, !isFloating { isHovering = false; setFloating(true) }
                } else if isFloating {
                    setFloating(false)
                } else if !isPinned, !isFull {
                    withAnimation(.easeOut(duration: 0.2)) { store.set(\.hidesStrip, true) }
                    store.show(Notice(text: store.state.onLeftSwipe == .tabs ? "Swipe from the left edge to see your tabs" : "The button on the left of the address bar shows your tabs"))
                }
            }
    }

    private func setFloating(_ on: Bool) {
        guard on != isFloating else { return }
        withAnimation(.easeOut(duration: 0.2)) { isFloating = on }
    }

    private func hover(_ isOver: Bool) {
        hoverTask?.cancel()
        guard store.state.opensOnHover != false, !isPinned, store.picked == nil, isFloating || hasStrip else { return }
        // A short wait, so passing by on the way to something else doesn't open it.
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(isOver ? 160 : 300))
            guard !Task.isCancelled else { return }
            if isOver, !isFloating {
                isHovering = true
                setFloating(true)
            } else if !isOver, isHovering {
                setFloating(false)
                isHovering = false
            }
        }
    }

    private func toggleStrip() {
        isHovering = false
        withAnimation(.easeOut(duration: 0.2)) {
            if isPinned, !isFull {
                store.setTabListPinned(false)
                isFloating = false
            } else {
                isFloating.toggle()
            }
        }
    }

    private func togglePin() {
        withAnimation(.easeOut(duration: 0.2)) {
            isFloating = isPinned
            store.setTabListPinned(!isPinned)
        }
    }

    /// Tests/launch.sh uses this to get a picture of things that need a tap.
    private func showForScreenshot() {
        switch ProcessInfo.processInfo.environment["LINDERO_SHOW"] {
        case "tabs": isFloating = true
        case "bottom":
            store.set(\.barAtBottom, true)
            store.panel = .tabSearch
        case "bottomtyping":
            store.set(\.barAtBottom, true)
            store.focusAddressBar()
            Task { try? await Task.sleep(for: .seconds(6)); store.addressTyped("web") }
        case "nostrip": store.set(\.hidesStrip, true)
        case "widestrip":
            store.setStripWidth(430)
            store.setTabListPinned(true)
        case "synced": store.editor = .sync
        case "halves":
            // Into a split and out of it again and again: the page must be on screen every time.
            Task {
                try? await Task.sleep(for: .seconds(12))
                guard let first = store.workspace.activeTab?.id, let other = store.workspace.tabs.first(where: { $0.url != nil && $0.id != first })?.id else { return }
                var blank = 0
                for round in 0..<12 {
                    store.select(first)
                    store.splitWith(other, onLeft: round % 2 == 0)
                    try? await Task.sleep(for: .milliseconds(round % 3 == 0 ? 20 : 700))
                    if round % 2 == 1 { store.swapHalves(first) }
                    try? await Task.sleep(for: .milliseconds(700))
                    for id in [first, other] where store.loaded[id]?.webView.window == nil { blank += 1 }
                    store.closeHalf(other)
                    try? await Task.sleep(for: .milliseconds(400))
                    if store.loaded[first]?.webView.window == nil { blank += 1 }
                }
                Extensions.shared.log("HALVES blank \(blank), tabs \(store.workspace.tabs.count)")
                store.splitWith(other)
            }
        case "extensions": store.panel = .extensions
        case "split": store.toggleSplit()
        case "pair":
            if let other = store.workspace.tabs.first(where: { $0.url != nil && $0.id != store.activeTabID }) { store.splitWith(other.id) }
            isFloating = true
        case "picking": store.startPicking(with: store.activeTabID)
        case "search": store.panel = .tabSearch
        case "typing": store.focusAddressBar(); Task { try? await Task.sleep(for: .seconds(6)); store.addressTyped("web") }
        case "site": store.showsSite = true
        case "private": store.newPrivateTab(URL(string: "https://example.com"))
        case "screenshot": Task { try? await Task.sleep(for: .seconds(12)); store.takeScreenshot() }
        case "back":
            // Three ways to get to another page, and whether the back button knows about each.
            Task {
                try? await Task.sleep(for: .seconds(15))
                for (name, step) in [("link", "location.href = 'https://example.org/'"), ("inside", "history.pushState({}, '', '/inside')"),
                                     ("broken", "location.href = 'https://nothing.invalid/'")] {
                    guard let page = store.activePage else { return }
                    _ = try? await page.webView.evaluateJavaScript(step + "; 0")
                    try? await Task.sleep(for: .seconds(10))
                    Extensions.shared.log("BACK \(name): button \(page.canGoBack), WebKit \(page.webView.canGoBack), list \(page.webView.backForwardList.backList.count), failed \(page.failure != nil)")
                }
                for _ in 0..<3 {
                    store.activePage?.goBack()
                    try? await Task.sleep(for: .seconds(4))
                    Extensions.shared.log("BACK went to \(store.activePage?.url?.absoluteString ?? "nothing"), button \(store.activePage?.canGoBack == true)")
                }
            }
        case "wholepage":
            Task {
                try? await Task.sleep(for: .seconds(12))
                store.saveWholePage(asPicture: true)
                store.saveWholePage(asPicture: false)
            }
        case "download":
            store.set(\.sortsDownloads, true)
            store.set(\.showsDownloadsWhenDone, true)
            store.open(URL(string: "https://github.com/roturbo-tg/lindero/releases/download/v0.4.1/Lindero.ipa")!)
        case "editfavorites": store.editor = .favorites
        case "reload":
            // Keeps loading the page again until an extension has finished getting ready.
            Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(6))
                    Extensions.shared.log("Page says \(store.activePage?.webView.title ?? "nothing")")
                    store.activePage?.reload()
                }
            }
        case let name? where name.hasPrefix("ways:"):
            // Tests/opener is an extension whose pop-up opens a page in another way each time.
            Task {
                await Extensions.shared.add(file: URL(fileURLWithPath: String(name.dropFirst(5))), asks: false)
                try? await Task.sleep(for: .seconds(5))
                guard let item = Extensions.shared.items.last else { return Extensions.shared.log("WAYS: not added") }
                for way in 0..<8 {
                    let before = store.workspace.tabs.count
                    Extensions.shared.run(item)
                    try? await Task.sleep(for: .seconds(7))
                    let isOpen = Dialogs.topController()?.view.window != nil && store.workspace.tabs.count == before
                    Extensions.shared.log("WAY \(way): \(store.workspace.tabs.count - before) new, now \(store.workspace.activeTab?.url ?? "nothing")\(isOpen ? ", pop-up stayed" : "")")
                    Extensions.shared.closePopup()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        case let name? where name.hasPrefix("sync:"):
            Task {
                try? await Task.sleep(for: .seconds(4))
                do {
                    try await Sync.shared.connect(String(name.dropFirst(5)), keepsMine: false)
                    Extensions.shared.log("SYNC \(Sync.shared.status)")
                } catch { Extensions.shared.log("SYNC failed: \(error.localizedDescription)") }
            }
        case let name? where name.hasPrefix("install:"):
            // Adds extensions from the store, waits for them, then opens the last one's pop-up.
            Task {
                for id in name.dropFirst(8).split(separator: ",") { await Extensions.shared.addFromStore(String(id), asks: false) }
                store.activePage?.reload()
                try? await Task.sleep(for: .seconds(20))
                if let last = Extensions.shared.items.last { Extensions.shared.run(last) }
                try? await Task.sleep(for: .seconds(15))
                await Extensions.shared.logState()
            }
        case "history": store.panel = .history
        case "downloads": store.panel = .downloads
        case "favorites": store.panel = .favorites
        case "settings": store.editor = .settings
        default: break
        }
    }

    /// Brings everything back after "hide everything but the page".
    private var handle: some View {
        Button { store.isPageOnly = false } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 24, height: 84)
                .background(theme.bar, in: UnevenRoundedRectangle(bottomTrailingRadius: 14, topTrailingRadius: 14, style: .continuous))
                .frame(width: 44, height: 96, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bring back tabs and address bar")
        .frame(maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 180)
        .ignoresSafeArea(.container, edges: .leading)
    }

    @ViewBuilder private var noticeBar: some View {
        if let notice = store.notice {
            HStack(spacing: 14) {
                Text(notice.text).lineLimit(2)
                if let file = notice.file {
                    ShareLink(item: file) { Text("Open or share").fontWeight(.semibold) }.frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 50)
            .background(theme.menu, in: Capsule())
            .shadow(radius: 12)
            .padding(20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// For when a keyboard is attached. The keys match Edge's.
    private var shortcuts: some View {
        ZStack {
            Button("New tab") { store.newTab() }.keyboardShortcut("t")
            Button("Reopen closed tab") { store.reopenClosedTab() }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Search tabs") { store.perform(.tabSearch) }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("New private tab") { store.newPrivateTab() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Close tab") { store.closeUnlessPinned(store.activeTabID) }.keyboardShortcut("w")
            Button("Address bar") { store.focusAddressBar() }.keyboardShortcut("l")
            Button("Reload") { store.activePage?.reload() }.keyboardShortcut("r")
            Button("Find") { store.activePage?.find() }.keyboardShortcut("f")
            Button("Next tab") { store.selectNeighbour(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Previous tab") { store.selectNeighbour(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}
