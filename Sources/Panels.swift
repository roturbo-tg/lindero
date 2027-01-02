import QuickLook
import SwiftUI

/// Favorites, history or downloads, dropped down from the top bar the way Edge does it.
struct PanelView: View {
    @EnvironmentObject private var store: BrowserStore
    let panel: Panel

    var body: some View {
        Group {
            switch panel {
            case .extensions: ExtensionsPanel()
            case .tabSearch: TabSearchPanel()
            case .favorites: FavoritesPanel()
            case .history: HistoryPanel()
            case .downloads: DownloadsPanel()
            }
        }
        .frame(width: 400)
        .background(store.theme.menu, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
        // Last, so the panel itself is only as tall as what's in it.
        .frame(maxHeight: 620, alignment: .top)
    }
}

/// A short list takes the height it needs. A long one scrolls.
struct PanelList<Content: View>: View {
    let count: Int
    @ViewBuilder let content: Content

    var body: some View {
        if count <= 7 {
            VStack(alignment: .leading, spacing: 0) { content }.padding(.bottom, 8)
        } else {
            ScrollView { LazyVStack(alignment: .leading, spacing: 0) { content }.padding(.bottom, 8) }
        }
    }
}

struct PanelHeader<Extra: View>: View {
    @EnvironmentObject private var store: BrowserStore
    let title: String
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Spacer()
            extra
            IconButton(symbol: "xmark", label: "Close \(title)", size: 15) { store.panel = nil }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(height: 56)
    }
}

struct SearchField: View {
    @EnvironmentObject private var store: BrowserStore
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(store.theme.muted)
            TextField(prompt, text: $text).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(store.theme.field, in: Capsule())
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

private struct PanelTitle: View {
    @EnvironmentObject private var store: BrowserStore
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(store.theme.muted).lineLimit(1)
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 4)
    }
}

/// Every open tab in every workspace, and the ones closed last.
private struct TabSearchPanel: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var search = ""

    private func fits(_ title: String, _ url: String?) -> Bool {
        let all = (title + " " + (url ?? "")).lowercased()
        return search.lowercased().split(separator: " ").allSatisfy { all.contains($0) }
    }

    var body: some View {
        let workspaces = store.state.workspaces.map { ($0, $0.tabs.filter { $0.url != nil && fits($0.name + " " + $0.title, $0.url) }) }.filter { !$0.1.isEmpty }
        let closed = Array(store.state.recentlyClosed.enumerated().reversed()).filter { fits($0.element.title + " " + ($0.element.tabs ?? $0.element.workspace?.tabs ?? []).map(\.name).joined(separator: " "), $0.element.url) }
        let count = workspaces.reduce(0) { $0 + $1.1.count + 1 } + closed.count
        VStack(spacing: 0) {
            PanelHeader(title: "Search tabs") { EmptyView() }
            SearchField(prompt: "Title or address", text: $search)
            if count == 0 {
                EmptyNote(text: search.isEmpty ? "No pages are open." : "Nothing found.")
            } else {
                PanelList(count: count) {
                    ForEach(workspaces, id: \.0.id) { workspace, tabs in
                        PanelTitle(workspace.name)
                        ForEach(tabs) { tab in
                            LinkRow(title: tab.name, url: tab.url ?? "", open: { store.panel = nil; store.reveal(tab.id) }, remove: { store.closeTab(tab.id) })
                        }
                    }
                    if !closed.isEmpty {
                        PanelTitle("Recently closed")
                        ForEach(closed, id: \.offset) { at, tab in
                            LinkRow(title: tab.title, url: tab.url, detail: tab.detail, open: { store.reopenClosed(at: at) })
                        }
                    }
                }
            }
        }
    }
}

private struct EmptyNote: View {
    @EnvironmentObject private var store: BrowserStore
    let text: String
    var body: some View {
        Text(text).foregroundStyle(store.theme.muted).multilineTextAlignment(.center)
            .padding(30).frame(maxWidth: .infinity, minHeight: 160)
    }
}

/// A page in a list: icon, title, address.
private struct LinkRow: View {
    @EnvironmentObject private var store: BrowserStore
    let title: String
    let url: String
    /// Shown in place of the site, for a closed group or workspace.
    var detail: String?
    var time: Date?
    /// nil opens the page.
    var open: (() -> Void)?
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            Button { if let open { open() } else if let target = URL(string: url) { store.open(target) } } label: {
                HStack(spacing: 12) {
                    if let detail {
                        Image(systemName: detail.hasPrefix("Workspace") ? "square.on.square" : "folder").frame(width: 26)
                    } else {
                        TabIcon(tab: BrowserTab(title: title, url: url))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 16)).lineLimit(1)
                        Text(detail ?? URL(string: url)?.host() ?? url).font(.system(size: 13)).foregroundStyle(store.theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let time { Text(time, style: .time).font(.system(size: 13)).foregroundStyle(store.theme.muted) }
                }
                .padding(.leading, 18)
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            if let remove {
                IconButton(symbol: "xmark", label: "Remove \(title)", size: 12, action: remove).foregroundStyle(store.theme.muted)
            }
        }
        .padding(.trailing, 6)
    }
}

