import SwiftUI

/// The "Health" pane — a cardiovascular health score derived from the
/// user's heart rate + step data and date of birth. Reuses the same
/// month-index state as the Map pane so scrolling through history works
/// consistently across tabs.
///
/// Shows:
///   * large circular gauge with the composite 0–100 score
///   * header with the selected month and the user's current age
///   * two component cards summarising resting HR and daily steps
///   * the familiar month slider at the bottom for history scrubbing
///   * a disclaimer footnote clarifying that this is informational, not
///     medical advice
struct HealthView: View {
    @ObservedObject var vm: HeartMapViewModel
    /// Persisted date of birth. Nil = user hasn't set one yet.
    let dob: Date?
    /// Tap handler for the gear button → opens the DOB settings sheet.
    let onOpenSettings: () -> Void
    /// When true, the three-card row is replaced with the HR-vs-steps
    /// scatter detail view. Triggered by tapping the ACTIVE MIN card;
    /// collapsed via the scatter's close button. Seeded from `-efficiency`
    /// launch arg for screenshot automation.
    @State private var showEfficiency: Bool = ProcessInfo.processInfo.arguments.contains("-efficiency")

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 8)

            Spacer(minLength: 8)
            HealthGauge(score: score?.composite, bandLabel: bandLabel)
            Spacer(minLength: 8)

            Group {
                if showEfficiency {
                    HREfficiencyScatter(
                        heartGrid: vm.heartGrid(at: vm.monthIndex),
                        stepGrid: vm.stepGrid(at: vm.monthIndex),
                        onClose: {
                            withAnimation(.easeInOut(duration: 0.25)) { showEfficiency = false }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                } else {
                    componentCards
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 6)

            // Match the Map pane's slider row — chevron buttons on either
            // side for single-month navigation plus the drag-scroll bar.
            HStack(spacing: 8) {
                NavChevronButton(symbol: "chevron.left",
                                  enabled: vm.monthIndex < vm.monthsBack - 1,
                                  accessibilityLabel: "Older month") {
                    vm.setMonthIndex(vm.monthIndex + 1)
                }
                MonthSlider(monthIndex: Binding(
                    get: { vm.monthIndex },
                    set: { vm.setMonthIndex($0) }
                ), monthsBack: vm.monthsBack)
                NavChevronButton(symbol: "chevron.right",
                                  enabled: vm.monthIndex > 0,
                                  accessibilityLabel: "Newer month") {
                    vm.setMonthIndex(vm.monthIndex - 1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)

            disclaimer
                .padding(.horizontal, 22)
                .padding(.bottom, 6)
        }
    }

    // MARK: - Derived

    /// Analyse the currently selected month. Pure computation from the
    /// two grids + DOB; cheap to recompute every time `monthIndex`
    /// changes (no caching needed at this level — the grids themselves
    /// are already cached).
    private var score: MonthHealthScore? {
        HealthAnalyzer.analyze(
            heartGrid: vm.heartGrid(at: vm.monthIndex),
            stepGrid: vm.stepGrid(at: vm.monthIndex),
            dob: dob,
            monthAnchor: vm.currentMonthAnchor)
    }

    private var bandLabel: String {
        guard let s = score else { return "—" }
        return HealthAnalyzer.scoreBand(s.composite).label
    }

    // MARK: - Sub-views

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.currentMonthTitle)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let age = score?.age {
                    Text("Age \(age) · cardiovascular snapshot")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                } else {
                    Text("Set your date of birth to personalise")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 34, height: 34)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.08))
                            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Health settings")
        }
    }

    /// Three-up cards — one per component. Each reads as
    /// "metric · value · qualitative band" so the user can see what's
    /// pulling the composite needle and by how much.
    @ViewBuilder
    private var componentCards: some View {
        HStack(spacing: 8) {
            componentCard(
                title: "RESTING HR",
                value: score?.restingHeartRate.map { "\($0)" } ?? "—",
                unit: "bpm",
                score: score?.restingHRScore,
                caption: rhrCaption
            )
            componentCard(
                title: "DAILY STEPS",
                value: stepsValueText,
                unit: "avg",
                score: score?.stepsScore,
                caption: stepsCaption
            )
            componentCard(
                title: "ACTIVE MIN",
                value: activeValueText,
                unit: "min/wk",
                score: score?.activeMinutesScore,
                caption: activeCaption
            )
            // Tap to expand into the efficiency scatter detail view.
            // Haptic + animation make the expansion feel deliberate and
            // hint that the Active Minutes card is "special".
            .overlay(alignment: .topTrailing) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(6)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                triggerLightHaptic()
                withAnimation(.easeInOut(duration: 0.25)) { showEfficiency = true }
            }
        }
    }

    private var rhrCaption: String {
        guard let s = score, let rhr = s.restingHeartRate else { return "No heart data" }
        switch rhr {
        case ..<60: return "Athletic range"
        case 60..<70: return "Fit range"
        case 70..<80: return "Average"
        case 80..<90: return "Elevated"
        default: return "High — worth checking"
        }
    }

    private var stepsCaption: String {
        guard let s = score else { return "—" }
        let avg = s.averageDailySteps
        switch avg {
        case ..<2000: return "Very sedentary"
        case 2000..<4000: return "Below floor"
        case 4000..<6000: return "Moving"
        case 6000..<7500: return "Nearly there"
        default: return "Meeting plateau"
        }
    }

    private var stepsValueText: String {
        guard let s = score else { return "—" }
        return s.averageDailySteps.formatted()
    }

    /// Total weekly-equivalent active minutes (moderate + 2×vigorous) —
    /// the AHA-aligned number the score is computed against.
    private var activeValueText: String {
        guard let s = score else { return "—" }
        let we = s.moderateMinutesPerWeek + 2 * s.vigorousMinutesPerWeek
        return "\(we)"
    }

    /// Short descriptive tail for the active-minutes card. Captures
    /// whether the user is meeting, below, or exceeding the AHA target.
    private var activeCaption: String {
        guard let s = score else { return "—" }
        let we = s.moderateMinutesPerWeek + 2 * s.vigorousMinutesPerWeek
        switch we {
        case 0..<30:    return "Limited activity"
        case 30..<80:   return "Below target"
        case 80..<150:  return "Approaching target"
        case 150..<300: return "Meeting AHA target"
        default:        return "Exceeding target"
        }
    }

    private func componentCard(title: String, value: String, unit: String,
                                score: Double?, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
                .tracking(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(unit)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            // Tiny linear scorebar under each component.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 3)
                    Capsule()
                        .fill(componentBarFill)
                        .frame(width: geo.size.width * CGFloat((score ?? 0) / 100), height: 3)
                        .animation(.easeOut(duration: 0.3), value: score)
                }
            }
            .frame(height: 3)
            Text(caption)
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(panelBackground())
    }

    /// Gradient matching the main gauge's band colours — red at low
    /// scores, yellow at mid, teal at high. Shared across all three
    /// component cards so the score→colour mapping is visually
    /// consistent with the gauge itself.
    private var componentBarFill: AnyShapeStyle {
        AnyShapeStyle(LinearGradient(
            colors: [
                Color(red: 0.95, green: 0.25, blue: 0.30),  // 0 — red
                Color(red: 1.00, green: 0.85, blue: 0.10),  // 50 — yellow
                Color(red: 0.15, green: 0.80, blue: 0.55),  // 100 — teal
            ],
            startPoint: .leading, endPoint: .trailing))
    }

    private var disclaimer: some View {
        Text("""
        An approximate indication based on your heart-rate and step data, \
        compared against published cardiovascular research. Not medical \
        advice — consult a clinician for health decisions.
        """)
            .font(.system(size: 10, weight: .regular, design: .rounded))
            .foregroundStyle(.white.opacity(0.35))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}
