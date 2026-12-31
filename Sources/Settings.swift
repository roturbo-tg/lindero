import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var asksToClear = false
    @State private var picksBackup = false
    @State private var backup: BrowserState?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    NavigationLink("Customize top bar") { BarEditor() }
                    Toggle("Show status bar", isOn: Binding(
                        get: { store.state.hidesStatusBar != true }, set: { store.setStatusBarHidden(!$0) }))
                    Toggle("Keep tab names open", isOn: Binding(
                        get: { store.state.isTabListPinned }, set: { store.setTabListPinned($0) }))
                }
                Section("Search") {
                    Picker("Search with", selection: Binding(
                        get: { store.state.searchEngine }, set: { store.setSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases, id: \.self) { Text($0.name) }
                    }
                }
                Section {
                    Button("Save a backup") { dismiss(); store.makeBackup() }
                    Button("Restore a backup") { picksBackup = true }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } header: {
                    Text("Workspaces")
                } footer: {
                    Text("A backup holds your workspaces, groups, tabs, favorites and settings. Logins and history aren't in it.")
                }
                Section("Privacy") {
                    Button("Clear website data", role: .destructive) { asksToClear = true }
                }
                Section {
                    LabeledContent(AppInfo.name, value: AppInfo.version)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Clear website data?", isPresented: $asksToClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { dismiss(); store.clearWebsiteData() }
            } message: {
                Text("This signs you out of every site and empties the cache. Your tabs, groups and workspaces stay.")
            }
            .alert("Restore this backup?", isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }), presenting: backup) { found in
                Button("Restore", role: .destructive) { dismiss(); store.restore(found) }
                Button("Cancel", role: .cancel) {}
            } message: { found in
                let tabs = found.workspaces.reduce(0) { $0 + $1.tabs.count }
                Text("It has \(found.workspaces.count) workspaces and \(tabs) tabs. They replace everything that's here now.")
            }
        }
        .fileImporter(isPresented: $picksBackup, allowedContentTypes: [.json]) { result in
            guard case .success(let file) = result else { return }
            backup = Storage.readBackup(file)
            problem = backup == nil ? "That file isn't a \(AppInfo.name) backup." : nil
        }
    }
}

/// Which buttons are in the top bar, and in what order.
private struct BarEditor: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let shown = store.state.bar
        List {
            Section {
                ForEach(shown) { item in Label(item.title, systemImage: item.symbol) }
                    .onMove { from, to in
                        var items = shown
                        items.move(fromOffsets: from, toOffset: to)
                        store.setBar(items)
                    }
                    .onDelete { at in
                        var items = shown
                        items.remove(atOffsets: at)
                        store.setBar(items)
                    }
            } header: {
                Text("In the top bar")
            } footer: {
                Text("Drag to change the order. If they don't all fit, the last ones are left out. Everything is always in the ⋯ menu.")
            }
            Section("More buttons") {
                ForEach(BarItem.allCases.filter { !shown.contains($0) }) { item in
                    Button { store.setBar(shown + [item]) } label: {
                        HStack {
                            Label(item.title, systemImage: item.symbol)
                            Spacer()
                            Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Adds it to the top bar")
                }
            }
            Section { Button("Back to the standard buttons") { store.setBar(BarItem.standard) } }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Customize top bar")
    }
}
