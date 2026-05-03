import SwiftUI
import simd

/// SwiftUI overlay that places small numeric labels along the front (hours)
/// and right (days) edges of the 3D surface, using the renderer's own
/// projection so the labels are pinned exactly to the cube corners.
///
/// Re-projects on every layout pass — cheap because it's just a handful of
/// points per frame change. The labels don't update with the camera since the
/// orbit is disabled, but they DO follow view-size changes (rotation, etc).
struct AxisLabels: View {
    /// Renderer used for the projection. Held weakly via a coordinator so
    /// we don't fight ownership of the Metal view.
    let coordinator: HeartMapMetalView.Coordinator
    /// Number of days in the displayed month — drives the day-axis labels.
    let daysInMonth: Int

    /// Hours we want to label along the X axis (front edge).
    private let hourTicks = [0, 6, 12, 18, 24]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(hourTicks, id: \.self) { hour in
                    if let pos = projectedHour(hour, in: geo.size) {
                        Text("\(hour)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(Color.black.opacity(0.35))
                            )
                            .position(pos)
                    }
                }
                ForEach(dayTicks, id: \.self) { day in
                    if let pos = projectedDay(day, in: geo.size) {
                        Text("\(day)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(Color.black.opacity(0.35))
                            )
                            .position(pos)
                    }
                }
            }
        }
        // Always re-evaluate when day count changes (month switch).
        .id("\(daysInMonth)")
    }

    /// Day numbers to label. Capped at the actual month length so February
    /// doesn't show a phantom day 31 floating in space.
    private var dayTicks: [Int] {
        let candidates = [1, 6, 11, 16, 21, 26, 31]
        return candidates.filter { $0 <= max(1, daysInMonth) }
    }

    private func projectedHour(_ hour: Int, in size: CGSize) -> CGPoint? {
        guard let renderer = coordinator.renderer else { return nil }
        let t = Float(hour) / 24.0
        let x = HeartMapRenderer.axisCubeXMin + (HeartMapRenderer.axisCubeXMax - HeartMapRenderer.axisCubeXMin) * t
        // Slightly past the front edge so labels sit just outside the surface.
        let z = HeartMapRenderer.axisCubeZMax + 0.10
        return renderer.project(SIMD3<Float>(x, 0, z), viewSize: size)
    }

    private func projectedDay(_ day: Int, in size: CGSize) -> CGPoint? {
        guard let renderer = coordinator.renderer, daysInMonth > 0 else { return nil }
        let t = Float(day - 1) / Float(max(1, daysInMonth - 1))
        let z = HeartMapRenderer.axisCubeZMin + (HeartMapRenderer.axisCubeZMax - HeartMapRenderer.axisCubeZMin) * t
        let x = HeartMapRenderer.axisCubeXMax + 0.10
        return renderer.project(SIMD3<Float>(x, 0, z), viewSize: size)
    }
}
