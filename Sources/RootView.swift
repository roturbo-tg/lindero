import SwiftUI

/// The whole screen: address bar on top, tab strip on the left, page in the rest.
struct RootView: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var showsWorkspaces = false
    @State private var showsTabList = false
    @State private var isFull = false

    private var theme: Theme { store.theme }
    private var isPinned: Bool { store.state.isTabListPinned }

    var body: some View {
        VStack(spacing: 0) {
            if !isFull {
                TopBar(showsWorkspaces: $showsWorkspaces, isFull: $isFull)
            }
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if !isFull {
                        if isPinned {
                            TabList(close: closeTabList, picked: {}).frame(width: 296)
                        } else {
                            TabRail(open: { slide(true) }).frame(width: 56)
                        }
                    }
                    PageArea()
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: isFull ? 0 : 12, style: .continuous))
                        .ignoresSafeArea(.container, edges: isFull ? .all : [.bottom, .trailing])
                }
                if showsTabList && !isPinned && !isFull {
                    Color.black.opacity(0.38)
                        .ignoresSafeArea()
                        .onTapGesture { slide(false) }
                        .accessibilityLabel("Close tab list")
                        .accessibilityAddTraits(.isButton)
                        .transition(.opacity)
                        .zIndex(1)
                    TabList(close: closeTabList, picked: { slide(false) })
                        .frame(width: 296)
                        .background(theme.side.ignoresSafeArea(.container, edges: [.bottom, .leading]))
                        .shadow(color: .black.opacity(0.35), radius: 17, x: 10)
                        .transition(.move(edge: .leading))
                        // Without its own level, a view on its way out drops behind the page.
                        .zIndex(2)
                }
                if isFull { handle.zIndex(3) }
            }
        }
        .overlay(alignment: .topLeading) {
            if showsWorkspaces && !isFull {
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { showsWorkspaces = false }
                    WorkspaceMenu(isShown: $showsWorkspaces).padding(.leading, 12)
                }
                .padding(.top, 54)
            }
        }
        .overlay(alignment: .bottom) { noticeBar }
        .foregroundStyle(theme.text)
        .tint(theme.tint)
        .background(theme.bar.ignoresSafeArea())
        .background { shortcuts }
        // Web pages move themselves out of the keyboard's way.
        .ignoresSafeArea(.keyboard)
        .animation(.easeOut(duration: 0.18), value: store.notice)
        // Once pinned, the floating copy is done. Otherwise both would animate at once on closing.
        .onChange(of: isPinned) { if isPinned { showsTabList = false } }
        .statusBarHidden(isFull || store.state.hidesStatusBar == true)
        .task { store.start() }
        .sheet(item: $store.editor) { editor in
            EditorSheet(editor: editor).environmentObject(store)
        }
    }

    private func slide(_ isOpen: Bool) {
        withAnimation(.easeOut(duration: 0.18)) { showsTabList = isOpen }
    }

    /// The floating list slides away. The pinned one switches at once, because web pages stutter when their width is animated.
    private func closeTabList() {
        if isPinned { store.setTabListPinned(false) } else { slide(false) }
    }

    /// Brings everything back after "hide everything but the page".
    private var handle: some View {
        Button { isFull = false } label: {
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
            Button("Close tab") { store.closeTab(store.activeTabID) }.keyboardShortcut("w")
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
