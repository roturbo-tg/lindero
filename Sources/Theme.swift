import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

/// The colours a workspace gives the whole interface.
struct Theme {
    var bar, field, side, menu, selected, text, muted, line, tint: Color
    /// Dark ink for use on top of the bright tint and group colours.
    static let ink = Color(hex: 0x14181f)

    init(_ color: WorkspaceColor) {
        text = Color(hex: 0xf1f4f6)
        muted = Color(hex: 0xb4bdc6)
        switch color {
        case .green:
            bar = Color(hex: 0x2a3527); field = Color(hex: 0x3a4736); side = Color(hex: 0x263123)
            menu = Color(hex: 0x1b241a); selected = Color(hex: 0x2b6122); line = Color(hex: 0x46543f); tint = Color(hex: 0xffc56b)
            return
        case .slate:
            bar = Color(hex: 0x2b3243); field = Color(hex: 0x3a4257); side = Color(hex: 0x272e3e)
            menu = Color(hex: 0x151b29); selected = Color(hex: 0x20508f); line = Color(hex: 0x465069); tint = Color(hex: 0xb795fc)
            return
        default:
            break
        }
        let hue: Double
        var strength = 1.0
        switch color {
        case .teal: hue = 0.49
        case .blue: hue = 0.58
        case .purple: hue = 0.74
        case .pink: hue = 0.89
        case .red: hue = 0.0
        case .orange: hue = 0.07
        default: hue = 0.6; strength = 0.2
        }
        func shade(_ saturation: Double, _ brightness: Double) -> Color {
            Color(hue: hue, saturation: saturation * strength, brightness: brightness)
        }
        bar = shade(0.36, 0.24)
        field = shade(0.32, 0.32)
        side = shade(0.36, 0.22)
        menu = shade(0.44, 0.15)
        selected = strength < 1 ? Color(hex: 0x4a5058) : shade(0.68, 0.46)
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
            .fill(Theme(workspace.color).tint)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: workspace.icon)
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(Theme.ink)
            }
    }
}
