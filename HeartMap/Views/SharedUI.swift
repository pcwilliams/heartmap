import SwiftUI
import UIKit

// MARK: - Shared style tokens
//
// Small shared visual constants + reusable components used across the app.
// Hoisting them here removes several instances of the same
// `RoundedRectangle + stroke overlay + fill` panel code, the same circular
// nav chevron, and the same one-line haptic call. Each is a tiny helper,
// but when there were four near-identical copies of the panel background
// and five haptic-generator lines scattered across views, small refactors
// added up to meaningful clarity.

/// Corner radius used for every translucent information panel in the app
/// (ScaleOverlay, ActivityOverlay, efficiency scatter card, Health
/// component cards). One number, one visual language.
let panelCornerRadius: CGFloat = 14

/// Background and stroke opacities for those same translucent panels.
/// Keeping them in one place means a visual tweak doesn't drift across
/// four files.
let panelFillOpacity: Double = 0.30
let panelStrokeOpacity: Double = 0.08

/// Reusable rounded-rectangle background for every translucent info panel
/// in the app. Sits behind text content via `.background { panelBackground() }`.
@ViewBuilder
func panelBackground(cornerRadius: CGFloat = panelCornerRadius) -> some View {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .fill(Color.black.opacity(panelFillOpacity))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(panelStrokeOpacity), lineWidth: 0.5)
        )
}

/// Single-line helper for the UIKit light-impact haptic used on taps
/// throughout the app. The UIImpactFeedbackGenerator needs a fresh
/// instance per tap — SwiftUI doesn't hand us a system-wide one — so
/// we just wrap the construction + call in one function.
@MainActor
func triggerLightHaptic() {
    let gen = UIImpactFeedbackGenerator(style: .light)
    gen.impactOccurred()
}

// MARK: - Reusable nav chevron

/// Circular chevron button flanking a `MonthSlider` (or any similar
/// stepper). Used at the bottom of both the Map and Health tabs. Keeps
/// the haptic + disabled-state styling consistent.
///
/// The button is disabled (not just dimmed) at the ends of the range so
/// a no-op tap doesn't fire the haptic — tapping a disabled button
/// simply does nothing, which is the right signal for "you can't go
/// further in this direction".
struct NavChevronButton: View {
    let symbol: String
    let enabled: Bool
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button {
            triggerLightHaptic()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? .white.opacity(0.75) : .white.opacity(0.20))
                .frame(width: 32, height: 32)
                .background(
                    Circle()
                        .fill(Color.white.opacity(enabled ? 0.08 : 0.04))
                        .overlay(
                            Circle().stroke(
                                Color.white.opacity(enabled ? 0.12 : 0.05),
                                lineWidth: 0.5
                            )
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - Mode-coloured gradients

extension DisplayMode {
    /// Canonical mode gradient used for the active ModeToggle segment,
    /// the ActivityOverlay peak-card icons, the PeakConnectors splines,
    /// and the ScaleOverlay loading-bar fill. One source of truth — when
    /// we want to nudge the palette, we change it once here.
    var accentGradient: LinearGradient {
        switch self {
        case .heart:
            return LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.35, blue: 0.5),
                    Color(red: 1.0, green: 0.55, blue: 0.35),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .steps:
            return LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.75, blue: 0.29),
                    Color(red: 1.00, green: 0.71, blue: 0.02),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }

    /// Same colour family but in a linear orientation suitable for
    /// progress bars / the connector splines (top-trailing → bottom-
    /// leading is the orientation PeakConnectors wants).
    var accentGradientLeading: LinearGradient {
        switch self {
        case .heart:
            return LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.55, blue: 0.35).opacity(0.9),
                    Color(red: 1.0, green: 0.35, blue: 0.5).opacity(0.6),
                ],
                startPoint: .topTrailing, endPoint: .bottomLeading
            )
        case .steps:
            return LinearGradient(
                colors: [
                    Color(red: 1.00, green: 0.71, blue: 0.02).opacity(0.9),
                    Color(red: 0.24, green: 0.75, blue: 0.29).opacity(0.6),
                ],
                startPoint: .topTrailing, endPoint: .bottomLeading
            )
        }
    }

    /// Accent gradient oriented left→right. Used by the ScaleOverlay's
    /// loading-progress bar.
    var accentGradientHorizontal: LinearGradient {
        switch self {
        case .heart:
            return LinearGradient(
                colors: [
                    Color(red: 0.20, green: 0.55, blue: 1.0),
                    Color(red: 1.00, green: 0.30, blue: 0.45),
                ],
                startPoint: .leading, endPoint: .trailing
            )
        case .steps:
            return LinearGradient(
                colors: [
                    Color(red: 0.24, green: 0.75, blue: 0.29),
                    Color(red: 1.00, green: 0.71, blue: 0.02),
                ],
                startPoint: .leading, endPoint: .trailing
            )
        }
    }
}
