import Foundation
import simd

/// Which metric the surface is currently rendering — selected by the user via
/// the segmented toggle in the header and persisted in UserDefaults.
///
/// Each mode carries the fixed scale endpoints used to normalise values into
/// [0, 1] for the shader, and owns its colour ramp. Keeping both concerns on
/// the mode enum lets the renderer stay data-agnostic: it just takes a grid
/// of cells plus a mode and applies the right scale + palette.
enum DisplayMode: String, CaseIterable, Hashable, Codable {
    case heart
    case steps

    /// Fixed lower bound for the colour ramp + height normalisation. Constant
    /// across months so the same value always maps to the same colour —
    /// what makes cross-month comparison possible at a glance.
    var scaleMin: Double {
        switch self {
        case .heart: return 40      // deep resting
        case .steps: return 0       // sleep / sedentary
        }
    }

    /// Fixed upper bound. Values beyond this clamp to the top colour.
    var scaleMax: Double {
        switch self {
        case .heart: return 190     // max effort
        case .steps: return 4000    // a sustained run for a full 30 min
        }
    }

    /// Human-readable unit label used in overlays.
    var unitLabel: String {
        switch self {
        case .heart: return "bpm"
        case .steps: return "steps"
        }
    }

    /// Short title used in the segmented toggle.
    var shortTitle: String {
        switch self {
        case .heart: return "Heart"
        case .steps: return "Steps"
        }
    }

    /// SF Symbol rendered in the toggle + header badge.
    var sfSymbol: String {
        switch self {
        case .heart: return "heart.fill"
        case .steps: return "figure.walk"
        }
    }

    /// Colour for a normalised height `t` (0 = scaleMin, 1 = scaleMax) in
    /// this mode. Dispatches to the mode-specific ramp.
    static func color(_ t: Float, mode: DisplayMode) -> SIMD4<Float> {
        switch mode {
        case .heart: return heartColor(t)
        case .steps: return stepsColor(t)
        }
    }

    /// Heart-rate ramp. Breakpoints tuned so that 150 bpm is visibly
    /// ORANGE-red (the start of the red zone for a 60-year-old — AHA's
    /// 220-age max × 85% threshold lands right around there) and 180 bpm is
    /// already deep red. Yellow is reserved for 140-ish; anything above
    /// that is unambiguously "warm" to the eye.
    ///
    ///   t = 0.00 (40 bpm)  → deep blue
    ///   t = 0.20 (70)      → cyan-blue
    ///   t = 0.40 (100)     → cyan
    ///   t = 0.53 (120)     → green
    ///   t = 0.67 (140)     → yellow
    ///   t = 0.73 (150)     → orange-red (red zone starts)
    ///   t = 0.93 (180)     → deep red
    ///   t = 1.00 (190)     → max red
    static func heartColor(_ t: Float) -> SIMD4<Float> {
        let v = max(0, min(1, t))
        if v < 0.20 {                       // 40-70: blue → cyan-blue
            let s = v / 0.20
            return SIMD4(0.10 * s, 0.30 * s + 0.10, 1, 1)
        } else if v < 0.40 {                // 70-100: cyan-blue → cyan
            let s = (v - 0.20) / 0.20
            return SIMD4(0.10 * (1 - s), 0.40 + 0.60 * s, 1, 1)
        } else if v < 0.53 {                // 100-120: cyan → green
            let s = (v - 0.40) / 0.13
            return SIMD4(0, 1, 1 - s, 1)
        } else if v < 0.67 {                // 120-140: green → yellow
            let s = (v - 0.53) / 0.14
            return SIMD4(s, 1, 0, 1)
        } else if v < 0.73 {                // 140-150: yellow → orange
            let s = (v - 0.67) / 0.06
            return SIMD4(1, 1 - 0.4 * s, 0, 1)
        } else if v < 0.93 {                // 150-180: orange → deep red
            let s = (v - 0.73) / 0.20
            return SIMD4(1, 0.6 - 0.6 * s, 0, 1)
        } else {                            // 180-190: pure red
            return SIMD4(1, 0, 0, 1)
        }
    }

    /// Steps ramp — green → gold → amber. 0 steps/30-min at the floor (deep
    /// forest), 4000+ saturating at the top (hot amber — sustained running).
    ///
    ///   t = 0.00 (0)      → deep forest (near-black green)
    ///   t = 0.06 (250)    → muted teal-green
    ///   t = 0.25 (1000)   → walking green
    ///   t = 0.50 (2000)   → lime (yellow-green)
    ///   t = 0.75 (3000)   → gold
    ///   t = 1.00 (4000+)  → warm amber
    static func stepsColor(_ t: Float) -> SIMD4<Float> {
        let v = max(0, min(1, t))
        if v < 0.06 {                       // 0 → 250
            let s = v / 0.06
            return SIMD4(0.03 + 0.07 * s, 0.12 + 0.13 * s, 0.06 + 0.10 * s, 1)
        } else if v < 0.25 {                // 250 → 1000
            let s = (v - 0.06) / 0.19
            return SIMD4(0.10 + 0.14 * s, 0.25 + 0.50 * s, 0.16 + 0.13 * s, 1)
        } else if v < 0.50 {                // 1000 → 2000
            let s = (v - 0.25) / 0.25
            return SIMD4(0.24 + 0.54 * s, 0.75 + 0.18 * s, 0.29 - 0.22 * s, 1)
        } else if v < 0.75 {                // 2000 → 3000
            let s = (v - 0.50) / 0.25
            return SIMD4(0.78 + 0.22 * s, 0.93 - 0.22 * s, 0.07 - 0.05 * s, 1)
        } else {                            // 3000 → 4000+
            let s = (v - 0.75) / 0.25
            return SIMD4(1.0, 0.71 - 0.29 * s, 0.02 * (1 - s), 1)
        }
    }

    /// UserDefaults key for the persisted mode selection.
    static let userDefaultsKey = "heartmap.displayMode"
}
