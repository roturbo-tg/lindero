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
                    IconButton(symbol: "magnifyingglass", label: "Search tabs", size: 17, width: 44) { store.perform(.tabSearch); picked() }
                        .transition(.opacity)
                    IconButton(symbol: isPinned ? "pin.fill" : "pin", label: "Keep tab names open", size: 17, width: 48, action: togglePin)
                        .foregroundStyle(isPinned ? theme.text : theme.muted)
                        .transition(.opacity)
                }
            }
            let pinned = store.workspace.pinnedItems
            if !pinned.isEmpty {
                pinnedTabs(pinned)
                Divider().overlay(theme.line).padding(.horizontal, 10).padding(.vertical, 4)
            }
            StripScroller {
                ForEach(store.workspace.sections) { section in
                    switch section {
                    case .item(let item):
                        StripRow(item: item, isWide: isWide, picked: picked)
                    case .group(let group, let items):
                        header(group)
                        if group.isOpen {
                            VStack(spacing: 0) {
                                ForEach(items) { StripRow(item: $0, isWide: isWide, picked: picked) }
                            }
                            // The line in the group's color beside its tabs.
                            .overlay(alignment: .leading) {
                                Rectangle().fill(group.color.color).frame(width: 3).padding(.leading, 2)
                            }
                        }
                    }
                }
            }
            if store.picked != nil { PickedBar() }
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

    /// Icons only, side by side when there's room. They don't scroll away with the rest.
    private func pinnedTabs(_ items: [StripItem]) -> some View {
        let across = isWide ? 5 : 1
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(isWide ? 54 : 46), spacing: 2), count: across), alignment: .leading, spacing: 4) {
                ForEach(items) { PinnedTab(item: $0, picked: picked) }
            }
            .padding(.horizontal, 5)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(CGFloat((items.count + across - 1) / across) * 44, 264))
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
        .stripDrag(BrowserStore.dragText(group: group.id))
        .stripDrop(onto: group.id)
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

/// A tab, or the two tabs of a split in one frame.
private struct StripRow: View {
    @EnvironmentObject private var store: BrowserStore
    let item: StripItem
    let isWide: Bool
    let picked: () -> Void

    var body: some View {
        let theme = store.theme
        let isOn = item.tabs.contains { store.isVisible($0.id) }
        Group {
            switch item {
            case .tab(let tab):
                StripTab(tab: tab, isWide: isWide, isOn: isOn, picked: picked)
            case .pair(let first, let second):
                let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    half(first, isOn: isOn)
                    Rectangle().fill(theme.line).frame(width: isWide ? 1 : 24, height: isWide ? 22 : 1)
                    half(second, isOn: isOn)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(theme.line, lineWidth: 1).allowsHitTesting(false) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Split screen")
            }
        }
        .background(isOn ? theme.selected : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .stripDrag(item.id.uuidString)
        .stripDrop(onto: item.id)
    }

    private func half(_ tab: BrowserTab, isOn: Bool) -> some View {
        StripTab(tab: tab, isWide: isWide, isOn: isOn, isHalf: true, picked: picked)
            .background(isOn && tab.id == store.activeTabID ? Color.white.opacity(0.13) : .clear)
    }
}

private struct StripTab: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab
    let isWide: Bool
    let isOn: Bool
    /// One of the two tabs of a split, so there's half the room.
    var isHalf = false
    let picked: () -> Void
    @State private var isHovered = false

