import SwiftUI
import UniformTypeIdentifiers

struct ExtensionIcon: View {
    @ObservedObject private var extensions = Extensions.shared
    @EnvironmentObject private var store: BrowserStore
    let item: Extensions.Item

    var body: some View {
        let badge = extensions.badge(item)
        Group {
            if let image = extensions.icon(item) {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "puzzlepiece.extension").font(.system(size: 17))
            }
        }
        .frame(width: 24, height: 24)
        .opacity(item.isOn ? 1 : 0.4)
        .overlay(alignment: .bottomTrailing) {
            if !badge.isEmpty {
                Text(badge).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 3).background(store.theme.tint, in: Capsule()).offset(x: 7, y: 5)
            }
        }
    }
}

/// Pinned extensions in the top bar.
struct ExtensionButton: View {
    let item: Extensions.Item

    var body: some View {
        Button { Extensions.shared.run(item) } label: {
            ExtensionIcon(item: item).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(item.name)
        .contextMenu { ExtensionMenu(item: item) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Extensions.shared.buttonFrames[item.id] = $0 }
        .onDisappear { Extensions.shared.buttonFrames[item.id] = nil }
    }
}

private struct ExtensionMenu: View {
    @EnvironmentObject private var store: BrowserStore
    let item: Extensions.Item

    var body: some View {
        let extensions = Extensions.shared
        Button(item.isPinned ? "Hide from top bar" : "Show in top bar", systemImage: item.isPinned ? "pin.slash" : "pin") {
            extensions.setPinned(!item.isPinned, item)
        }
        if let options = extensions.optionsPage(item) {
            Button("Options", systemImage: "gearshape") {
                store.panel = nil
                store.openFromExtension(options, inWorkspace: nil, activate: true)
            }
        }
        Button(item.isOn ? "Turn off" : "Turn on", systemImage: "power") { extensions.setOn(!item.isOn, item) }
        if item.isFromStore {
            Button("Check for update", systemImage: "arrow.triangle.2.circlepath") { Task { await extensions.update(item) } }
        }
        Button("Remove", systemImage: "trash", role: .destructive) { extensions.remove(item) }
    }
}

struct ExtensionsPanel: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var extensions = Extensions.shared
    @State private var picksFile = false

    var body: some View {
        let theme = store.theme
        VStack(spacing: 0) {
            PanelHeader(title: "Extensions") {
                if extensions.isBusy { ProgressView().frame(width: 44, height: 44) }
            }
            PanelList(count: extensions.items.count) {
                ForEach(extensions.items) { item in row(item) }
            }
            if !extensions.items.contains(where: { $0.id == Extensions.adBlockerID }) {
                action("Add uBlock Origin Lite", detail: "Blocks ads and trackers", symbol: "shield.lefthalf.filled") {
                    Task { await extensions.addFromStore(Extensions.adBlockerID) }
                }
            }
            Divider().overlay(theme.line)
            action("Chrome Web Store", detail: "Open an extension's page there to add it", symbol: "bag") {
                if let url = URL(string: ChromeStore.home) { store.open(url) }
            }
            action("Add from a file", detail: "A .crx or .zip file", symbol: "doc.badge.plus") { picksFile = true }
        }
        .padding(.bottom, 6)
        .disabled(extensions.isBusy)
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.item]) { result in
            if case .success(let file) = result { Task { await extensions.add(file: file) } }
        }
    }

    private func row(_ item: Extensions.Item) -> some View {
        let problem = extensions.problems[item.id]
        return HStack(spacing: 0) {
            Button { extensions.run(item) } label: {
                HStack(spacing: 14) {
                    ExtensionIcon(item: item)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.system(size: 16)).lineLimit(1)
                        if let problem {
                            Text(problem).font(.system(size: 13)).foregroundStyle(.red).lineLimit(2)
                        } else if !item.isOn {
                            Text("Turned off").font(.system(size: 13)).foregroundStyle(store.theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu { ExtensionMenu(item: item) } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options for \(item.name)")
        }
        .padding(.trailing, 6)
    }

    private func action(_ title: String, detail: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18)).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16))
                    Text(detail).font(.system(size: 13)).foregroundStyle(store.theme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Shown over an extension's page in the Chrome Web Store, whose own button only works in Chrome.
struct StoreOffer: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var extensions = Extensions.shared

    var body: some View {
        if let id = ChromeStore.id(in: store.workspace.activeTab?.url), !extensions.items.contains(where: { $0.id == id }) {
            Button { Task { await extensions.addFromStore(id) } } label: {
                HStack(spacing: 10) {
                    if extensions.isBusy { ProgressView() } else { Image(systemName: "puzzlepiece.extension.fill") }
                    Text("Add to \(AppInfo.name)").fontWeight(.semibold)
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 24)
                .frame(height: 52)
                .background(store.theme.tint, in: Capsule())
                .shadow(radius: 12)
            }
            .buttonStyle(.plain)
            .disabled(extensions.isBusy)
            .padding(24)
        }
    }
}
