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
    var time: Date?
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { if let target = URL(string: url) { store.open(target) } } label: {
                HStack(spacing: 12) {
                    TabIcon(tab: BrowserTab(title: title, url: url))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 16)).lineLimit(1)
                        Text(URL(string: url)?.host() ?? url).font(.system(size: 13)).foregroundStyle(store.theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if let time { Text(time, style: .time).font(.system(size: 13)).foregroundStyle(store.theme.muted) }
                }
                .padding(.leading, 18)
                .frame(height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            IconButton(symbol: "xmark", label: "Remove \(title)", size: 12, action: remove).foregroundStyle(store.theme.muted)
        }
        .padding(.trailing, 6)
    }
}

private struct FavoritesPanel: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let favorites = store.state.favorites ?? []
        VStack(spacing: 0) {
            PanelHeader(title: "Favorites") { EmptyView() }
            if favorites.isEmpty {
                EmptyNote(text: "Tap the star in the address bar to keep a page here.")
            } else {
                PanelList(count: favorites.count) {
                    ForEach(favorites) { item in
                        LinkRow(title: item.title, url: item.url) { store.removeFavorite(item.id) }
                    }
                }
            }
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
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(store.theme.muted)
                TextField("Search history", text: $search).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(store.theme.field, in: Capsule())
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
            if days.isEmpty {
                EmptyNote(text: search.isEmpty ? "Pages you visit will be listed here." : "Nothing found.")
            } else {
                PanelList(count: days.reduce(0) { $0 + $1.visits.count + 1 }) {
                    ForEach(days) { day in
                        Text(day.id, format: .dateTime.weekday(.wide).month().day())
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(store.theme.muted)
                            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 4)
                        ForEach(day.visits) { visit in
                            LinkRow(title: visit.title, url: visit.url, time: visit.date) { store.removeVisit(visit.id) }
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
