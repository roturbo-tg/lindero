import SwiftUI
import UIKit

// The left side in its two forms: icons only (TabRail) and with names (TabList).

struct TabRail: View {
    @EnvironmentObject private var store: BrowserStore
    let open: () -> Void

    var body: some View {
        let theme = store.theme
        VStack(spacing: 0) {
            IconButton(symbol: "chevron.right", label: "Show tab names", size: 17, width: 56, action: open)
            StripScroller {
                ForEach(store.workspace.sections) { section in
                    switch section {
                    case .tab(let tab):
                        RailTab(tab: tab, width: 56)
                    case .group(let group, let tabs):
                        Button { store.toggleGroup(group.id) } label: {
                            Image(systemName: group.isOpen ? "chevron.down" : "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 34, height: 30)
                                .background(group.color.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .frame(width: 56, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(group.name) tab group")
                        .contextMenu { GroupMenu(group: group) }
                        .acceptsTabs(intoGroup: group.id)
                        if group.isOpen {
                            GroupLine(color: group.color.color) {
                                ForEach(tabs) { RailTab(tab: $0, width: 53) }
                            }
                        }
                    }
                }
            }
            Divider().overlay(theme.line)
            IconButton(symbol: "plus", label: "New tab", size: 20, width: 56) { store.newTab() }
                .frame(height: 52)
        }
    }
}

struct TabList: View {
    @EnvironmentObject private var store: BrowserStore
    let close: () -> Void
    /// A tab was chosen, so a floating list can go away.
    let picked: () -> Void

    var body: some View {
        let theme = store.theme
        let isPinned = store.state.isTabListPinned
        VStack(spacing: 0) {
            HStack {
                IconButton(symbol: "chevron.left", label: "Shrink to icons", size: 17, width: 56, action: close)
                Spacer()
                IconButton(symbol: isPinned ? "pin.fill" : "pin", label: "Keep tab list open", size: 17, width: 48) {
                    store.setTabListPinned(!isPinned)
                }
                .foregroundStyle(isPinned ? theme.text : theme.muted)
            }
            StripScroller {
                ForEach(store.workspace.sections) { section in
                    switch section {
                    case .tab(let tab):
                        ListTab(tab: tab, picked: picked)
                    case .group(let group, let tabs):
                        header(group)
                        if group.isOpen {
                            GroupLine(color: group.color.color) {
                                ForEach(tabs) { ListTab(tab: $0, picked: picked) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            Divider().overlay(theme.line)
            Button { store.newTab(); picked() } label: {
                Label("New tab", systemImage: "plus")
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func header(_ group: TabGroup) -> some View {
        HStack(spacing: 0) {
            Button { store.toggleGroup(group.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: group.isOpen ? "chevron.down" : "chevron.right").font(.system(size: 11, weight: .bold))
                    Text(group.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(group.color.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(group.isOpen ? "Closes the group" : "Opens the group")
            IconButton(symbol: "plus", label: "New tab in \(group.name)", size: 16, width: 40) {
                store.newTab(inGroup: group.id)
                picked()
            }
            IconButton(symbol: "pencil", label: "Edit \(group.name)", size: 16, width: 40) { store.editGroup(group.id) }
        }
        .frame(height: 46)
        .contextMenu { GroupMenu(group: group) }
        .acceptsTabs(intoGroup: group.id)
    }
}

// MARK: - Pieces

/// Scrolls the strip and keeps the active tab in view.
private struct StripScroller<Content: View>: View {
    @EnvironmentObject private var store: BrowserStore
    @ViewBuilder let content: Content

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(spacing: 0) { content }.padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .onAppear { scroller.scrollTo(store.activeTabID) }
            .onChange(of: store.activeTabID) {
                withAnimation { scroller.scrollTo(store.activeTabID) }
            }
        }
    }
}

/// The line in the group's colour beside its tabs.
private struct GroupLine<Content: View>: View {
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(spacing: 0) { content }
        }
    }
}

private struct RailTab: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab
    let width: CGFloat

    var body: some View {
        let isOn = tab.id == store.activeTabID
        Button { store.select(tab.id) } label: {
            TabIcon(tab: tab)
                .frame(width: 42, height: 40)
                .background(isOn ? store.theme.selected : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .tabActions(tab)
    }
}

private struct ListTab: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab
    let picked: () -> Void

    var body: some View {
        let isOn = tab.id == store.activeTabID
        HStack(spacing: 0) {
            Button { store.select(tab.id); picked() } label: {
                HStack(spacing: 12) {
                    TabIcon(tab: tab)
                    Text(tab.title).font(.system(size: 16)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 10)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            if isOn {
                IconButton(symbol: "xmark", label: "Close \(tab.title)", size: 14) { store.closeTab(tab.id) }
            }
        }
        .background(isOn ? store.theme.selected : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.leading, tab.groupID == nil ? 0 : 5)
        .tabActions(tab)
    }
}

private struct TabActions: ViewModifier {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .id(tab.id)
            .overlay(alignment: .top) {
                if isTarget { Rectangle().fill(store.theme.tint).frame(height: 3) }
            }
            .contextMenu { TabMenu(tab: tab) }
            .draggable(tab.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                store.move(id, onto: tab.id)
                return true
            } isTargeted: { isTarget = $0 }
    }
}

private struct GroupDrop: ViewModifier {
    @EnvironmentObject private var store: BrowserStore
    let groupID: UUID
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .background(isTarget ? store.theme.field : .clear)
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                store.move(id, toGroup: groupID)
                return true
            } isTargeted: { isTarget = $0 }
    }
}

private extension View {
    func tabActions(_ tab: BrowserTab) -> some View { modifier(TabActions(tab: tab)) }
    func acceptsTabs(intoGroup id: UUID) -> some View { modifier(GroupDrop(groupID: id)) }
}

// MARK: - Long-press menus

private struct TabMenu: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab

    var body: some View {
        let groups = store.workspace.groups.filter { $0.id != tab.groupID }
        let others = store.state.workspaces.filter { $0.id != store.workspace.id }
        Section {
            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(tab.id) }
            if let url = tab.url {
                Button("Copy link", systemImage: "link") { UIPasteboard.general.string = url }
            }
        }
        Section {
            Button("Add to new group", systemImage: "folder.badge.plus") { store.makeGroup(with: tab.id) }
            if !groups.isEmpty {
                Menu("Move to group", systemImage: "folder") {
                    ForEach(groups) { group in Button(group.name) { store.move(tab.id, toGroup: group.id) } }
                }
            }
            if tab.groupID != nil {
                Button("Remove from group", systemImage: "folder.badge.minus") { store.move(tab.id, toGroup: nil) }
            }
            if !others.isEmpty {
                Menu("Move to workspace", systemImage: "square.on.square") {
                    ForEach(others) { other in Button(other.name) { store.move(tab.id, toWorkspace: other.id) } }
                }
            }
        }
        Section {
            Button("Close tab", systemImage: "xmark", role: .destructive) { store.closeTab(tab.id) }
            Button("Close other tabs", systemImage: "xmark.square", role: .destructive) { store.closeOtherTabs(than: tab.id) }
                .disabled(store.workspace.tabs.count < 2)
        }
    }
}

private struct GroupMenu: View {
    @EnvironmentObject private var store: BrowserStore
    let group: TabGroup

    var body: some View {
        Button("New tab in group", systemImage: "plus") { store.newTab(inGroup: group.id) }
        Button("Edit group", systemImage: "pencil") { store.editGroup(group.id) }
        Button("Ungroup", systemImage: "folder.badge.minus") { store.ungroup(group.id) }
        Button("Close group", systemImage: "xmark", role: .destructive) { store.closeGroup(group.id) }
    }
}
