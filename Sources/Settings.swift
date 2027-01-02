import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var sync = Sync.shared
    @State private var picksBackup = false
    @State private var backup: BrowserState?
    @State private var export: EdgeExport?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    NavigationLink("Customize top bar") { BarEditor() }
                    Toggle("Show status bar", isOn: Binding(
                        get: { store.state.hidesStatusBar != true }, set: { store.setStatusBarHidden(!$0) }))
                    Toggle("Address bar at the bottom", isOn: isOn(\.barAtBottom))
                    Toggle("Hide the address bar while scrolling down", isOn: isOn(\.hidesBarOnScroll))
                    Toggle("Hide the tab column", isOn: isOn(\.hidesStrip))
                    Toggle("Keep tab names open", isOn: Binding(
                        get: { store.state.isTabListPinned }, set: { store.setTabListPinned($0) }))
                    Toggle("Open tab names when the mouse is over them", isOn: isNotOff(\.opensOnHover))
                }
                Section {
                    Picker("Search with", selection: Binding(
                        get: { store.state.searchEngine }, set: { store.setSearchEngine($0) })) {
                        ForEach(SearchEngine.allCases, id: \.self) { Text($0.name) }
                    }
                    Toggle("Suggest searches while typing", isOn: isNotOff(\.asksForSuggestions))
                } header: {
                    Text("Search")
                } footer: {
                    Text("What you type goes to \(store.state.searchEngine.name) as you type it. Never in private tabs.")
                }
                swipes
                Section {
                    Toggle("Closing a half also closes its tab", isOn: isOn(\.closesHalves))
                } header: {
                    Text("Split screen")
                } footer: {
                    Text("When this is off, a tab that was open before the split goes back to its place in the strip.")
                }
                DownloadSettings()
                Section {
                    NavigationLink { SyncSettings() } label: { LabeledContent("Sync", value: sync.code == nil ? "Off" : "On") }
                } footer: {
                    Text("Keeps your workspaces the same on your PC and your iPad, through your own server.")
                }
                Section {
                    Button("Save a backup") { dismiss(); store.makeBackup() }
                    Button("Restore a backup or import from Edge") { picksBackup = true }
                    NavigationLink("Go back to an earlier day") { DailyCopies { backup = $0 } }
                    NavigationLink("Sites with their own workspace") { SiteRules() }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } header: {
                    Text("Workspaces")
                } footer: {
                    Text("A backup holds your workspaces, groups, tabs, favorites and settings. Logins, history and extensions aren't in it.")
                }
                Section("Privacy") {
                    NavigationLink("Clear browsing data") { ClearData { dismiss() } }
                }
                Section {
                    LabeledContent(AppInfo.name, value: AppInfo.version)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Restore this backup?", isPresented: Binding(get: { backup != nil }, set: { if !$0 { backup = nil } }), presenting: backup) { found in
                Button("Restore", role: .destructive) { dismiss(); store.restore(found) }
                Button("Cancel", role: .cancel) {}
            } message: { found in
                let tabs = found.workspaces.reduce(0) { $0 + $1.tabs.count }
                Text("It has \(found.workspaces.count) workspaces and \(tabs) tabs. They replace everything that's here now.")
            }
            .alert("Import from Edge?", isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }), presenting: export) { found in
                if !found.windows.isEmpty { Button("Import") { dismiss(); store.add(found) } }
                if found.favorites != nil {
                    Button("Import favorites only") {
                        var part = found
                        part.windows = []
                        dismiss()
                        store.add(part)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { found in
                Text(Self.summary(of: found, in: store.state))
            }
        }
        .fileImporter(isPresented: $picksBackup, allowedContentTypes: [.json]) { result in
            guard case .success(let file) = result else { return }
            problem = nil
            switch Storage.readBackup(file) {
            case .backup(let found): backup = found
            case .edge(let found): export = found
            case nil: problem = "That file isn't a \(AppInfo.name) backup or an Edge export."
            }
        }
    }

    private var swipes: some View {
        Section {
            picker("From the left edge", \.leftSwipe, EdgeSwipe.allCases, store.state.onLeftSwipe) { $0.title }
            picker("From the right edge", \.rightSwipe, EdgeSwipe.allCases, store.state.onRightSwipe) { $0.title }
            picker("Along the address bar", \.barSwipe, BarSwipe.allCases, store.state.onBarSwipe) { $0.title }
        } header: {
            Text("Swipes")
        } footer: {
            Text("With \u{201C}Go back\u{201D} on the left and \u{201C}Go forward\u{201D} on the right, you see the other page while you swipe.")
        }
    }

    private func picker<Choice: RawRepresentable & Hashable>(_ title: String, _ part: WritableKeyPath<BrowserState, String?>, _ all: [Choice], _ now: Choice,
                                                             name: @escaping (Choice) -> String) -> some View where Choice.RawValue == String {
        Picker(title, selection: Binding(get: { now }, set: { store.set(part, $0.rawValue) })) {
            ForEach(all, id: \.self) { Text(name($0)) }
        }
    }

    private func isOn(_ part: WritableKeyPath<BrowserState, Bool?>) -> Binding<Bool> {
        Binding(get: { store.state[keyPath: part] == true }, set: { store.set(part, $0 ? true : nil) })
    }

    private func isNotOff(_ part: WritableKeyPath<BrowserState, Bool?>) -> Binding<Bool> {
        Binding(get: { store.state[keyPath: part] != false }, set: { store.set(part, $0 ? nil : false) })
    }

    private static func summary(of export: EdgeExport, in state: BrowserState) -> String {
        let lines = export.windows.map { "\($0.name): \($0.tabs.count) tabs" }
        let mine = Set(state.workspaces.map { $0.name.lowercased() })
        let replaced = export.windows.map(\.name).filter { mine.contains($0.lowercased()) }
        func count(_ list: [EdgeExport.Bookmark]) -> Int { list.reduce(0) { $0 + ($1.children.map(count) ?? 1) } }
        let links = export.favorites.map(count) ?? 0
        let favorites = links == 0 ? "" : "\n\(links) favorites, in a folder called From Edge"
        if lines.isEmpty { return favorites.trimmingCharacters(in: .newlines) }
        let note = replaced.isEmpty ? "They're added as new workspaces."
            : "The tabs you have now in \(replaced.joined(separator: " and ")) are replaced. Everything else stays."
        return lines.joined(separator: "\n") + favorites + "\n\n" + note
    }
}

