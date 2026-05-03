import SwiftUI

/// Expandable detail view for the Active Minutes card. Shows a scatter of
/// every active 30-min bucket this month: X = steps taken in the bucket,
/// Y = BPM in the same bucket. A least-squares best-fit line through the
/// cloud is drawn in white-ish grey, and its slope is shown as "BPM per
/// 1,000 steps" — the intuitive cardiovascular "cost" of exertion.
///
/// Interpretation: a lower slope means your heart doesn't have to beat
/// as fast for the same step rate, which is what improving fitness
/// looks like. Tracked month-over-month (via the shared month slider)
/// the trend becomes visible without needing anything more sophisticated
/// than "does the line tilt less steeply than last month?".
///
/// Each dot is coloured by its BPM against the heart ramp (blue for
/// low BPM, red for high) so the scatter visually echoes the surface on
/// the Map tab — lots of red in the upper-right = lots of vigorous work.
struct HREfficiencyScatter: View {
    let heartGrid: HeartRateGrid?
    let stepGrid: StepGrid?
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            chart
                .frame(height: 180)
            caption
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(panelBackground())
    }

    // MARK: - Derived

    /// Active-bucket pairs for the month. Empty array if either grid is
    /// unavailable. Re-derived on every render (cheap — the grids are
    /// already in-memory).
    private var points: [HealthAnalyzer.EfficiencyPoint] {
        guard let h = heartGrid, let s = stepGrid else { return [] }
        return HealthAnalyzer.efficiencyPoints(heartGrid: h, stepGrid: s)
    }

    private var regression: (slope: Double, intercept: Double)? {
        HealthAnalyzer.linearRegression(points: points)
    }

    /// Axis bounds — slight padding above/below observed data so the
    /// dots don't hug the chart edges.
    private var axisBounds: (xMax: Double, yMin: Double, yMax: Double) {
        if points.isEmpty { return (4000, 40, 180) }
        let xMax = Double(points.map(\.steps).max() ?? 0)
        let yMin = points.map(\.bpm).min() ?? 40
        let yMax = points.map(\.bpm).max() ?? 180
        // Round up xMax to a nicer number so grid lines land on
        // round values.
        let xRounded = max(1000, ceil(xMax / 500) * 500)
        return (xRounded, max(40, yMin - 5), min(200, yMax + 5))
    }

    // MARK: - Sub-views

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CARDIOVASCULAR EFFICIENCY")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.4))
                    .tracking(0.8)
                if let slope = regression?.slope {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(Int((slope * 1000).rounded()))")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.92))
                            .monospacedDigit()
                        Text("bpm / 1k steps")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                } else {
                    Text("not enough active data this month")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(Color.white.opacity(0.10))
                            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close efficiency detail")
        }
    }

    // Chart paddings. Left pad accommodates the Y-axis tick labels
    // (up to 3 digits of BPM); bottom pad accommodates X-axis tick
    // labels; top/right give a little breathing room at the corners.
    private let chartLeftPad: CGFloat = 36
    private let chartRightPad: CGFloat = 10
    private let chartTopPad: CGFloat = 10
    private let chartBottomPad: CGFloat = 24

    private var chart: some View {
        Canvas { ctx, size in
            let bounds = axisBounds
            let leftPad = chartLeftPad
            let rightPad = chartRightPad
            let topPad = chartTopPad
            let bottomPad = chartBottomPad
            let plotW = size.width - leftPad - rightPad
            let plotH = size.height - topPad - bottomPad

            // Coordinate mapping helpers.
            @inline(__always) func mapX(_ s: Double) -> CGFloat {
                leftPad + plotW * CGFloat(max(0, min(bounds.xMax, s)) / bounds.xMax)
            }
            @inline(__always) func mapY(_ b: Double) -> CGFloat {
                let t = (b - bounds.yMin) / max(1, bounds.yMax - bounds.yMin)
                return topPad + plotH * CGFloat(1 - min(1, max(0, t)))
            }

            // Gridlines — 3 horizontal, 3 vertical, faint.
            var grid = Path()
            for i in 1..<4 {
                let y = topPad + plotH * CGFloat(i) / 4
                grid.move(to: CGPoint(x: leftPad, y: y))
                grid.addLine(to: CGPoint(x: leftPad + plotW, y: y))
            }
            for i in 1..<4 {
                let x = leftPad + plotW * CGFloat(i) / 4
                grid.move(to: CGPoint(x: x, y: topPad))
                grid.addLine(to: CGPoint(x: x, y: topPad + plotH))
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 0.5)

            // Axes.
            var axes = Path()
            axes.move(to: CGPoint(x: leftPad, y: topPad))
            axes.addLine(to: CGPoint(x: leftPad, y: topPad + plotH))
            axes.addLine(to: CGPoint(x: leftPad + plotW, y: topPad + plotH))
            ctx.stroke(axes, with: .color(.white.opacity(0.25)), lineWidth: 0.75)

            // Y-axis tick labels (BPM).
            let yLabels: [Double] = [bounds.yMin, (bounds.yMin + bounds.yMax) / 2, bounds.yMax]
            for label in yLabels {
                let y = mapY(label)
                let text = Text("\(Int(label.rounded()))")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
                ctx.draw(text, at: CGPoint(x: leftPad - 6, y: y), anchor: .trailing)
            }

            // X-axis tick labels (steps).
            let xLabels: [Double] = [0, bounds.xMax / 2, bounds.xMax]
            for label in xLabels {
                let x = mapX(label)
                let abbrev = label >= 1000
                    ? String(format: "%.1fk", label / 1000)
                    : "\(Int(label.rounded()))"
                let text = Text(abbrev)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
                ctx.draw(text, at: CGPoint(x: x, y: topPad + plotH + 12), anchor: .center)
            }

            // Best-fit line (draw UNDER the dots so the scatter pops on top).
            if let reg = regression {
                let y0 = reg.intercept
                let y1 = reg.slope * bounds.xMax + reg.intercept
                var line = Path()
                line.move(to: CGPoint(x: mapX(0), y: mapY(y0)))
                line.addLine(to: CGPoint(x: mapX(bounds.xMax), y: mapY(y1)))
                ctx.stroke(line, with: .color(.white.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round,
                                              dash: [4, 3]))
            }

            // Scatter dots — coloured by BPM via the heart ramp.
            // Small enough to avoid visual clutter in dense months,
            // big enough to see individual buckets in quiet ones.
            for point in points {
                let cx = mapX(Double(point.steps))
                let cy = mapY(point.bpm)
                let r: CGFloat = 2.5
                let norm = Float((point.bpm - 40) / 150)
                let simd = DisplayMode.heartColor(norm)
                let color = Color(.sRGB,
                                  red: Double(simd.x),
                                  green: Double(simd.y),
                                  blue: Double(simd.z),
                                  opacity: 0.8)
                let rect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
    }

    private var caption: some View {
        // Dynamic narrative based on the regression. Helps users grasp
        // what they're looking at in one sentence; hides when there
        // isn't enough data to form a view.
        let text: String
        if let slope = regression?.slope {
            let bpmPerK = Int((slope * 1000).rounded())
            text = "Your heart rises ~\(bpmPerK) bpm per extra 1,000 steps in a 30-min window. Lower is fitter — watch this number trend as you scroll months."
        } else {
            text = "Each dot is a 30-min window where you moved. Not enough active buckets in this month to draw a fit line — scroll to a busier month to see the trend."
        }
        return Text(text)
            .font(.system(size: 10, weight: .regular, design: .rounded))
            .foregroundStyle(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }
}
