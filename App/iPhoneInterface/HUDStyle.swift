import SwiftUI
import RoutingEngine

/// Original "Rumayh HUD" chrome: dark translucent slabs, hairline teal edge, condensed caps
/// headings, tight corners. Kept deliberately small so the map stays the primary surface.
enum HUD {
    static let panel = Color(red: 0.055, green: 0.075, blue: 0.094).opacity(0.88)
    static let panelSolid = Color(red: 0.055, green: 0.075, blue: 0.094)
    static let edge = Color(red: 0.0, green: 0.76, blue: 0.68).opacity(0.45)
    static let accent = Color(red: 0.0, green: 0.76, blue: 0.68)
    static let text = Color(red: 0.96, green: 0.95, blue: 0.92)
    static let dim = Color(red: 0.96, green: 0.95, blue: 0.92).opacity(0.6)
    static let warning = Color(red: 1.0, green: 0.78, blue: 0.3)
    static let corner: CGFloat = 5

    static func heading(_ size: CGFloat = 13) -> Font { .system(size: size, weight: .heavy).width(.condensed) }
    static func body(_ size: CGFloat = 15) -> Font { .system(size: size, weight: .semibold) }
    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .bold).width(.condensed).monospacedDigit() }
}

struct HUDPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(HUD.text)
            .background(HUD.panel, in: RoundedRectangle(cornerRadius: HUD.corner))
            .overlay(RoundedRectangle(cornerRadius: HUD.corner).strokeBorder(HUD.edge, lineWidth: 1))
    }
}

extension View {
    func hudPanel() -> some View { modifier(HUDPanel()) }
}

/// Square icon button used for map controls.
struct HUDIconButton: View {
    let systemName: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .bold))
                .frame(width: 44, height: 44)
                .foregroundStyle(active ? HUD.accent : HUD.text)
        }
        .hudPanel()
        .accessibilityLabel(label)
    }
}

struct HUDTextButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(HUD.heading(14))
                .tracking(0.8)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .frame(maxWidth: prominent ? .infinity : nil)
                .foregroundStyle(prominent ? HUD.panelSolid : HUD.text)
                .background(prominent ? HUD.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: HUD.corner))
        }
        .buttonStyle(.plain)
    }
}

/// Maneuver arrows use SF Symbols (system UI, not map blips).
extension TurnDirection {
    var symbolName: String {
        switch self {
        case .straight: return "arrow.up"
        case .slightRight: return "arrow.up.right"
        case .right: return "arrow.turn.up.right"
        case .sharpRight: return "arrow.down.right"
        case .uTurnRight: return "arrow.uturn.right"
        case .slightLeft: return "arrow.up.left"
        case .left: return "arrow.turn.up.left"
        case .sharpLeft: return "arrow.down.left"
        case .uTurnLeft: return "arrow.uturn.left"
        case .roundabout: return "arrow.triangle.turn.up.right.circle"
        case .arrive: return "flag.checkered"
        }
    }
}
