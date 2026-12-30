import SwiftUI

extension Color {
    var hex: UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
        func byte(_ part: CGFloat) -> UInt32 { UInt32((min(max(part, 0), 1) * 255).rounded()) }
        return byte(red) << 16 | byte(green) << 8 | byte(blue)
    }

    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// The colours a workspace gives the whole interface.
struct Theme {
    var bar, field, side, menu, selected, text, muted, line, tint: Color
    /// Dark ink for use on top of the bright tint and group colours.
    static let ink = Color(hex: 0x14181f)

    init(_ workspace: Workspace) { self.init(workspace.color, custom: workspace.customColor) }

    init(_ color: WorkspaceColor, custom: UInt32? = nil) {
        if let custom {
            // Only the hue and strength are taken, so white text stays readable on any choice.
            var hue: CGFloat = 0, saturation: CGFloat = 0
            UIColor(Color(hex: custom)).getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
            self.init(hue: hue, strength: min(1, saturation / 0.6))
            return
        }
        switch color {
        case .green:
            self.init(bar: 0x2a3527, field: 0x3a4736, side: 0x263123, menu: 0x1b241a, selected: 0x2b6122, line: 0x46543f, tint: 0xffc56b)
        case .slate:
            self.init(bar: 0x2b3243, field: 0x3a4257, side: 0x272e3e, menu: 0x151b29, selected: 0x20508f, line: 0x465069, tint: 0xb795fc)
        case .graphite: self.init(hue: 0.6, strength: 0.2)
        case .teal: self.init(hue: 0.49, strength: 1)
        case .blue: self.init(hue: 0.58, strength: 1)
        case .purple: self.init(hue: 0.74, strength: 1)
        case .pink: self.init(hue: 0.89, strength: 1)
        case .red: self.init(hue: 0, strength: 1)
        case .orange: self.init(hue: 0.07, strength: 1)
        }
    }

    private init(bar: UInt32, field: UInt32, side: UInt32, menu: UInt32, selected: UInt32, line: UInt32, tint: UInt32) {
        text = Color(hex: 0xf1f4f6)
        muted = Color(hex: 0xb4bdc6)
        self.bar = Color(hex: bar)
        self.field = Color(hex: field)
        self.side = Color(hex: side)
        self.menu = Color(hex: menu)
        self.selected = Color(hex: selected)
        self.line = Color(hex: line)
        self.tint = Color(hex: tint)
    }

    private init(hue: Double, strength: Double) {
        text = Color(hex: 0xf1f4f6)
        muted = Color(hex: 0xb4bdc6)
        func shade(_ saturation: Double, _ brightness: Double) -> Color {
            Color(hue: hue, saturation: saturation * strength, brightness: brightness)
        }
        bar = shade(0.36, 0.24)
        field = shade(0.32, 0.32)
        side = shade(0.36, 0.22)
        menu = shade(0.44, 0.15)
        selected = strength < 0.25 ? Color(hex: 0x4a5058) : shade(0.68, 0.46)
        line = shade(0.30, 0.38)
        tint = shade(0.42, 0.95)
    }
}

extension WorkspaceColor {
    var label: String { rawValue.capitalized }
}

extension GroupColor {
    var label: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .grey: return Color(hex: 0xb8bec7)
        case .blue: return Color(hex: 0x6fa0fb)
        case .red: return Color(hex: 0xf28b82)
        case .yellow: return Color(hex: 0xf2cf66)
        case .green: return Color(hex: 0x86cf8f)
        case .pink: return Color(hex: 0xf56cbd)
        case .purple: return Color(hex: 0xcf88dc)
        case .cyan: return Color(hex: 0x4fb9ae)
        case .orange: return Color(hex: 0xe6955f)
        }
    }
}

/// A 44-point icon button, the smallest comfortable size for a finger.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 19
    var width: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(label)
    }
}

struct WorkspaceBadge: View {
    let workspace: Workspace
    var size: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Theme(workspace).tint)
            .frame(width: size, height: size)
            .overlay {
                if Emoji.last(in: workspace.icon) != nil {
                    Text(workspace.icon).font(.system(size: size * 0.62)).fixedSize()
                } else {
                    Image(systemName: workspace.icon)
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(Theme.ink)
                }
            }
    }
}