    var body: some View {
        let isChoosing = store.picked != nil
        let isTicked = store.picked?.contains(tab.id) == true
        let showsClose = isWide && !isChoosing && !isHalf && (isOn || isHovered)
        // Fixed, so the title doesn't shorten and lengthen while the strip is moving.
        let titleWidth = (isHalf ? 92 : TabStrip.wide - 14 - 42 - 8) - (showsClose ? 40 : 0)
        HStack(spacing: 0) {
            Button {
                if isChoosing { store.togglePicked(tab.id) } else { store.select(tab.id); picked() }
            } label: {
                HStack(spacing: 0) {
                    Group {
                        if isChoosing {
                            Image(systemName: isTicked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20)).foregroundStyle(isTicked ? store.theme.tint : store.theme.muted)
                        } else {
                            TabIcon(tab: tab)
                        }
                    }
                    .frame(width: 42, height: 40)
                    .overlay(alignment: .bottomTrailing) { if !isWide { SoundMark(id: tab.id, size: 10).padding(4) } }
                    if isWide {
                        HStack(spacing: 6) {
                            Text(tab.name).font(.system(size: isHalf ? 14 : 16)).lineLimit(1)
                            SoundMark(id: tab.id, size: 13)
                        }
                        .frame(width: titleWidth, alignment: .leading)
                        .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.name)
            .accessibilityAddTraits(isOn || isTicked ? .isSelected : [])
            if showsClose {
                IconButton(symbol: "xmark", label: "Close \(tab.name)", size: 14, width: 40) { store.closeTab(tab.id) }
                    .transition(.opacity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
        .background(isHovered && !isOn ? store.theme.field : .clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .background(MouseButtons { if $0 == .middle { store.closeUnlessPinned(tab.id) } })
        .id(tab.id)
        .contextMenu { TabMenu(tab: tab) }
    }
}

private struct PinnedTab: View {
    @EnvironmentObject private var store: BrowserStore
    let item: StripItem
    let picked: () -> Void
    @State private var isHovered = false

    var body: some View {
        let tab = item.tabs.first { $0.id == store.activeTabID } ?? item.tabs[0]
        let isOn = item.tabs.contains { store.isVisible($0.id) }
        Button { store.select(tab.id); picked() } label: {
            HStack(spacing: item.tabs.count > 1 ? -5 : 0) {
                ForEach(item.tabs) { TabIcon(tab: $0) }
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .overlay(alignment: .bottomTrailing) { SoundMark(id: tab.id, size: 10).padding(4) }
            .background(isOn ? store.theme.selected : store.theme.field.opacity(isHovered ? 1 : 0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tab.name), pinned")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { isHovered = $0 }
        .contextMenu { TabMenu(tab: tab) }
        .stripDrag(item.id.uuidString)
        .stripDrop(onto: item.id)
    }
}

/// A speaker on tabs that make sound, or a crossed-out one on muted tabs.
private struct SoundMark: View {
    @EnvironmentObject private var store: BrowserStore
    let id: UUID
    let size: CGFloat

    var body: some View {
        if store.tab(id)?.isMuted == true {
            mark("speaker.slash.fill")
        } else if let page = store.loaded[id] {
            Playing(page: page) { mark("speaker.wave.2.fill") }
        }
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(store.theme.tint)
            .accessibilityLabel(symbol.contains("slash") ? "Muted" : "Playing sound")
    }

    private struct Playing<Mark: View>: View {
        @ObservedObject var page: WebTab
        @ViewBuilder let mark: Mark
        var body: some View { if page.isPlayingSound { mark } }
    }
}

/// What to do with the ticked tabs.
private struct PickedBar: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let count = store.picked?.count ?? 0
        let others = store.state.workspaces.filter { $0.id != store.workspace.id }
        VStack(spacing: 0) {
            Divider().overlay(store.theme.line)
            HStack(spacing: 0) {
                Text(count == 1 ? "1 tab" : "\(count) tabs").font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.leading, 14)
                Spacer(minLength: 0)
                Group {
                    IconButton(symbol: "xmark.square", label: "Close them", size: 18, width: 42) { store.closePicked() }
                    Menu {
                        Button("New group", systemImage: "folder.badge.plus") { store.groupPicked() }
                        ForEach(store.workspace.groups) { group in Button(group.name) { store.movePicked(toGroup: group.id) } }
                        Button("No group", systemImage: "folder.badge.minus") { store.movePicked(toGroup: nil) }
                    } label: { symbol("folder") }
                        .accessibilityLabel("Put them in a group")
                    Menu {
                        ForEach(others) { other in Button(other.name) { store.movePicked(toWorkspace: other.id) } }
                    } label: { symbol("square.on.square") }
                        .accessibilityLabel("Move them to a workspace")
                        .disabled(others.isEmpty)
                }
                .buttonStyle(.plain)
                .disabled(count == 0)
                .opacity(count == 0 ? 0.4 : 1)
                Button("Done") { store.picked = nil }.fontWeight(.semibold).frame(width: 64, height: 44)
            }
            .frame(height: 50)
        }
        .frame(width: TabStrip.wide)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium)).frame(width: 42, height: 44).contentShape(Rectangle())
    }
}

/// Dropping a tab or a group here puts it in this place.
private struct StripDrop: ViewModifier {
    @EnvironmentObject private var store: BrowserStore
    let target: UUID
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isTarget { Rectangle().fill(store.theme.tint).frame(height: 3).allowsHitTesting(false) }
            }
            .dropDestination(for: String.self) { items, _ in store.drop(items.first, onto: target) } isTargeted: { isTarget = $0 }
    }
}

private struct StripDrag: ViewModifier {
    @EnvironmentObject private var store: BrowserStore
    let text: String

