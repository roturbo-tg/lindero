import SwiftUI
import UIKit

/// The left side. It is one view that gets wider: icons keep their place and names appear beside them.
struct TabStrip: View {
    static let narrow: CGFloat = 56
    static let wide: CGFloat = 296

    @EnvironmentObject private var store: BrowserStore
    let isWide: Bool
    let toggle: () -> Void
    let togglePin: () -> Void
    /// A tab was chosen, so a floating strip can shrink again.
    let picked: () -> Void

    var body: some View {
        let theme = store.theme
        let isPinned = store.state.isTabListPinned
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 17, weight: .medium))
                        .rotationEffect(.degrees(isWide ? 180 : 0))
                        .frame(width: Self.narrow, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isWide ? "Shrink to icons" : "Show tab names")
                Spacer(minLength: 0)
                if isWide {
                    IconButton(symbol: isPinned ? "pin.fill" : "pin", label: "Keep tab names open", size: 17, width: 48, action: togglePin)
                        .foregroundStyle(isPinned ? theme.text : theme.muted)
                        .transition(.opacity)
                }
            }
            StripScroller {
                ForEach(store.workspace.sections) { section in
                    switch section {
                    case .tab(let tab):
                        StripTab(tab: tab, isWide: isWide, picked: picked)
                    case .group(let group, let tabs):
                        header(group)
                        if group.isOpen {
                            VStack(spacing: 0) {
                                ForEach(tabs) { StripTab(tab: $0, isWide: isWide, picked: picked) }
                            }
                            // The line in the group's color beside its tabs.
                            .overlay(alignment: .leading) {
                                Rectangle().fill(group.color.color).frame(width: 3).padding(.leading, 2)
                            }
                        }
                    }
                }
            }
            Divider().overlay(theme.line)
            Button { store.newTab(); picked() } label: {
                HStack(spacing: 0) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium)).frame(width: Self.narrow)
                    if isWide { Text("New tab").fixedSize().transition(.opacity) }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tab")
        }
        .frame(width: isWide ? Self.wide : Self.narrow)
        .clipped()
    }

    private func header(_ group: TabGroup) -> some View {
        HStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.18)) { store.toggleGroup(group.id) } } label: {
                HStack(spacing: 0) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(group.isOpen ? 90 : 0))
                        .frame(width: 34, height: 30)
                    if isWide {
                        Text(group.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            .padding(.trailing, 11)
                            .transition(.opacity)
                    }
                }
                .foregroundStyle(Theme.ink)
                .background(group.color.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.leading, 11)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name) tab group")
            .accessibilityHint(group.isOpen ? "Closes the group" : "Opens the group")
            if isWide {
                HStack(spacing: 0) {
                    IconButton(symbol: "plus", label: "New tab in \(group.name)", size: 16, width: 40) {
                        store.newTab(inGroup: group.id)
                        picked()
                    }
                    IconButton(symbol: "pencil", label: "Edit \(group.name)", size: 16, width: 40) { store.editGroup(group.id) }
                }
                .padding(.trailing, 7)
                .transition(.opacity)
            }
        }
        .frame(height: 44)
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

private struct StripTab: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab
    let isWide: Bool
    let picked: () -> Void

    var body: some View {
        let isOn = tab.id == store.activeTabID
        // A fixed width, so the title doesn't shorten and lengthen while the strip is moving.
        let titleWidth = TabStrip.wide - 14 - 42 - 8 - (isOn ? 40 : 0)
        HStack(spacing: 0) {
            Button { store.select(tab.id); picked() } label: {
                HStack(spacing: 0) {
                    TabIcon(tab: tab).frame(width: 42, height: 40)
                    if isWide {
                        Text(tab.title).font(.system(size: 16)).lineLimit(1)
                            .frame(width: titleWidth, alignment: .leading)
                            .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            if isWide && isOn {
                IconButton(symbol: "xmark", label: "Close \(tab.title)", size: 14, width: 40) { store.closeTab(tab.id) }
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        .background(isOn ? store.theme.selected : store.isVisible(tab.id) ? store.theme.selected.opacity(0.45) : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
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
            if tab.id != store.activeTabID {
                Button("Open beside this page", systemImage: "rectangle.split.2x1") { store.splitWith(tab.id) }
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
