import SwiftUI

/// Top-right overlay that explains the surface peaks. In heart mode it shows
/// the month's top BPM days; in step mode it shows the top 30-minute step
/// bursts. Each row pairs the peak number with the workout that produced it
/// (midpoint-closest match) and the day's total step count for context.
///
/// The icon column is fixed-width so icons stay in a perfectly aligned
/// vertical strip regardless of how many digits the peak number has.
///
/// Each row reports its leading-edge anchor point (in the shared "surface"
/// coordinate space) via `PeakAnchorsKey`. `PeakConnectors` consumes these
/// anchors to draw a spline from every peak card down to its moment on the
/// 3D surface.
struct ActivityOverlay: View {
    let peaks: [DayActivity]
    let mode: DisplayMode

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PEAK MOMENTS")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
                .tracking(0.8)

            if peaks.isEmpty {
                Text("—")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(peaks.enumerated()), id: \.offset) { idx, p in
                        peakRow(p, rank: idx)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(panelBackground())
        .frame(maxWidth: 180, alignment: .trailing)
    }

    @ViewBuilder
    private func peakRow(_ p: DayActivity, rank: Int) -> some View {
        // Icon on the LEFT, text on the RIGHT. This puts the icon at the
        // leading edge of the row — which is where the spline anchor is
        // reported from — so the connector emerges visually from the icon
        // rather than from empty space beside it.
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(iconGradient)
                    .frame(width: 22, height: 22)
                Image(systemName: p.workout?.symbol ?? mode.sfSymbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 22)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(valueText(p))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .monospacedDigit()
                    Text(unitText)
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.45))
                        .baselineOffset(1)
                }
                HStack(spacing: 4) {
                    Text(workoutLabel(for: p))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("· \(dayHourLabel(p))")
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                        .monospacedDigit()
                }
                if let steps = p.stepCount {
                    Text(dailyStepLabel(total: steps))
                        .font(.system(size: 9, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(0.35))
                        .monospacedDigit()
                }
            }
            .frame(width: 110, alignment: .leading)
        }
        // Publish this row's anchor keyed by RANK (not dayOfMonth). Rank
        // positions are stable across month/mode flips — rank 0 is always
        // the top card — so the spline's starting point doesn't jump when
        // the underlying peaks change; only the end point (on the surface)
        // moves, and that motion is what `PeakConnectorShape` animates.
        //
        // Anchor X offset = +11 positions the spline origin at the icon's
        // centre (icon is 22pt wide, so 11pt from the row's leading edge).
        .background(
            GeometryReader { geo in
                let frame = geo.frame(in: .named("surface"))
                Color.clear.preference(
                    key: PeakAnchorsKey.self,
                    value: [rank: CGPoint(x: frame.minX + 11, y: frame.midY)])
            }
        )
    }

    private func workoutLabel(for p: DayActivity) -> String {
        p.workout?.activity ?? "Active"
    }

    private func dayHourLabel(_ p: DayActivity) -> String {
        let h = p.peakHour
        let suffix = h < 12 ? "am" : "pm"
        let h12 = (h % 12 == 0) ? 12 : (h % 12)
        return "\(p.dayOfMonth) · \(h12)\(suffix)"
    }

    private func valueText(_ p: DayActivity) -> String {
        switch mode {
        case .heart: return "\(p.peakValue)"
        case .steps: return p.peakValue.formatted()
        }
    }

    /// Unit suffix shown after the peak value.
    private var unitText: String {
        switch mode {
        case .heart: return "bpm"
        case .steps: return "steps"
        }
    }

    /// Daily step total line. "12,345 steps" in heart mode (daily context);
    /// "12,345 total" in step mode (disambiguates from the peak-bucket number).
    private func dailyStepLabel(total: Int) -> String {
        switch mode {
        case .heart: return "\(total.formatted()) steps"
        case .steps: return "\(total.formatted()) total"
        }
    }

    /// Mode-specific icon gradient — drawn from the shared palette on
    /// `DisplayMode` so all accent-coloured UI elements (toggle pill,
    /// peak icons, spline connectors) stay in lockstep.
    private var iconGradient: AnyShapeStyle {
        AnyShapeStyle(mode.accentGradient)
    }
}