private struct DownloadSettings: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var picksFolder = false
    @State private var folder = Downloads.chosenFolder
    @State private var problem: String?

    var body: some View {
        let place = store.state.downloadPlace ?? .lindero
        Section {
            Picker("Save to", selection: Binding(get: { place }, set: { new in
                store.set(\.downloadPlace, new)
                if new == .folder, folder == nil { picksFolder = true }
            })) {
                Text(AppInfo.name).tag(DownloadPlace.lindero)
                Text("A folder in Files").tag(DownloadPlace.folder)
                Text("Ask every time").tag(DownloadPlace.ask)
            }
            if place == .folder {
                Button { picksFolder = true } label: {
                    LabeledContent("Folder", value: folder?.lastPathComponent ?? "Choose…")
                }
            }
            if place != .ask {
                Toggle("Sort into folders by kind", isOn: isOn(\.sortsDownloads))
            }
            Toggle("Show the list when one finishes", isOn: isOn(\.showsDownloadsWhenDone))
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("Downloads")
        } footer: {
            Text("A server's folder works too, if it's connected in Files. If it can't be reached, the file stays in \(AppInfo.name).")
        }
        .fileImporter(isPresented: $picksFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let new) = result else { return }
            problem = Downloads.choose(folder: new) ? nil : "iPadOS didn't allow \(AppInfo.name) to keep using that folder."
            folder = Downloads.chosenFolder
        }
    }

    private func isOn(_ part: WritableKeyPath<BrowserState, Bool?>) -> Binding<Bool> {
        Binding(get: { store.state[keyPath: part] == true }, set: { store.set(part, $0 ? true : nil) })
    }
}

