import SwiftUI

/// Horizontal scroll-through-months slider. Shows month labels along a track
/// with a draggable knob — dragging snaps to the nearest month and scrolls
/// back through history. Index 0 is the current (newest) month; the slider
/// reads right-to-left so dragging the knob *left* goes back in time, which
/// matches the visual metaphor of the surface (newest at front, oldest behind).
struct MonthSlider: View {
    @Binding var monthIndex: Int
    let monthsBack: Int

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let count = max(1, monthsBack)
            // Right edge = newest (index 0), left edge = oldest.
            let stepX = width / CGFloat(count - 1 < 1 ? 1 : count - 1)
            let knobX = width - CGFloat(monthIndex) * stepX

            ZStack(alignment: .leading) {
                // Track.
                Capsule()
                    .fill(Color.white.opacity(0.08))
                    .frame(height: 6)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 14)

                // Filled trail (from knob to right edge).
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color(red: 0.20, green: 0.55, blue: 1.0),
                                 Color(red: 1.00, green: 0.30, blue: 0.45)],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(width: max(0, width - knobX - 14), height: 6)
                    .offset(x: knobX)
                    .padding(.trailing, 14)
                    .opacity(0.85)

                // Tick marks for each month.
                ForEach(0..<count, id: \.self) { i in
                    let x = width - CGFloat(i) * stepX
                    Circle()
                        .fill(i == monthIndex
                              ? Color.white
                              : Color.white.opacity(0.35))
                        .frame(width: i == monthIndex ? 8 : 4,
                               height: i == monthIndex ? 8 : 4)
                        .position(x: x, y: geo.size.height / 2)
                        .animation(.easeOut(duration: 0.18), value: monthIndex)
                }

                // Knob.
                Circle()
                    .fill(Color.white)
                    .frame(width: 22, height: 22)
                    .shadow(color: Color(red: 1.0, green: 0.3, blue: 0.45).opacity(0.6),
                            radius: 12, x: 0, y: 0)
                    .position(x: knobX, y: geo.size.height / 2)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let raw = (width - value.location.x) / stepX
                                let snapped = Int(raw.rounded())
                                let clamped = max(0, min(count - 1, snapped))
                                if clamped != monthIndex {
                                    triggerLightHaptic()
                                    monthIndex = clamped
                                }
                            }
                    )
            }
        }
        .frame(height: 44)
    }
}
