import SwiftUI
import WebKit

struct PageArea: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        Group {
            if let pair = store.workspace.pair(of: store.activeTabID) {
                SplitPages(pair: pair)
            } else {
                Pane(id: store.activeTabID)
            }
        }
        .overlay { if store.draggedTab != nil { PageDrop() } }
        .background(MouseButtons { button in
            switch button {
            case .middle: break
            case .back: store.activePage?.goBack()
            case .forward: store.activePage?.goForward()
            }
        })
    }
}

/// One tab's page, or the new tab page.
private struct Pane: View {
    @EnvironmentObject private var store: BrowserStore
    let id: UUID
    /// The tab it shares the screen with.
    var partner: UUID?

    var body: some View {
        if let page = store.loaded[id] {
            LoadedPage(page: page)
        } else if store.tab(id)?.url != nil {
            store.theme.menu
        } else if let partner {
            TabChooser(empty: id, partner: partner)
        } else {
            NewTabPage()
        }
    }
}

/// Takes a tab that is dropped on a side of the page and opens it there. Nothing shows until the tab is really over the page.
private struct PageDrop: View {
    @EnvironmentObject private var store: BrowserStore
    /// nil when it's not over the page. Otherwise how far from the left, from 0 to 1.
    @State private var place: Double?

    var body: some View {
        ZStack {
            if let place {
                HStack(spacing: 0) {
                    zone(onLeft: true, isOn: place < 0.35)
                    Color.clear
                    zone(onLeft: false, isOn: place > 0.65)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
            TabDropArea { place = $0 } dropped: { at in
                let id = store.draggedTab
                store.dragEnded()
                guard let id, !store.isVisible(id), at < 0.35 || at > 0.65 else { return }
                store.splitWith(id, onLeft: at < 0.35)
            }
        }
        .animation(.easeOut(duration: 0.15), value: place == nil)
    }

    private func zone(onLeft: Bool, isOn: Bool) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(store.theme.tint.opacity(isOn ? 0.45 : 0.14))
            .overlay {
                Image(systemName: onLeft ? "rectangle.lefthalf.filled" : "rectangle.righthalf.filled")
                    .font(.system(size: 34, weight: .semibold)).foregroundStyle(store.theme.text)
            }
            .padding(10)
    }
}

/// On top of the page while a tab is dragged. Touches go through to the page, drags don't.
private struct TabDropArea: UIViewRepresentable {
    let moved: (Double?) -> Void
    let dropped: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Area {
        let view = Area()
        view.addInteraction(UIDropInteraction(delegate: context.coordinator))
        return view
    }
    func updateUIView(_ view: Area, context: Context) { context.coordinator.parent = self }

    final class Area: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let type = event?.type, [.touches, .hover, .scroll, .transform, .presses].contains(type) { return nil }
            return super.hitTest(point, with: event)
        }
    }

    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var parent: TabDropArea
        init(_ parent: TabDropArea) { self.parent = parent }

        private func place(_ session: UIDropSession, _ interaction: UIDropInteraction) -> Double {
            guard let view = interaction.view, view.bounds.width > 0 else { return 0.5 }
            return session.location(in: view).x / view.bounds.width
        }
        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool { session.localDragSession != nil }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            let at = place(session, interaction)
            parent.moved(at)
            return UIDropProposal(operation: at < 0.35 || at > 0.65 ? .move : .cancel)
        }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) { parent.moved(nil) }
        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) { parent.moved(nil) }
        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            let at = place(session, interaction)
            parent.moved(nil)
            parent.dropped(at)
        }
    }
}

/// Two tabs with a divider that can be dragged: side by side, or stacked when the iPad is upright.
private struct SplitPages: View {
    @EnvironmentObject private var store: BrowserStore
    let pair: TabPair
    /// Set while the divider is being dragged.
    @State private var dragged: Double?
    private let gap: CGFloat = 14

