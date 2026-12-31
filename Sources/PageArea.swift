import SwiftUI
import WebKit

struct PageArea: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let shown = store.workspace.visibleTabIDs
        if shown.count == 2 {
            SplitPages(first: shown[0], second: shown[1])
        } else {
            Pane(id: shown[0])
        }
    }
}

/// One tab's page, or the new tab page.
private struct Pane: View {
    @EnvironmentObject private var store: BrowserStore
    let id: UUID

    var body: some View {
        if let page = store.loaded[id] {
            LoadedPage(page: page)
        } else if store.workspace.tabs.first(where: { $0.id == id })?.url == nil {
            NewTabPage()
        } else {
            store.theme.menu
        }
    }
}

/// Two tabs with a divider that can be dragged: side by side, or stacked when the iPad is upright.
private struct SplitPages: View {
    @EnvironmentObject private var store: BrowserStore
    let first: UUID
    let second: UUID
    /// Set while the divider is being dragged.
    @State private var dragged: Double?
    private let gap: CGFloat = 14

    var body: some View {
        GeometryReader { space in
            let isWide = space.size.width > space.size.height
            let length = (isWide ? space.size.width : space.size.height) - gap
            let share = dragged ?? store.workspace.splitShare ?? 0.5
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                half(first).frame(width: isWide ? length * share : nil, height: isWide ? nil : length * share)
                divider(isWide: isWide)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("split"))
                        .onChanged { drag in
                            let at = isWide ? drag.location.x : drag.location.y
                            dragged = min(max((at - gap / 2) / length, 0.2), 0.8)
                        }
                        .onEnded { _ in
                            if let dragged { store.setSplitShare(dragged) }
                            dragged = nil
                        })
                half(second)
            }
            .coordinateSpace(name: "split")
        }
        .background(store.theme.bar)
    }

    private func half(_ id: UUID) -> some View {
        Pane(id: id)
            .id(id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                // The half that the address bar belongs to.
                if id == store.activeTabID {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(store.theme.tint, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .background(TouchWatcher { if id != store.activeTabID { store.select(id) } })
    }

    private func divider(isWide: Bool) -> some View {
        ZStack {
            store.theme.bar
            Capsule().fill(store.theme.muted).frame(width: isWide ? 4 : 44, height: isWide ? 44 : 4)
        }
        .frame(width: isWide ? gap : nil, height: isWide ? nil : gap)
        .contentShape(Rectangle().inset(by: -10))
        .accessibilityLabel("Divider")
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

/// Holds whichever web view belongs to the active tab.
private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ holder: UIView, context: Context) {
        guard holder.subviews.first !== webView else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = holder.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(webView)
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
