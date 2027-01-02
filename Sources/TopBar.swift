import SwiftUI
import UIKit
import WebKit

struct TopBar: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var extensions = Extensions.shared
    @Binding var showsWorkspaces: Bool
    @Binding var addressFrame: CGRect

    var body: some View {
        // The width decides how many of the chosen buttons fit beside a usable address bar.
        GeometryReader { space in bar(width: space.size.width) }
            .frame(height: 52)
            // The iPad's rounded screen corners would clip anything closer to the edge.
            .padding(.horizontal, 12)
    }

    private func bar(width: CGFloat) -> some View {
        let theme = store.theme
        let pinned = store.state.workspaces.filter(\.isPinned)
        let isStripHidden = store.state.hidesStrip == true && !store.state.isTabListPinned
        let room = width - CGFloat(pinned.count + 1) * 44 - 5 * 48 - 220 - (isStripHidden ? 48 : 0)
        let fitting = max(0, Int(room / 48))
        let buttons = extensions.items.filter { $0.isPinned && $0.isOn }.prefix(fitting)
        let items = store.state.bar.prefix(fitting - buttons.count)
        return HStack(spacing: 4) {
            if isStripHidden {
                IconButton(symbol: "sidebar.left", label: "Show the tab column", size: 18) { withAnimation(.easeOut(duration: 0.2)) { store.set(\.hidesStrip, nil) } }
            }
            HStack(spacing: 0) {
                IconButton(symbol: "square.on.square", label: "All workspaces") { showsWorkspaces.toggle() }
                ForEach(pinned) { workspace in
                    let isOn = workspace.id == store.workspace.id
                    Button { store.selectWorkspace(workspace.id) } label: {
                        WorkspaceBadge(workspace: workspace)
                            .frame(width: 44, height: 44)
                            .background(isOn ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Workspace \(workspace.name)")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .contextMenu {
                        Button("Edit workspace", systemImage: "pencil") { store.editor = .workspace(workspace) }
                        Button("Hide from top bar", systemImage: "pin.slash") {
                            store.updateWorkspace(workspace.id) { $0.isPinned = false }
                        }
                    }
                }
            }
            .background(theme.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let page = store.activePage {
                PageButtons(page: page)
            } else {
                IconButton(symbol: "arrow.left", label: "Back") {}.disabled(true).opacity(0.35)
                IconButton(symbol: "arrow.clockwise", label: "Reload") {}.disabled(true).opacity(0.35)
            }

            address(theme)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("root")) } action: { addressFrame = $0 }

            ForEach(Array(buttons)) { ExtensionButton(item: $0) }
            ForEach(Array(items)) { item in
                BarButton(item: item)
                    .contextMenu {
                        Button("Hide from top bar", systemImage: "eye.slash") { store.setBar(store.state.bar.filter { $0 != item }) }
                        Button("Customize top bar", systemImage: "slider.horizontal.3") { store.editor = .settings }
                    }
            }
            moreMenu
        }
        .frame(height: 52)
    }

    private func address(_ theme: Theme) -> some View {
        let url = store.workspace.activeTab?.url
        let isFavorite = url.map(store.state.isFavorite) ?? false
        return HStack(spacing: 8) {
            if let page = store.activePage {
                Button { store.showsSite = true } label: { LockIcon(page: page) }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .popover(isPresented: $store.showsSite) { SitePanel(page: page).environmentObject(store) }
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
            }
            AddressField(text: url ?? "", tabID: store.activeTabID,
                         focusCount: store.focusAddress, blurCount: store.blurAddress, muted: theme.muted,
                         typed: { store.addressTyped($0) }, editing: { store.isEditingAddress = $0 }, go: { store.go($0) })
            if url != nil {
                Button { store.toggleFavorite() } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isFavorite ? theme.tint : theme.text)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
            }
        }
        .padding(.leading, store.activePage == nil ? 16 : 2)
        .padding(.trailing, url == nil ? 16 : 6)
        .frame(height: 40)
        .background(theme.field, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { store.focusAddressBar() }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let across = drag.translation.width
            guard !store.isEditingAddress, abs(across) > 50, abs(across) > 2 * abs(drag.translation.height) else { return }
            switch store.state.onBarSwipe {
            case .nothing: break
            case .tabs: store.selectNeighbour(across < 0 ? 1 : -1)
            case .workspaces: store.selectNextWorkspace(across < 0 ? 1 : -1)
            }
        })
    }

    private var moreMenu: some View {
        Menu {
            Section {
                entry(.newTab)
                entry(.closeTab)
                entry(.privateTab)
                entry(.reopenTab)
                entry(.tabSearch)
            }
            Section {
                entry(.extensions)
                entry(.favorites)
                entry(.history)
                entry(.downloads)
            }
            if let page = store.activePage {
                Section("Zoom: \(Int((page.zoom * 100).rounded()))%") {
                    entry(.zoomIn)
                    entry(.zoomOut)
                    if page.zoom != 1 { Button("Back to 100%", systemImage: "1.magnifyingglass") { page.resetZoom() } }
                }
                Section {
                    entry(.find)
                    if let url = page.url { ShareLink(item: url) }
                    entry(.print)
                    entry(.screenshot)
                    entry(.mobileSite)
                    entry(.split)
                    entry(.pageOnly)
                }
            }
            Section {
                Button("Settings", systemImage: "gearshape") { store.editor = .settings }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More")
    }

    private func entry(_ item: BarItem) -> some View {
        Button(item.title, systemImage: item.symbol) { store.perform(item) }
            .disabled(item == .reopenTab && store.state.recentlyClosed.isEmpty)
    }
}

/// One of the buttons chosen for the top bar.
private struct BarButton: View {
    @EnvironmentObject private var store: BrowserStore
    let item: BarItem

    var body: some View {
        if item == .share {
            if let url = store.activePage?.url {
                ShareLink(item: url) {
                    Image(systemName: item.symbol).font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
            } else {
                IconButton(symbol: item.symbol, label: item.title, size: 17) {}.disabled(true).opacity(0.35)
            }
        } else {
            let isOff = !isAvailable
            IconButton(symbol: item.symbol, label: item.title, size: 17) { store.perform(item) }
                .background(isOpen ? store.theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isOff)
                .opacity(isOff ? 0.35 : 1)
        }
    }

    private var isOpen: Bool {
        switch item {
        case .extensions: return store.panel == .extensions
        case .split: return store.workspace.visibleTabIDs.count > 1
        case .tabSearch: return store.panel == .tabSearch
        case .favorites: return store.panel == .favorites
        case .history: return store.panel == .history
        case .downloads: return store.panel == .downloads
        default: return false
        }
    }

    private var isAvailable: Bool {
        switch item {
        case .closeTab: return store.workspace.activeTab?.pinned != true && (store.workspace.activeTab?.url != nil || store.workspace.tabs.count > 1)
        case .find, .zoomIn, .zoomOut, .mobileSite, .print, .screenshot: return store.activePage != nil
        case .reopenTab: return !store.state.recentlyClosed.isEmpty
        default: return true
        }
    }
}

private struct PageButtons: View {
    @ObservedObject var page: WebTab

    var body: some View {
        // Read here, so the lists are made again whenever the page changes.
        let _ = (page.url, page.isLoading)
        button("arrow.left", "Back", page.backPages) { page.goBack() }
            .disabled(!page.canGoBack).opacity(page.canGoBack ? 1 : 0.35)
        if page.canGoForward {
            button("arrow.right", "Forward", page.forwardPages) { page.goForward() }
        }
        if page.isLoading {
            IconButton(symbol: "xmark", label: "Stop") { page.stop() }
        } else {
            IconButton(symbol: "arrow.clockwise", label: "Reload") { page.reload() }
        }
    }
}

private extension PageButtons {
    /// A tap goes one page. Held down, it lists them, and the finger can slide to one and let go.
    func button(_ symbol: String, _ label: String, _ pages: [WKBackForwardListItem], action: @escaping () -> Void) -> some View {
        Menu {
            ForEach(Array(pages.enumerated()), id: \.offset) { _, item in
                Button { page.go(to: item) } label: {
                    Text(item.title.flatMap { $0.isEmpty ? nil : $0 } ?? item.url.host() ?? item.url.absoluteString)
                    Text(item.url.host() ?? "")
                }
            }
        } label: {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        } primaryAction: { action() }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(label)
            .accessibilityHint("Hold for a list of pages")
    }
}

private struct LockIcon: View {
    @ObservedObject var page: WebTab

    var body: some View {
        let isSafe = page.isExtensionPage || (page.isSecure && page.url?.scheme == "https")
        Image(systemName: isSafe ? "lock.fill" : "exclamationmark.triangle")
            .font(.system(size: 13, weight: .semibold))
            .frame(width: 38, height: 40)
            .contentShape(Rectangle())
            .accessibilityLabel(isSafe ? "Secure connection. About this site" : "Not secure. About this site")
    }
}

/// UIKit's text field, because SwiftUI's can't select everything on the first tap.
private struct AddressField: UIViewRepresentable {
    let text: String
    let tabID: UUID
    let focusCount: Int
    let blurCount: Int
    let muted: Color
    /// nil when typing has ended.
    let typed: (String?) -> Void
    let editing: (Bool) -> Void
    let go: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        field.font = .systemFont(ofSize: 16)
        field.textColor = .white
        field.keyboardType = .webSearch
        field.returnKeyType = .go
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.clearButtonMode = .whileEditing
        field.accessibilityLabel = "Address and search"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        let old = context.coordinator.parent
        context.coordinator.parent = self
        field.attributedPlaceholder = NSAttributedString(string: "Search or enter web address",
                                                         attributes: [.foregroundColor: UIColor(muted)])
        if old.focusCount != focusCount {
            field.text = text
            DispatchQueue.main.async {
                field.becomeFirstResponder()
                field.selectAll(nil)
            }
        } else if old.tabID != tabID || old.blurCount != blurCount, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
        if !field.isFirstResponder { field.text = Self.short(text) }
    }

    static func short(_ text: String) -> String {
        text.hasPrefix("https://") ? String(text.dropFirst(8)) : text
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: AddressField
        init(_ parent: AddressField) { self.parent = parent }

        func textFieldDidBeginEditing(_ field: UITextField) {
            field.text = parent.text
            parent.editing(true)
            DispatchQueue.main.async { field.selectAll(nil) }
        }

        @objc func changed(_ field: UITextField) { parent.typed(field.text ?? "") }

        func textFieldDidEndEditing(_ field: UITextField) {
            field.text = AddressField.short(parent.text)
            parent.typed(nil)
            parent.editing(false)
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            let typed = field.text ?? ""
            field.resignFirstResponder()
            parent.go(typed)
            return true
        }
    }
}

// MARK: - Suggestions

/// Hangs under the address bar while typing.
struct SuggestionList: View {
    @EnvironmentObject private var store: BrowserStore
    let typed: String

    var body: some View {
        let found = Suggestions.local(typed, state: store.state, history: store.history)
        let words = store.searchWords.map { Suggestion(kind: .search, title: $0, text: $0) }
        if !typed.trimmingCharacters(in: .whitespaces).isEmpty, !(found + words).isEmpty {
            VStack(spacing: 0) {
                ForEach(found + words) { row($0) }
            }
            .padding(6)
            .background(store.theme.menu, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
        }
    }

    private func row(_ item: Suggestion) -> some View {
        Button { store.choose(item) } label: {
            HStack(spacing: 12) {
                icon(item).frame(width: 24)
                Text(item.title).font(.system(size: 16)).lineLimit(1).layoutPriority(1)
                if item.kind != .search {
                    Text(Suggestions.bare(item.text)).font(.system(size: 14)).foregroundStyle(store.theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if case .tab(_, let workspace) = item.kind {
                    Text(workspace == store.workspace.name ? "Switch to tab" : "Switch to tab in \(workspace)")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(store.theme.field, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    @ViewBuilder private func icon(_ item: Suggestion) -> some View {
        switch item.kind {
        case .search: Image(systemName: "magnifyingglass").foregroundStyle(store.theme.muted)
        case .history: Image(systemName: "clock").foregroundStyle(store.theme.muted)
        case .favorite: Image(systemName: "star").foregroundStyle(store.theme.muted)
        case .tab: TabIcon(tab: BrowserTab(title: item.title, url: item.text))
        }
    }
}

// MARK: - About this site

/// Under the lock: the connection, what the site may use, and what it has stored.
private struct SitePanel: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject var page: WebTab
    @State private var asksToClear = false

    var body: some View {
        let host = page.url?.host() ?? ""
        let site = SiteRule.host(in: host) ?? host
        let isSafe = page.isSecure && page.url?.scheme == "https"
        Form {
            Section {
                Label(isSafe ? "The connection is secure" : "The connection isn't secure", systemImage: isSafe ? "lock.fill" : "exclamationmark.triangle")
                if !isSafe {
                    Text("Others on the network could read what you send here. That's normal for a server at home.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(host).textCase(nil).font(.headline).foregroundStyle(.primary)
            }
            if !store.workspace.hidden, !host.isEmpty {
                Section {
                    permission("Camera", "camera", "camera", host)
                    permission("Microphone", "microphone", "mic", host)
                } footer: {
                    Text("Location isn't listed, because iPadOS asks about it by itself.")
                }
                Section {
                    Picker("Always open in", selection: Binding(get: { store.state.rule(for: host)?.workspaceID }, set: { new in
                        store.setRule(for: store.state.rule(for: host)?.site ?? site, workspace: new)
                    })) {
                        Text("Any workspace").tag(UUID?.none)
                        ForEach(store.state.workspaces.filter { !$0.hidden }) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
            }
            Section {
                Button("Clear this site's data", role: .destructive) { asksToClear = true }
                    .confirmationDialog("Clear \(host)'s data?", isPresented: $asksToClear, titleVisibility: .visible) {
                        Button("Clear", role: .destructive) { store.showsSite = false; store.clearSite(host) }
                    } message: {
                        Text("This signs you out of it.")
                    }
            }
        }
        .frame(width: 380, height: 480)
        .tint(store.theme.tint)
    }

    private func permission(_ title: String, _ kind: String, _ symbol: String, _ host: String) -> some View {
        Picker(selection: Binding(get: { store.permission(kind, for: host) }, set: { store.setPermission(kind, for: host, $0) })) {
            Text("Ask").tag(Bool?.none)
            Text("Allow").tag(Bool?.some(true))
            Text("Block").tag(Bool?.some(false))
        } label: { Label(title, systemImage: symbol) }
    }
}