    var body: some View {
        GeometryReader { space in
            let isWide = pair.isStacked.map { !$0 } ?? (space.size.width > space.size.height)
            let length = (isWide ? space.size.width : space.size.height) - gap
            let share = dragged ?? pair.share ?? 0.5
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                half(pair.first, partner: pair.second).frame(width: isWide ? length * share : nil, height: isWide ? nil : length * share)
                divider(isWide: isWide)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split"))
                        .onChanged { drag in
                            let at = isWide ? drag.location.x : drag.location.y
                            dragged = min(max((at - gap / 2) / length, 0.2), 0.8)
                        }
                        .onEnded { _ in
                            if let dragged { store.updateSplit(pair.first) { $0.share = dragged } }
                            dragged = nil
                        })
                half(pair.second, partner: pair.first)
            }
            .coordinateSpace(name: "split")
        }
        .background(store.theme.bar)
    }

    private func half(_ id: UUID, partner: UUID) -> some View {
        let isOn = id == store.activeTabID
        return VStack(spacing: 0) {
            HalfBar(id: id, pair: pair, isOn: isOn)
            Pane(id: id, partner: partner).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .id(id)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            // The half that the address bar belongs to.
            if isOn {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(store.theme.tint, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .background(TouchWatcher { if !isOn { store.select(id) } })
    }

    private func divider(isWide: Bool) -> some View {
        ZStack {
            store.theme.bar
            Capsule().fill(store.theme.muted).frame(width: isWide ? 4 : 44, height: isWide ? 44 : 4)
        }
        .frame(width: isWide ? gap : nil, height: isWide ? nil : gap)
        .contentShape(Rectangle().inset(by: -10))
        .hoverEffect(.highlight)
        .accessibilityLabel("Divider")
    }
}

/// On top of each half: which tab it is, a menu, and a button that closes it.
private struct HalfBar: View {
    @EnvironmentObject private var store: BrowserStore
    let id: UUID
    let pair: TabPair
    let isOn: Bool

    var body: some View {
        let tab = store.tab(id) ?? BrowserTab()
        let isEmpty = tab.url == nil
        HStack(spacing: 0) {
            HStack(spacing: 9) {
                if !isEmpty { TabIcon(tab: tab).scaleEffect(0.85) }
                Text(isEmpty ? "Choose a tab" : tab.name).font(.system(size: 14, weight: isOn ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.leading, 12)
            Spacer(minLength: 4)
            Menu {
                Section {
                    Button("Swap the halves", systemImage: "arrow.left.arrow.right") { store.swapHalves(id) }
                    Picker("Layout", selection: Binding(get: { pair.isStacked }, set: { new in store.updateSplit(id) { $0.isStacked = new; $0.share = nil } })) {
                        Label("Automatic", systemImage: "ipad.landscape").tag(Bool?.none)
                        Label("Side by side", systemImage: "rectangle.split.2x1").tag(Bool?.some(false))
                        Label("Stacked", systemImage: "rectangle.split.1x2").tag(Bool?.some(true))
                    }
                    .pickerStyle(.menu)
                }
                Section {
                    Toggle(isOn: Binding(get: { pair.sendsLinks == true }, set: { on in store.updateSplit(id) { $0.sendsLinks = on ? true : nil } })) {
                        Label("Open first half's links in the other", systemImage: "arrow.right.square")
                    }
                }
                Section {
                    Button("Separate into two tabs", systemImage: "rectangle.split.2x1.slash") { store.endSplit(id) }
                    if !isEmpty { Button("Close this tab", systemImage: "xmark", role: .destructive) { store.closeTab(id) } }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 44, height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("Split screen options")
            Button { store.closeHalf(id) } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel("Close this half")
        }
        .frame(height: 38)
        .background(isOn ? store.theme.selected : store.theme.field)
    }
}

/// The empty half of a new split: every open tab of this workspace, to tap one.
private struct TabChooser: View {
    @EnvironmentObject private var store: BrowserStore
    let empty: UUID
    let partner: UUID

    var body: some View {
        let theme = store.theme
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Button { store.select(empty); store.focusAddressBar() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                        Text("Search or enter web address")
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(theme.field, in: Capsule())
                }
                .padding(.bottom, 10)
                let pinned = choices(store.workspace.pinnedItems.flatMap(\.tabs))
                if !pinned.isEmpty { title("Pinned"); rows(pinned) }
                ForEach(store.workspace.sections) { section in
                    let tabs = choices(section.tabs)
                    if !tabs.isEmpty {
                        if case .group(let group, _) = section { title(group.name, color: group.color.color) }
                        rows(tabs)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(theme.menu)
    }

    private func choices(_ tabs: [BrowserTab]) -> [BrowserTab] { tabs.filter { $0.id != empty && $0.id != partner && $0.url != nil } }

    private func title(_ text: String, color: Color? = nil) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            .foregroundStyle(color == nil ? store.theme.muted : Theme.ink)
            .padding(.horizontal, color == nil ? 0 : 10).padding(.vertical, 3)
            .background(color ?? .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.top, 12).padding(.bottom, 4).padding(.leading, 8)
    }

    private func rows(_ tabs: [BrowserTab]) -> some View {
        ForEach(tabs) { tab in
            Button { store.fillHalf(empty, with: tab.id) } label: {
                HStack(spacing: 12) {
                    TabIcon(tab: tab)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tab.name).font(.system(size: 16)).lineLimit(1)
                        Text(URL(string: tab.url ?? "")?.host() ?? "").font(.system(size: 13)).foregroundStyle(store.theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .hoverEffect(.highlight)
        }
    }
}

/// Notices a touch anywhere on top of it without taking it away from the web page.
private struct TouchWatcher: UIViewRepresentable {
    let touched: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WatchingView {
        let view = WatchingView()
        view.isUserInteractionEnabled = false
        view.recognizer = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.touch))
        view.recognizer.minimumPressDuration = 0
        view.recognizer.cancelsTouchesInView = false
        view.recognizer.delaysTouchesEnded = false
        view.recognizer.delegate = context.coordinator
        context.coordinator.view = view
        return view
    }
    func updateUIView(_ view: WatchingView, context: Context) { context.coordinator.touched = touched }
    static func dismantleUIView(_ view: WatchingView, coordinator: Coordinator) { view.recognizer.view?.removeGestureRecognizer(view.recognizer) }

    final class WatchingView: UIView {
        var recognizer: UILongPressGestureRecognizer!
        /// The recognizer sits on the window, which sees every touch before the page does.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var touched: () -> Void = {}
        weak var view: UIView?

        @objc func touch(_ recognizer: UIGestureRecognizer) { if recognizer.state == .began { touched() } }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view, let window = view.window else { return false }
            // Not when something else, such as a menu or a pop-up, is over the page.
            guard view.bounds.contains(touch.location(in: view)), touch.view?.isDescendant(of: window.rootViewController?.view ?? view) == true else { return false }
            return window.rootViewController?.presentedViewController == nil
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

private struct LoadedPage: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject var page: WebTab

    var body: some View {
        ZStack(alignment: .top) {
            WebViewHost(webView: page.webView)
            if let failure = page.failure {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 44))
                    Text("This page didn't open").font(.title2.weight(.semibold))
                    Text(failure).multilineTextAlignment(.center).foregroundStyle(store.theme.muted)
                    Button("Try again") { page.reload() }
                        .buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(Theme.ink)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(store.theme.menu)
            }
            if page.isLoading {
                GeometryReader { space in
                    Rectangle().fill(store.theme.tint).frame(width: space.size.width * max(page.progress, 0.05), height: 3)
                }
                .frame(height: 3)
                .allowsHitTesting(false)
            }
        }
    }
}

/// Puts a web page on screen.
private struct WebViewHost: UIViewRepresentable {
    let webView: PageView

    func makeUIView(context: Context) -> PageHolder { PageHolder() }
    func updateUIView(_ holder: PageHolder, context: Context) { holder.show(webView) }
    static func dismantleUIView(_ holder: PageHolder, coordinator: ()) { holder.leave() }
}

/// A web view can only be in one place. When the interface changes, such as into a split, there is an old and a new place for a moment,
/// and if the old one took the page back, the new one stayed blank. So the newest place on screen always wins, and looks again at every layout.
final class PageHolder: UIView {
    private static var count = 0
    private let number: Int
    private var page: PageView?
    private var isDone = false

    init() {
        Self.count += 1
        number = Self.count
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ new: PageView) {
        if page !== new {
            page?.holders.remove(self)
            if page?.superview === self { page?.removeFromSuperview() }
            page = new
            new.holders.add(self)
        }
        claim()
    }

    func claim() {
        guard !isDone, window != nil, let page else { return }
        if page.superview === self {
            if page.frame != bounds { page.frame = bounds }
            return
        }
        if let other = page.superview as? PageHolder {
            if !other.isDone, other.window != nil, other.number > number { return }
        } else if page.superview != nil, page.fullscreenState != .notInFullscreen {
            // A video in full screen has the page for now.
            return
        }
        page.frame = bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(page)
    }

    /// This place is going away. If the page is still shown somewhere else, it goes there.
    func leave() {
        isDone = true
        guard let page else { return }
        page.holders.remove(self)
        if page.superview === self { page.removeFromSuperview() }
        page.showAgain()
        self.page = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        claim()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        claim()
    }
}

private struct NewTabPage: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let theme = store.theme
        VStack(spacing: 26) {
            HStack(spacing: 14) {
                WorkspaceBadge(workspace: store.workspace, size: 40)
                Text(store.workspace.name).font(.system(size: 30, weight: .semibold)).lineLimit(1)
            }
            Button { store.focusAddressBar() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                    Text("Search or enter web address")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 22)
                .frame(height: 56)
                .frame(maxWidth: 560)
                .background(theme.field, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.menu)
    }
}
