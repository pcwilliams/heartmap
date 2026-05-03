import SwiftUI
import simd

/// Per-rank anchor coordinates reported by each peak row in the
/// `ActivityOverlay`, keyed by rank (0 = top card, 1 = middle, 2 = bottom)
/// rather than `dayOfMonth`. Keying by rank keeps the spline's starting
/// point stable across month/mode changes — only the end point moves, and
/// that motion is what we actually want to animate.
///
/// Captured in the shared "surface" coordinate space declared on the
/// ContentView ZStack so that `PeakConnectors` can draw lines from the
/// overlay cards directly to the corresponding 3D points.
struct PeakAnchorsKey: PreferenceKey {
    static var defaultValue: [Int: CGPoint] = [:]
    static func reduce(value: inout [Int: CGPoint], nextValue: () -> [Int: CGPoint]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Thin spline lines connecting each top-peak card in the activity overlay
/// to its exact (day, hour, value) location on the 3D Metal surface.
///
/// Two subtleties:
///
///   1. **Land on the peak, not the base.** We project using the surface's
///      *target* smoothed height (not the currently-lerping display height).
///      If we used the display height, flipping mode to a month whose new
///      top peak wasn't a peak in the old mode would leave the line stuck
///      near the base for ~1 s while the mesh caught up.
///
///   2. **Smooth animation on peak change.** `PeakConnectorShape`'s
///      `animatableData` holds `(dayOfMonth, peakHour)` as an AnimatablePair,
///      so when the rank 0 peak switches from (day 7, 7am) to (day 14, 2pm)
///      SwiftUI interpolates the path continuously rather than teleporting.
///      Keyed by `rank` via `ForEach` so the shape view persists and the
///      animatable data change triggers interpolation.
struct PeakConnectors: View {
    let peaks: [DayActivity]
    /// Rank → leading-edge (icon centre) anchor reported by the activity overlay.
    let anchors: [Int: CGPoint]
    let coordinator: HeartMapMetalView.Coordinator
    let daysInMonth: Int
    let bucketsPerDay: Int
    let mode: DisplayMode
    let metalInset: CGFloat

    var body: some View {
        GeometryReader { geo in
            let metalSize = CGSize(width: max(1, geo.size.width - metalInset * 2),
                                   height: geo.size.height)

            ZStack {
                ForEach(Array(peaks.enumerated()), id: \.offset) { rank, peak in
                    if let anchor = anchors[rank] {
                        connectorAndDot(peak: peak,
                                         anchor: anchor,
                                         metalSize: metalSize)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        // Animate when peaks change (new month, new top-3 set, or mode flip
        // re-ranking days). The shape's animatableData carries (dayOfMonth,
        // peakHour) so the line end interpolates across cells continuously
        // rather than snapping.
        .animation(.easeOut(duration: 0.28), value: peakSignature)
    }

    /// A stable hash of the current peak tuple, used as the animation
    /// trigger. Includes mode so flipping heart↔steps with the same days
    /// still animates (mode affects which scale — and thus which height —
    /// we project against).
    private var peakSignature: String {
        mode.rawValue + "|" + peaks.map { "\($0.dayOfMonth):\($0.peakHour)" }.joined(separator: ",")
    }

    @ViewBuilder
    private func connectorAndDot(peak: DayActivity,
                                  anchor: CGPoint,
                                  metalSize: CGSize) -> some View {
        PeakConnectorShape(
            coordinator: coordinator,
            anchor: anchor,
            metalSize: metalSize,
            metalInset: metalInset,
            bucketsPerDay: bucketsPerDay,
            day: Double(peak.dayOfMonth),
            hour: Double(peak.peakHour)
        )
        .stroke(strokeStyle,
                style: StrokeStyle(lineWidth: 0.8,
                                   lineCap: .round,
                                   lineJoin: .round))
        .opacity(0.6)

        // End-cap dot. Uses the same animatable shape machinery so it stays
        // in lock-step with the spline's end point.
        PeakEndDotShape(
            coordinator: coordinator,
            metalSize: metalSize,
            metalInset: metalInset,
            bucketsPerDay: bucketsPerDay,
            day: Double(peak.dayOfMonth),
            hour: Double(peak.peakHour)
        )
        .fill(strokeStyle)
        .opacity(0.9)
    }

    /// Gradient used for both the spline and the end marker. Pulled
    /// from the shared `DisplayMode.accentGradientLeading` so the line
    /// stays visually in lockstep with the rest of the mode-tinted UI
    /// (toggle, peak-card icons, scale progress bar).
    private var strokeStyle: AnyShapeStyle {
        AnyShapeStyle(mode.accentGradientLeading)
    }
}

/// Animatable shape for a single peak connector. The `(day, hour)` pair is
/// the AnimatableData — when SwiftUI interpolates between two peaks, these
/// two values tween continuously, and each intermediate `path(in:)` call
/// produces a spline landing on a *fractional* grid cell (bilinearly
/// sampled against the renderer's height field).
private struct PeakConnectorShape: Shape {
    let coordinator: HeartMapMetalView.Coordinator
    let anchor: CGPoint
    let metalSize: CGSize
    let metalInset: CGFloat
    let bucketsPerDay: Int
    var day: Double       // 1..31 (fractional during animation)
    var hour: Double      // 0..24 (fractional during animation)

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(day, hour) }
        set { day = newValue.first; hour = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        guard let target = projectedSurfacePoint(
            coordinator: coordinator,
            metalSize: metalSize,
            metalInset: metalInset,
            bucketsPerDay: bucketsPerDay,
            day: day, hour: hour
        ) else { return Path() }

        var path = Path()
        path.move(to: anchor)
        let dx = target.x - anchor.x
        let dy = target.y - anchor.y
        // Ease sideways out of the icon, then drop into the peak from
        // slightly above so the curve lands on the ridge from the sky
        // rather than cutting horizontally across it.
        let c1 = CGPoint(x: anchor.x + dx * 0.25, y: anchor.y + dy * 0.05)
        let c2 = CGPoint(x: anchor.x + dx * 0.55, y: target.y - 28)
        path.addCurve(to: target, control1: c1, control2: c2)
        return path
    }
}

/// Animatable end-cap dot. Uses the same (day, hour) AnimatableData as the
/// spline so both move together.
private struct PeakEndDotShape: Shape {
    let coordinator: HeartMapMetalView.Coordinator
    let metalSize: CGSize
    let metalInset: CGFloat
    let bucketsPerDay: Int
    var day: Double
    var hour: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(day, hour) }
        set { day = newValue.first; hour = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        guard let target = projectedSurfacePoint(
            coordinator: coordinator,
            metalSize: metalSize,
            metalInset: metalInset,
            bucketsPerDay: bucketsPerDay,
            day: day, hour: hour
        ) else { return Path() }
        let r: CGFloat = 2.5
        return Path(ellipseIn: CGRect(x: target.x - r, y: target.y - r,
                                       width: r * 2, height: r * 2))
    }
}

/// Project a fractional (day, hour) location on the surface to a 2D screen
/// point. Handles two non-obvious details:
///
///   * Uses the renderer's `surfaceTargetYAt` (not `surfaceYAt`) so the
///     returned point lands at the FINAL smoothed peak height. This avoids
///     the "spline stuck at the base" bug after a mode flip: when the new
///     rank-0 peak's cell was low in the old mode, the display heights are
///     still low mid-morph, but the target heights are already correct.
///   * Bilinearly samples the 2×2 neighbourhood around the fractional cell
///     so the end point slides smoothly across the surface during an
///     animation rather than snapping cell-by-cell.
private func projectedSurfacePoint(
    coordinator: HeartMapMetalView.Coordinator,
    metalSize: CGSize,
    metalInset: CGFloat,
    bucketsPerDay: Int,
    day: Double,
    hour: Double
) -> CGPoint? {
    guard let renderer = coordinator.renderer else { return nil }
    let cols = max(1, bucketsPerDay)
    let rows = HeartMapRenderer.meshRows  // renderer pads all months to this.

    let dFrac = max(0, min(Double(rows - 1), day - 1))
    let bFrac = max(0, min(Double(cols - 1),
                            (hour + 0.5) * Double(bucketsPerDay) / 24.0))

    let tX = Float(bFrac) / Float(max(1, cols - 1))
    let tZ = Float(dFrac) / Float(max(1, rows - 1))
    let x = HeartMapRenderer.axisCubeXMin
        + (HeartMapRenderer.axisCubeXMax - HeartMapRenderer.axisCubeXMin) * tX
    let z = HeartMapRenderer.axisCubeZMin
        + (HeartMapRenderer.axisCubeZMax - HeartMapRenderer.axisCubeZMin) * tZ

    // Bilinear sample of the target-height field at the fractional cell.
    let d0 = Int(dFrac.rounded(.down))
    let d1 = min(rows - 1, d0 + 1)
    let b0 = Int(bFrac.rounded(.down))
    let b1 = min(cols - 1, b0 + 1)
    let fd = Float(dFrac - Double(d0))
    let fb = Float(bFrac - Double(b0))

    let h00 = renderer.surfaceTargetYAt(day: d0, bucket: b0) ?? 0
    let h01 = renderer.surfaceTargetYAt(day: d0, bucket: b1) ?? h00
    let h10 = renderer.surfaceTargetYAt(day: d1, bucket: b0) ?? h00
    let h11 = renderer.surfaceTargetYAt(day: d1, bucket: b1) ?? h00
    let hb0 = h00 * (1 - fb) + h01 * fb
    let hb1 = h10 * (1 - fb) + h11 * fb
    // Slight vertical bias so the dot sits on the ridge rather than inside
    // it. Without this the dot gets occluded by the mesh itself.
    let y = hb0 * (1 - fd) + hb1 * fd + 0.02

    guard let p = renderer.project(SIMD3<Float>(x, y, z), viewSize: metalSize) else { return nil }
    return CGPoint(x: p.x + metalInset, y: p.y)
}
