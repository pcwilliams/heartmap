import SwiftUI

/// Top-left overlay shown on top of the Metal surface. Displays the current
/// month's value range for the active metric, a mode-appropriate colour scale,
/// and a tiny progress gauge showing how far the background aggregator has
/// got (for THIS mode — each mode has its own 24-month cache).
///
/// Drawn in SwiftUI so text stays crisp at any screen scale and gradients use
/// the same breakpoints the Metal ramp does.
struct ScaleOverlay: View {
    let mode: DisplayMode
    /// Actual min/max of the active metric in the displayed month. Rendered
    /// in the header so the user can see what range THIS month spans, even
    /// though the colour ramp itself always uses the fixed scale.
    let rangeMin: Int
    let rangeMax: Int
    let monthsLoaded: Int
    let monthsTotal: Int

    private var scaleMin: Int { Int(mode.scaleMin) }
    private var scaleMax: Int { Int(mode.scaleMax) }

    /// Label above the range. "BPM RANGE" for heart, "STEPS / 30M" for steps.
    private var rangeTitle: String {
        switch mode {
        case .heart: return "BPM RANGE"
        case .steps: return "STEPS / 30M"
        }
    }

    /// Mid-tick label shown halfway up the colour bar. Matches the renderer's
    /// breakpoint shift in each mode (heart's red zone kicks in at 150 bpm,
    /// steps' gold kicks in at 2000).
    private var midTickValue: Int {
        switch mode {
        case .heart: return 150
        case .steps: return 2000
        }
    }

    /// Colour-ramp gradient stops in SwiftUI form. Top of the bar = high
    /// value; bottom = floor (0 / 40 bpm). Stops mirror the Metal ramps.
    private var gradientStops: [Gradient.Stop] {
        switch mode {
        case .heart:
            // Match HeartMapRenderer.heightColor exactly — 150 is orange-red
            // (the start of the red zone), 140 is yellow, 180+ is pure red.
            return [
                .init(color: Color(red: 1.00, green: 0.00, blue: 0.00), location: 0.00),  // 190
                .init(color: Color(red: 1.00, green: 0.00, blue: 0.00), location: 0.07),  // 180
                .init(color: Color(red: 1.00, green: 0.60, blue: 0.00), location: 0.27),  // 150 — orange-red
                .init(color: Color(red: 1.00, green: 1.00, blue: 0.00), location: 0.33),  // 140 — yellow
                .init(color: Color(red: 0.00, green: 1.00, blue: 0.00), location: 0.47),  // 120 — green
                .init(color: Color(red: 0.00, green: 1.00, blue: 1.00), location: 0.60),  // 100
                .init(color: Color(red: 0.10, green: 0.40, blue: 1.00), location: 0.80),  // 70
                .init(color: Color(red: 0.00, green: 0.10, blue: 1.00), location: 1.00),  // 40
            ]
        case .steps:
            return [
                .init(color: Color(red: 1.00, green: 0.42, blue: 0.00), location: 0.00),  // 4000
                .init(color: Color(red: 1.00, green: 0.71, blue: 0.02), location: 0.25),  // 3000
                .init(color: Color(red: 0.78, green: 0.93, blue: 0.07), location: 0.50),  // 2000
                .init(color: Color(red: 0.24, green: 0.75, blue: 0.29), location: 0.75),  // 1000
                .init(color: Color(red: 0.10, green: 0.25, blue: 0.16), location: 0.94),  // 250
                .init(color: Color(red: 0.03, green: 0.12, blue: 0.06), location: 1.00),  // 0
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(rangeTitle)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.4))
                    .tracking(0.8)
                Text("\(rangeMin) – \(rangeMax)")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .monospacedDigit()
            }

            HStack(alignment: .top, spacing: 6) {
                LinearGradient(stops: gradientStops, startPoint: .top, endPoint: .bottom)
                    .frame(width: 6, height: 70)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 0) {
                    Text("\(scaleMax)")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text("\(midTickValue)")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    Text("\(scaleMin)")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(height: 70)
                .monospacedDigit()
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("TIME OF DAY")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.4))
                    .tracking(0.8)
                Text("00:00 → 24:00")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }

            // Background aggregation progress — mode-specific.
            if monthsLoaded < monthsTotal {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("LOADING")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.4))
                            .tracking(0.8)
                        Spacer(minLength: 0)
                        Text("\(monthsLoaded)/\(monthsTotal)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                                .frame(height: 3)
                            Capsule()
                                .fill(progressBarFill)
                                .frame(width: geo.size.width * progress, height: 3)
                                .animation(.easeOut(duration: 0.25), value: progress)
                        }
                    }
                    .frame(height: 3)
                }
                .frame(width: 110)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(panelBackground())
    }

    private var progress: CGFloat {
        guard monthsTotal > 0 else { return 0 }
        return CGFloat(monthsLoaded) / CGFloat(monthsTotal)
    }

    /// Progress bar gradient — matches the active mode's palette so the
    /// loading indicator feels part of the same visual family.
    private var progressBarFill: AnyShapeStyle {
        AnyShapeStyle(mode.accentGradientHorizontal)
    }
}
