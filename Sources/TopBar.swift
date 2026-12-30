import SwiftUI
import UIKit

struct TopBar: View {
    @EnvironmentObject private var store: BrowserStore
    @Binding var showsWorkspaces: Bool
    @Binding var isFull: Bool
    @State private var asksToClear = false

    var body: some View {
        let theme = store.theme
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                IconButton(symbol: "square.on.square", label: "All workspaces") { showsWorkspaces.toggle() }
                ForEach(store.state.workspaces.filter(\.isPinned)) { workspace in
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
                    .contextMenu { Button("Edit workspace", systemImage: "pencil") { store.editor = .workspace(workspace) } }
                }
            }
            .background(theme.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let page = store.activePage {
                PageButtons(page: page)
            } else {
                IconButton(symbol: "arrow.left", label: "Back") {}.disabled(true).opacity(0.35)
                IconButton(symbol: "arrow.clockwise", label: "Reload") {}.disabled(true).opacity(0.35)
            }

            HStack(spacing: 8) {
                if let page = store.activePage {
                    LockIcon(page: page)
                } else {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                }
                AddressField(text: store.workspace.activeTab?.url ?? "", tabID: store.activeTabID,
                             focusCount: store.focusAddress, muted: theme.muted) { store.go($0) }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(theme.field, in: Capsule())
            .contentShape(Capsule())
            .onTapGesture { store.focusAddressBar() }

            IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Hide everything but the page", size: 17) {
                showsWorkspaces = false
                isFull = true
            }
            moreMenu
        }
        .frame(height: 52)
        // The iPad's rounded screen corners would clip anything closer to the edge.
        .padding(.horizontal, 12)
        .confirmationDialog("Clear website data?", isPresented: $asksToClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.clearWebsiteData() }
        } message: {
            Text("This signs you out of every site and empties the cache. Your tabs, groups and workspaces stay.")
        }
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button("New tab", systemImage: "plus") { store.newTab() }
                Button("Reopen closed tab", systemImage: "arrow.uturn.backward") { store.reopenClosedTab() }
                    .disabled(store.state.recentlyClosed.isEmpty)
            }
            if let page = store.activePage {
                Section {
                    Button("Find on page", systemImage: "magnifyingglass") { page.find() }
                    if let url = page.url { ShareLink(item: url) }
                    Button("Switch desktop or mobile site", systemImage: "ipad.and.iphone") { page.toggleMobileSite() }
                }
            }
            Section {
                Picker(selection: Binding(get: { store.state.searchEngine }, set: { store.setSearchEngine($0) })) {
                    ForEach(SearchEngine.allCases, id: \.self) { Text($0.name) }
                } label: {
                    Label("Search with", systemImage: "text.magnifyingglass")
                }
                .pickerStyle(.menu)
                Toggle("Show status bar", systemImage: "clock", isOn: Binding(
                    get: { store.state.hidesStatusBar != true }, set: { store.setStatusBarHidden(!$0) }))
                Button("Clear website data", systemImage: "trash", role: .destructive) { asksToClear = true }
            }
            Text("\(AppInfo.name) \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More")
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
        let isSafe = page.isSecure && page.url?.scheme == "https"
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
