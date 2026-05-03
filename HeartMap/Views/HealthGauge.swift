import SwiftUI

/// Large circular gauge visualising a 0–100 health score.
///
/// Design: the rail shows the full 0→100 gradient faintly (so the reader
/// can see where the score sits on the spectrum) and the foreground arc
/// is a SOLID band colour matching the current score's qualitative band
/// (red for "needs attention" through to teal for "excellent"). That
/// means the arc's colour directly answers the question "what kind of
/// score is this?" — without asking the reader to interpret an angular
/// gradient.
///
/// Small "0" and "100" tip labels anchor the scale so the gradient rail
/// reads as a range, not decoration. A band label underneath the big
/// number (e.g. "Good", "Excellent") makes the colour→meaning mapping
/// explicit in words too.
struct HealthGauge: View {
    /// 0–100 composite score. Nil renders an empty gauge with a dash.
    let score: Double?
    /// Qualitative band label shown under the numeric score.
    let bandLabel: String
    /// Outer diameter of the gauge.
    var size: CGFloat = 220

    /// Fraction of a full circle the arc spans. 0.82 = 82% — leaves a
    /// ~65° gap at the bottom for the "0" / "100" tip labels without
    /// crowding the numeric readout in the centre.
    private let arcTrimFraction: Double = 0.82

    /// Rotation applied to both the rail and foreground arc. 126°
    /// clockwise places the arc's start at the lower-left (7 o'clock
    /// position in SwiftUI screen coords) so the opening sits neatly
    /// below the number.
    private let arcStartRotationDegrees: Double = 126

    /// Stroke width of both the rail and the foreground arc. Wide
    /// enough to read as a meaningful progress indicator, thin enough
    /// to leave room for the big numeric readout in the centre.
    private let arcLineWidth: CGFloat = 14

    var body: some View {
        ZStack {
            // Rail — shows the full 0→100 colour spectrum at low
            // saturation. Its job is to say "this dimension runs from
            // red (low) to teal (high)".
            Circle()
                .trim(from: 0, to: arcTrimFraction)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(stops: railStops),
                        center: .center,
                        startAngle: .degrees(arcStartRotationDegrees),
                        endAngle: .degrees(arcStartRotationDegrees + 360 * arcTrimFraction)),
                    style: StrokeStyle(lineWidth: arcLineWidth, lineCap: .round)
                )
                .opacity(0.18)
                .rotationEffect(.degrees(arcStartRotationDegrees))

            // Foreground arc — solid colour for the current band. The
            // length of the arc encodes the numeric score; its colour
            // encodes the qualitative band.
            Circle()
                .trim(from: 0, to: arcTrimFraction * clamped01)
                .stroke(bandColour,
                        style: StrokeStyle(lineWidth: arcLineWidth, lineCap: .round))
                .rotationEffect(.degrees(arcStartRotationDegrees))
                .animation(.easeOut(duration: 0.45), value: score)
                .animation(.easeOut(duration: 0.45), value: bandLabel)

            // Tip markers at each end of the arc.
            endpointLabels

            // Numeric readout + captions in the centre.
            VStack(spacing: 2) {
                if let s = score {
                    Text(String(format: "%.0f", s))
                        .font(.system(size: size * 0.28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: s))
                        .animation(.easeOut(duration: 0.45), value: s)
                } else {
                    Text("—")
                        .font(.system(size: size * 0.24, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                }
                Text("HEART SCORE")
                    .font(.system(size: size * 0.055, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .tracking(1.4)
                Text(bandLabel)
                    .font(.system(size: size * 0.075, weight: .semibold, design: .rounded))
                    .foregroundStyle(bandColour)
                    .padding(.top, 4)
            }
        }
        .frame(width: size, height: size)
    }

    private var clamped01: Double {
        max(0, min(1, (score ?? 0) / 100))
    }

    /// Single colour mapped to the current score band. Saturated versions
    /// of the rail's faint stops — so the arc visibly belongs to the
    /// same colour family as the rail.
    private var bandColour: Color {
        guard let s = score else { return Color.white.opacity(0.3) }
        switch s {
        case ..<40:  return Color(red: 0.95, green: 0.25, blue: 0.30)   // red
        case 40..<60: return Color(red: 1.00, green: 0.50, blue: 0.20)  // orange
        case 60..<75: return Color(red: 1.00, green: 0.85, blue: 0.10)  // yellow
        case 75..<90: return Color(red: 0.35, green: 0.85, blue: 0.35)  // green
        default:      return Color(red: 0.15, green: 0.80, blue: 0.55)  // teal
        }
    }

    /// Tiny "0" / "100" labels at the two ends of the gauge arc. Placed
    /// just above the arc tips (7 o'clock and 5 o'clock positions).
    private var endpointLabels: some View {
        let radius = size * 0.42
        let startAngle = Angle.degrees(120)
        let endAngle = Angle.degrees(60)
        return Group {
            Text("0")
                .font(.system(size: size * 0.06, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .monospacedDigit()
                .offset(x: radius * CGFloat(cos(startAngle.radians)),
                        y: radius * CGFloat(sin(startAngle.radians)))
            Text("100")
                .font(.system(size: size * 0.06, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .monospacedDigit()
                .offset(x: radius * CGFloat(cos(endAngle.radians)),
                        y: radius * CGFloat(sin(endAngle.radians)))
        }
    }

    /// Rail gradient stops. Teal at 0.0 → red at 1.0 (empirically the
    /// layout SwiftUI's AngularGradient produces given the rotation we
    /// apply puts stop-0.0 at the "100" end of the arc — so we put the
    /// "100" colour there).
    private var railStops: [Gradient.Stop] {
        [
            .init(color: Color(red: 0.15, green: 0.80, blue: 0.55), location: 0.00),  // 100
            .init(color: Color(red: 0.35, green: 0.85, blue: 0.35), location: 0.25),  // 75
            .init(color: Color(red: 1.00, green: 0.85, blue: 0.10), location: 0.50),  // 50
            .init(color: Color(red: 1.00, green: 0.50, blue: 0.20), location: 0.75),  // 25
            .init(color: Color(red: 0.95, green: 0.25, blue: 0.30), location: 1.00),  // 0
        ]
    }
}
