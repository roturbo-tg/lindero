import SwiftUI
import UIKit

struct TopBar: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var extensions = Extensions.shared
    @Binding var showsWorkspaces: Bool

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
        let room = width - CGFloat(pinned.count + 1) * 44 - 5 * 48 - 220
        let fitting = max(0, Int(room / 48))
        let buttons = extensions.items.filter { $0.isPinned && $0.isOn }.prefix(fitting)
        let items = store.state.bar.prefix(fitting - buttons.count)
        return HStack(spacing: 4) {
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
                LockIcon(page: page)
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
            }
            AddressField(text: url ?? "", tabID: store.activeTabID,
                         focusCount: store.focusAddress, muted: theme.muted) { store.go($0) }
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
        .padding(.leading, 16)
        .padding(.trailing, url == nil ? 16 : 6)
        .frame(height: 40)
        .background(theme.field, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { store.focusAddressBar() }
    }

    private var moreMenu: some View {
        Menu {
            Section {
                entry(.newTab)
                entry(.reopenTab)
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
        case .favorites: return store.panel == .favorites
        case .history: return store.panel == .history
        case .downloads: return store.panel == .downloads
        default: return false
        }
    }

    private var isAvailable: Bool {
        switch item {
        case .find, .zoomIn, .zoomOut, .mobileSite, .print: return store.activePage != nil
        case .reopenTab: return !store.state.recentlyClosed.isEmpty
        default: return true
        }
    }
}

private struct PageButtons: View {
    @ObservedObject var page: WebTab

    var body: some View {
        IconButton(symbol: "arrow.left", label: "Back") { page.goBack() }
            .disabled(!page.canGoBack).opacity(page.canGoBack ? 1 : 0.35)
        if page.canGoForward {
            IconButton(symbol: "arrow.right", label: "Forward") { page.goForward() }
        }
        if page.isLoading {
            IconButton(symbol: "xmark", label: "Stop") { page.stop() }
        } else {
            IconButton(symbol: "arrow.clockwise", label: "Reload") { page.reload() }
        }
    }
}

private struct LockIcon: View {
    @ObservedObject var page: WebTab

    var body: some View {
        let isSafe = page.isExtensionPage || (page.isSecure && page.url?.scheme == "https")
        Image(systemName: isSafe ? "lock.fill" : "exclamationmark.triangle")
            .font(.system(size: 13, weight: .semibold))
            .accessibilityLabel(isSafe ? "Secure connection" : "Not secure")
    }
}

/// UIKit's text field, because SwiftUI's can't select everything on the first tap.
private struct AddressField: UIViewRepresentable {
    let text: String
    let tabID: UUID
    let focusCount: Int
    let muted: Color
    let go: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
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
        } else if old.tabID != tabID, field.isFirstResponder {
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
            DispatchQueue.main.async { field.selectAll(nil) }
        }

        func textFieldDidEndEditing(_ field: UITextField) { field.text = AddressField.short(parent.text) }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            let typed = field.text ?? ""
            field.resignFirstResponder()
            parent.go(typed)
            return true
        }
    }
}
