import SwiftUI
import UIKit

/// The list under the workspaces button.
struct WorkspaceMenu: View {
    @EnvironmentObject private var store: BrowserStore
    @Binding var isShown: Bool

    var body: some View {
        let theme = store.theme
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.state.workspaces) { row($0, theme: theme) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 480)
            .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(theme.line).padding(.top, 8)
            Button {
                isShown = false
                store.editor = .newWorkspace
            } label: {
                Label("New workspace", systemImage: "plus")
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .frame(width: 360)
        .background(theme.menu, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, y: 14)
    }

    private func row(_ workspace: Workspace, theme: Theme) -> some View {
        let isOn = workspace.id == store.workspace.id
        let count = workspace.tabs.count
        return HStack(spacing: 0) {
            Button {
                isShown = false
                store.selectWorkspace(workspace.id)
            } label: {
                HStack(spacing: 14) {
                    WorkspaceBadge(workspace: workspace, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspace.name).fontWeight(.semibold).lineLimit(1)
                        Text(count == 1 ? "1 tab" : "\(count) tabs").font(.system(size: 14)).foregroundStyle(theme.muted)
                    }
                    Spacer(minLength: 0)
                    if isOn { Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)) }
                }
                .padding(.leading, 14)
                .frame(height: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            IconButton(symbol: workspace.isPinned ? "pin.fill" : "pin",
                       label: workspace.isPinned ? "Unpin \(workspace.name)" : "Pin \(workspace.name)", size: 15, width: 40) {
                store.updateWorkspace(workspace.id) { $0.isPinned.toggle() }
            }
            IconButton(symbol: "pencil", label: "Edit \(workspace.name)", size: 16, width: 40) {
                isShown = false
                store.editor = .workspace(workspace)
            }
        }
        .background(isOn ? theme.field : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct EditorSheet: View {
    let editor: Editor

    var body: some View {
        switch editor {
        case .group(let group): GroupEditor(group: group)
        case .workspace(let workspace): WorkspaceEditor(workspace: workspace)
        case .newWorkspace: WorkspaceEditor(workspace: nil)
        case .settings: SettingsView()
        case .sync: NavigationStack { SyncSettings() }
        case .favorites: FavoritesEditor()
        case .screenshot(let image): ScreenshotSheet(image: image)
        }
    }
}

private struct GroupEditor: View {
    @EnvironmentObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    let group: TabGroup
    @State private var name: String
    @State private var color: GroupColor

    init(group: TabGroup) {
        self.group = group
        _name = State(initialValue: group.name)
        _color = State(initialValue: group.color)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name).font(.title3)
                Swatches(options: GroupColor.allCases, selected: color, color: \.color, label: \.label) { color = $0 }
                Section {
                    Button("Ungroup") { store.ungroup(group.id); dismiss() }
                    Button("Close group", role: .destructive) { store.closeGroup(group.id); dismiss() }
                }
            }
            .navigationTitle("Tab group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        store.updateGroup(group.id, name: name.isEmpty ? group.name : name, color: color)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct WorkspaceEditor: View {
    @EnvironmentObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    /// nil makes a new one.
    let workspace: Workspace?
    @State private var name: String
    @State private var color: WorkspaceColor
    @State private var customColor: UInt32?
    @State private var icon: String
    @State private var isPinned: Bool
    @State private var asksToDelete = false

    private static let icons = ["square.grid.2x2.fill", "server.rack", "bolt.fill", "star.fill", "heart.fill", "house.fill",
                                "briefcase.fill", "cart.fill", "gamecontroller.fill", "book.fill", "film.fill", "music.note",
                                "camera.fill", "airplane", "leaf.fill", "wrench.and.screwdriver.fill", "graduationcap.fill", "macwindow"]

    init(workspace: Workspace?) {
        self.workspace = workspace
        _name = State(initialValue: workspace?.name ?? "")
        _color = State(initialValue: workspace?.color ?? .green)
        _customColor = State(initialValue: workspace?.customColor)
        _icon = State(initialValue: workspace?.icon ?? Self.icons[0])
        _isPinned = State(initialValue: workspace?.isPinned ?? true)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name).font(.title3)
                Section("Color") {
                    Swatches(options: WorkspaceColor.allCases, selected: customColor == nil ? color : nil,
                             color: { Theme($0).selected }, label: \.label) {
                        color = $0
                        customColor = nil
                    }
                    ColorPicker("Custom color", selection: Binding(
                        get: { customColor.map { Color(hex: $0) } ?? theme.selected }, set: { customColor = $0.hex }),
                                supportsOpacity: false)
                    preview
                }
                Section("Icon") {
                    HStack {
                        Text("Any emoji")
                        Spacer()
                        EmojiField(icon: $icon).frame(width: 64, height: 44)
                            .background(isEmoji ? theme.selected : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 6) {
                        ForEach(Self.icons, id: \.self) { name in
                            Button { icon = name } label: {
                                Image(systemName: name).font(.system(size: 20))
                                    .frame(width: 46, height: 46)
                                    .background(icon == name ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(name)
                            .accessibilityAddTraits(icon == name ? .isSelected : [])
                        }
                    }
                }
                Toggle("Show in the top bar", isOn: $isPinned)
                if let workspace, !workspace.isDefault {
                    Button("Delete workspace", role: .destructive) { asksToDelete = true }
                        .confirmationDialog("Delete \(workspace.name)?", isPresented: $asksToDelete, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) { store.deleteWorkspace(workspace.id); dismiss() }
                        } message: {
                            Text("Its tabs and groups go with it. This can't be undone.")
                        }
                }
            }
            .navigationTitle(workspace == nil ? "New workspace" : "Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(workspace == nil ? "Create" : "Done", action: save) }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var theme: Theme { Theme(color, custom: customColor) }
    private var isEmoji: Bool { Emoji.last(in: icon) != nil }

    /// How the top bar will look.
    private var preview: some View {
        HStack(spacing: 10) {
            WorkspaceBadge(workspace: Workspace(name: name, color: color, customColor: customColor, icon: icon))
            Text(name.isEmpty ? "Preview" : name).lineLimit(1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .background(theme.field, in: Capsule())
        }
        .foregroundStyle(theme.text)
        .padding(10)
        .background(theme.bar, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let workspace {
            store.updateWorkspace(workspace.id) {
                $0.name = trimmed.isEmpty ? workspace.name : trimmed
                $0.color = color
                $0.customColor = customColor
                $0.icon = icon
                $0.isPinned = isPinned
            }
        } else {
            store.addWorkspace(Workspace(name: trimmed.isEmpty ? "New workspace" : trimmed, color: color,
                                         customColor: customColor, icon: icon, isPinned: isPinned))
        }
        dismiss()
    }
}

private struct Swatches<Option: Hashable>: View {
    let options: [Option]
    /// nil when none of them is in use.
    let selected: Option?
    let color: (Option) -> Color
    let label: (Option) -> String
    let pick: (Option) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button { pick(option) } label: {
                    Circle().fill(color(option)).frame(width: 34, height: 34)
                        .overlay { if option == selected { Circle().strokeBorder(.white, lineWidth: 3) } }
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(option))
                .accessibilityAddTraits(option == selected ? .isSelected : [])
            }
        }
    }
}

/// Opens the emoji keyboard and keeps the last emoji typed.
private struct EmojiField: UIViewRepresentable {
    @Binding var icon: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = EmojiTextField()
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 26)
        field.textAlignment = .center
        field.tintColor = .clear
        field.attributedPlaceholder = NSAttributedString(string: "\u{1F642}", attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.4)])
        field.accessibilityLabel = "Emoji icon"
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.text = Emoji.last(in: icon) ?? ""
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: EmojiField
        init(_ parent: EmojiField) { self.parent = parent }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString text: String) -> Bool {
            if let emoji = Emoji.last(in: text) {
                parent.icon = emoji
                field.text = emoji
                field.resignFirstResponder()
            }
            return false
        }
    }
}

private final class EmojiTextField: UITextField {
    // A context of its own makes the keyboard use the mode below instead of the last one used.
    override var textInputContextIdentifier: String? { "emoji" }
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}