    func body(content: Content) -> some View {
        content.onDrag {
            if UUID(uuidString: text) != nil { store.dragBegan() }
            return NSItemProvider(object: text as NSString)
        }
    }
}

private extension View {
    func stripDrag(_ text: String) -> some View { modifier(StripDrag(text: text)) }
    func stripDrop(onto id: UUID) -> some View { modifier(StripDrop(target: id)) }
}

// MARK: - Long-press menus

private struct TabMenu: View {
    @EnvironmentObject private var store: BrowserStore
    let tab: BrowserTab

    var body: some View {
        let groups = store.workspace.groups.filter { $0.id != tab.groupID }
        let others = store.state.workspaces.filter { $0.id != store.workspace.id }
        let isSplit = store.workspace.pair(of: tab.id) != nil
        let below = store.workspace.below(tab.id)
        Section {
            Button(tab.pinned ? "Unpin" : "Pin", systemImage: tab.pinned ? "pin.slash" : "pin") { store.setPinned(tab.id, !tab.pinned) }
            Button("Rename", systemImage: "pencil") { store.rename(tab.id) }
            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(tab.id) }
            if let url = tab.url {
                Button("Copy link", systemImage: "link") { UIPasteboard.general.string = url }
            }
            if WebTab.canMute {
                Button(tab.isMuted == true ? "Unmute" : "Mute", systemImage: tab.isMuted == true ? "speaker.wave.2" : "speaker.slash") { store.toggleMute(tab.id) }
            }
            Button("Select several tabs", systemImage: "checkmark.circle") { store.startPicking(with: tab.id) }
        }
        Section {
            if isSplit {
                Button("Separate into two tabs", systemImage: "rectangle.split.2x1.slash") { store.endSplit(tab.id) }
            } else if !store.isVisible(tab.id) {
                Button("Open beside this page", systemImage: "rectangle.split.2x1") { store.splitWith(tab.id) }
            }
        }
        Section {
            Button("Add to new group", systemImage: "folder.badge.plus") { store.makeGroup(with: [tab.id]) }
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
                    ForEach(others) { other in Button(other.name) { store.move([tab.id], toWorkspace: other.id) } }
                }
            }
        }
        Section {
            Button("Close tab", systemImage: "xmark", role: .destructive) { store.closeTab(tab.id) }
            Button("Close other tabs", systemImage: "xmark.square", role: .destructive) { store.closeOtherTabs(than: tab.id) }
                .disabled(store.workspace.tabs.count < 2)
            Button("Close tabs below", systemImage: "arrow.down.square", role: .destructive) { store.closeTabs(below) }
                .disabled(below.isEmpty)
            Button("Close duplicate tabs", systemImage: "square.on.square.dashed", role: .destructive) { store.closeDuplicates() }
        }
    }
}

private struct GroupMenu: View {
    @EnvironmentObject private var store: BrowserStore
    let group: TabGroup

    var body: some View {
        Button("New tab in group", systemImage: "plus") { store.newTab(inGroup: group.id) }
        Button("Edit group", systemImage: "pencil") { store.editGroup(group.id) }
        let others = store.state.workspaces.filter { $0.id != store.workspace.id }
        if !others.isEmpty {
            Menu("Move to workspace", systemImage: "square.on.square") {
                ForEach(others) { other in Button(other.name) { store.moveGroup(group.id, toWorkspace: other.id) } }
            }
        }
        Button("Ungroup", systemImage: "folder.badge.minus") { store.ungroup(group.id) }
        Button("Close group", systemImage: "xmark", role: .destructive) { store.closeGroup(group.id) }
    }
}