private struct FavoritesPanel: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var folder: UUID?
    @State private var search = ""

    var body: some View {
        let current = store.state.favoriteFolders?.first { $0.id == folder }
        let isSearching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let folders = isSearching ? [] : store.state.folders(in: current?.id)
        let links = isSearching ? store.state.favorites(matching: search) : store.state.favorites(in: current?.id)
        let isNew = (store.state.favorites ?? []).isEmpty && (store.state.favoriteFolders ?? []).isEmpty
        VStack(spacing: 0) {
            PanelHeader(title: "Favorites") {
                IconButton(symbol: "pencil", label: "Edit favorites", size: 16) { store.panel = nil; store.editor = .favorites }.disabled(isNew)
            }
            if isNew {
                EmptyNote(text: "Tap the star in the address bar to keep a page here.")
            } else {
                SearchField(prompt: "Search favorites", text: $search)
                if let current, !isSearching {
                    Button { folder = current.parentID } label: {
                        Label(current.name, systemImage: "chevron.left").font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if folders.isEmpty && links.isEmpty {
                    EmptyNote(text: isSearching ? "Nothing found." : "This folder is empty.")
                } else {
                    PanelList(count: folders.count + links.count) {
                        ForEach(folders) { item in
                            Button { folder = item.id } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill").foregroundStyle(store.theme.tint).frame(width: 22)
                                    Text(item.name).font(.system(size: 16)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(store.theme.muted)
                                }
                                .padding(.horizontal, 18).frame(height: 48).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .hoverEffect(.highlight)
                        }
                        ForEach(links) { item in LinkRow(title: item.title, url: item.url, remove: { store.removeFavorite(item.id) }) }
                    }
                }
            }
        }
    }
}

/// Renaming, sorting and moving favorites, one folder at a time.
struct FavoritesEditor: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            FolderEditor(folder: nil)
                .navigationDestination(for: FavoriteFolder.self) { FolderEditor(folder: $0) }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct FolderEditor: View {
    @EnvironmentObject private var store: BrowserStore
    let folder: FavoriteFolder?
    @State private var edited: Edited?
    @State private var name = ""
    @State private var address = ""

    private enum Edited: Identifiable {
        case link(Favorite), folder(FavoriteFolder), newFolder
        var id: String {
            switch self {
            case .link(let item): return item.id.uuidString
            case .folder(let item): return item.id.uuidString
            case .newFolder: return "new"
            }
        }
    }

    var body: some View {
        let folders = store.state.folders(in: folder?.id), links = store.state.favorites(in: folder?.id)
        List {
            Section {
                ForEach(folders) { item in
                    NavigationLink(value: item) { Label(item.name, systemImage: "folder") }
                        .swipeActions { Button("Delete", role: .destructive) { store.removeFolder(item.id) } }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { start(.folder(item)) }
                            Menu("Move to", systemImage: "folder") { places(except: store.state.folderTree(item.id)) { place in store.updateFolder(item.id) { $0.parentID = place } } }
                            Button("Delete with everything in it", systemImage: "trash", role: .destructive) { store.removeFolder(item.id) }
                        }
                }
                Button("New folder", systemImage: "folder.badge.plus") { start(.newFolder) }
            }
            Section {
                ForEach(links) { item in
                    Button { start(.link(item)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(1)
                            Text(Suggestions.bare(item.url)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Menu("Move to", systemImage: "folder") { places(except: []) { place in store.updateFavorite(item.id) { $0.folderID = place } } }
                    }
                }
                .onMove { from, to in
                    var order = links.map(\.id)
                    order.move(fromOffsets: from, toOffset: to)
                    store.orderFavorites(in: folder?.id, order)
                }
                .onDelete { at in at.map { links[$0].id }.forEach(store.removeFavorite) }
            } footer: {
                Text("Tap one to rename it. Hold and drag to sort, or hold for the menu to move it to a folder.")
            }
        }
        .navigationTitle(folder?.name ?? "Favorites")
        .navigationBarTitleDisplayMode(.inline)
        .alert(title, isPresented: Binding(get: { edited != nil }, set: { if !$0 { edited = nil } }), presenting: edited) { item in
            TextField("Name", text: $name)
            if case .link = item { TextField("Address", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL) }
            Button("Cancel", role: .cancel) {}
            Button("Save") { save(item) }
        }
    }

    private var title: String {
        switch edited {
        case .link: return "Edit favorite"
        case .folder: return "Rename folder"
        default: return "New folder"
        }
    }

    @ViewBuilder private func places(except hidden: Set<UUID>, pick: @escaping (UUID?) -> Void) -> some View {
        Button("Favorites (top level)") { pick(nil) }
        ForEach((store.state.favoriteFolders ?? []).filter { !hidden.contains($0.id) }) { place in Button(place.name) { pick(place.id) } }
    }

    private func start(_ item: Edited) {
        switch item {
        case .link(let item): name = item.title; address = item.url
        case .folder(let item): name = item.name
        case .newFolder: name = ""
        }
        edited = item
    }

    private func save(_ item: Edited) {
        let text = name.trimmingCharacters(in: .whitespaces)
        switch item {
        case .link(let item):
            let url = AddressParser.url(for: address, engine: store.state.searchEngine)?.absoluteString
            store.updateFavorite(item.id) {
                if !text.isEmpty { $0.title = text }
                if let url { $0.url = url }
            }
        case .folder(let item): if !text.isEmpty { store.updateFolder(item.id) { $0.name = text } }
        case .newFolder: if !text.isEmpty { store.addFolder(text, in: folder?.id) }
        }
    }
}

private struct HistoryPanel: View {
    @EnvironmentObject private var store: BrowserStore
    @State private var search = ""

    private struct Day: Identifiable {
        let id: Date
        var visits: [Visit]
    }

    private var days: [Day] {
        var result: [Day] = []
        for visit in store.history.matching(search) {
            let day = Calendar.current.startOfDay(for: visit.date)
            if result.last?.id == day {
                result[result.count - 1].visits.append(visit)
            } else {
                result.append(Day(id: day, visits: [visit]))
            }
        }
        return result
    }

    var body: some View {
        let days = days
        VStack(spacing: 0) {
            PanelHeader(title: "History") {
                Menu {
                    Button("Clear the last hour") { store.clearHistory(since: Date().addingTimeInterval(-3600)) }
                    Button("Clear today") { store.clearHistory(since: Calendar.current.startOfDay(for: Date())) }
                    Button("Clear everything", role: .destructive) { store.clearHistory(since: .distantPast) }
                } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear history")
                .disabled(store.history.visits.isEmpty)
            }
            SearchField(prompt: "Search history", text: $search)
            if days.isEmpty {
                EmptyNote(text: search.isEmpty ? "Pages you visit will be listed here." : "Nothing found.")
            } else {
                PanelList(count: days.reduce(0) { $0 + $1.visits.count + 1 }) {
                    ForEach(days) { day in
                        Text(day.id, format: .dateTime.weekday(.wide).month().day())
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(store.theme.muted)
                            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 4)
                        ForEach(day.visits) { visit in
                            LinkRow(title: visit.title, url: visit.url, time: visit.date, remove: { store.removeVisit(visit.id) })
                        }
                    }
                }
            }
        }
    }
}

private struct DownloadsPanel: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var downloads = Downloads.shared
    @State private var preview: URL?

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Downloads") { EmptyView() }
            if downloads.running.isEmpty && downloads.files.isEmpty {
                EmptyNote(text: "Files you download will be listed here.")
            } else {
                PanelList(count: downloads.running.count + downloads.files.count) {
                    ForEach(downloads.running) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.file.lastPathComponent).lineLimit(1)
                                ProgressView(item.download.progress).labelsHidden()
                            }
                            IconButton(symbol: "xmark", label: "Cancel \(item.file.lastPathComponent)", size: 14) { downloads.cancel(item) }
                        }
                        .padding(.leading, 18).padding(.trailing, 6)
                        .frame(minHeight: 60)
                    }
                    ForEach(downloads.files, id: \.self, content: row)
                }
            }
        }
        .onAppear { downloads.refresh() }
        .quickLookPreview($preview)
    }

    private func row(_ file: URL) -> some View {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return HStack(spacing: 0) {
            Button { preview = file } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc").font(.system(size: 18)).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.lastPathComponent).font(.system(size: 16)).lineLimit(1).truncationMode(.middle)
                        Text(Int64(size), format: .byteCount(style: .file)).font(.system(size: 13)).foregroundStyle(store.theme.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .frame(height: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ShareLink(item: file) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 16)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share \(file.lastPathComponent)")
            IconButton(symbol: "trash", label: "Delete \(file.lastPathComponent)", size: 15) { downloads.delete(file) }
        }
        .padding(.trailing, 6)
    }
}
