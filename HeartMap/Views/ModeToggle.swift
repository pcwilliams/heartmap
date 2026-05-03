import SwiftUI

/// Segmented pill that flips the surface between Heart and Steps modes.
///
/// Lives in the header. Tapping either segment changes the bound `DisplayMode`
/// with a subtle haptic tick; the active segment's fill uses a gradient that
/// matches the surface palette for that mode (pink → orange for heart, green
/// → gold for steps) so the toggle visually belongs with whatever the surface
/// currently shows.
struct ModeToggle: View {
    @Binding var mode: DisplayMode

    var body: some View {
        HStack(spacing: 4) {
            ForEach(DisplayMode.allCases, id: \.self) { m in
                segment(m)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.06))
                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        )
    }

    private func segment(_ m: DisplayMode) -> some View {
        let isActive = mode == m
        return Button {
            guard !isActive else { return }
            triggerLightHaptic()
            withAnimation(.easeInOut(duration: 0.25)) { mode = m }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: m.sfSymbol)
                    .font(.system(size: 11, weight: .bold))
                Text(m.shortTitle)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.55))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isActive ? Self.activeFill(for: m) : AnyShapeStyle(Color.clear))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(m.shortTitle) mode")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Gradient fill matching each mode's surface palette — drawn from
    /// `DisplayMode.accentGradient` so the toggle's active segment stays
    /// in lockstep with peak-card icons, splines, and progress fills.
    static func activeFill(for mode: DisplayMode) -> AnyShapeStyle {
        AnyShapeStyle(mode.accentGradient)
    }
}