private struct ClearData: View {
    @EnvironmentObject private var store: BrowserStore
    let done: () -> Void
    @State private var hours: Double? = 1
    @State private var parts: Set<BrowserStore.SiteData> = [.history]
    @State private var asks = false

    var body: some View {
        Form {
            Picker("From", selection: $hours) {
                Text("The last hour").tag(Double?.some(1))
                Text("The last 24 hours").tag(Double?.some(24))
                Text("The last 7 days").tag(Double?.some(168))
                Text("The last 4 weeks").tag(Double?.some(672))
                Text("All time").tag(Double?.none)
            }
            Section {
                part(.history, "History", "Pages you visited")
                part(.logins, "Cookies and site data", "Signs you out of the sites it clears")
                part(.cache, "Cached pictures and files", "Sites load slower the first time after this")
            } footer: {
                Text("Your tabs, groups, workspaces and favorites stay. To clear one site only, tap the lock in the address bar.")
            }
            Button("Clear now", role: .destructive) { asks = true }
                .disabled(parts.isEmpty)
                .confirmationDialog("Clear this data?", isPresented: $asks, titleVisibility: .visible) {
                    Button("Clear", role: .destructive) {
                        done()
                        store.clear(parts, since: hours.map { Date().addingTimeInterval(-$0 * 3600) } ?? .distantPast)
                    }
                } message: {
                    Text("This can't be undone.")
                }
        }
        .navigationTitle("Clear browsing data")
    }

    private func part(_ part: BrowserStore.SiteData, _ title: String, _ detail: String) -> some View {
        Toggle(isOn: Binding(get: { parts.contains(part) }, set: { if $0 { parts.insert(part) } else { parts.remove(part) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct DailyCopies: View {
    let pick: (BrowserState) -> Void
    private let copies = Storage.dailyCopies()

    var body: some View {
        List {
            Section {
                if copies.isEmpty { Text("The first copy is made today.").foregroundStyle(.secondary) }
                ForEach(copies) { copy in
                    Button { if case .backup(let state) = Storage.readBackup(copy.file) { pick(state) } } label: {
                        Text(copy.date, format: .dateTime.weekday(.wide).month().day()).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("\(AppInfo.name) keeps a copy of your workspaces, favorites and settings from the start of each day, for 7 days you use it.")
            }
        }
        .navigationTitle("Earlier days")
    }
}

private struct SiteRules: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var site = ""
    @State private var workspace: UUID?

    var body: some View {
        let rules = store.state.siteRules ?? []
        let choices = store.state.workspaces.filter { !$0.hidden }
        Form {
            Section {
                TextField("Site or address, such as 192.168.1.10", text: $site)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Picker("Opens in", selection: $workspace) {
                    ForEach(choices) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Button("Add") {
                    if let host = SiteRule.host(in: site), let workspace { store.setRule(for: host, workspace: workspace) }
                    site = ""
                }
                .disabled(SiteRule.host(in: site) == nil || workspace == nil)
            } footer: {
                Text("When you open one of these sites from the address bar, a link or another app, \(AppInfo.name) switches to its workspace.")
            }
            if !rules.isEmpty {
                Section {
                    ForEach(rules) { rule in
                        LabeledContent(rule.site, value: choices.first { $0.id == rule.workspaceID }?.name ?? "")
                    }
                    .onDelete { at in at.map { rules[$0].site }.forEach { store.setRule(for: $0, workspace: nil) } }
                } footer: {
                    Text("Swipe left on one to remove it.")
                }
            }
        }
        .navigationTitle("Sites with their own workspace")
        .onAppear { if workspace == nil { workspace = choices.first?.id } }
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
