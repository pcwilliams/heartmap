import Foundation

/// A single-month cardiovascular health score, derived from the month's
/// heart-rate + step grids plus the user's date of birth.
///
/// Intentionally coarse — two components, 50/50 weighted:
///   * **restingHRScore** — proxy for cardiac fitness. Lower resting HR
///     correlates strongly with lower all-cause and CVD mortality
///     (Paris/Whitehall/Framingham 2024; Health eHeart age norms).
///   * **stepsScore** — daily average mapped against the Lee 2019 plateau
///     (~7,500 steps/day) and the Mass General 2024 floor (~4,000
///     steps/day below which benefit falls off rapidly).
///
/// Composite is `0.5 × RHR + 0.5 × steps`, clamped to [0, 100]. If the
/// month has no usable HR data (e.g. month 23 for someone whose Apple
/// Watch started mid-history), the composite falls back to the steps
/// score alone so the user isn't left staring at zero.
///
/// NOT a medical score — the UI carries a disclaimer. See the references
/// in `HealthAnalyzer`'s docs for the evidence base.
struct MonthHealthScore: Equatable, Codable {
    /// First-of-month anchor the score is computed for.
    let monthAnchor: Date
    /// Age at the mid-point of the month, given the user's DOB. `nil` if
    /// DOB isn't set — the UI shows the score but hides age-relative
    /// commentary.
    let age: Int?

    /// Average-across-days daily resting heart rate (bpm). Computed from
    /// each day's minimum 30-min bucket, which approximates Apple Health's
    /// own RHR calculation well enough for a monthly aggregate. `nil`
    /// when the month has no populated buckets.
    let restingHeartRate: Int?
    /// 0–100 mapping of the resting HR against age-appropriate norms.
    let restingHRScore: Double

    /// Average of daily step totals across days that had step data.
    /// Rounded to the nearest step for display.
    let averageDailySteps: Int
    /// 0–100 mapping of that daily average against the Lee/Mass-General
    /// evidence thresholds.
    let stepsScore: Double

    /// Moderate-zone minutes (per WEEK, averaged over the month's length)
    /// where the 30-min bucket BPM sat in 50–70% of Tanaka max HR.
    let moderateMinutesPerWeek: Int
    /// Vigorous-zone minutes per week (≥70% of max HR, no upper cap).
    let vigorousMinutesPerWeek: Int
    /// 0–100 mapping of weekly-equivalent active minutes (moderate +
    /// 2×vigorous) against the AHA's 150 min/week target.
    let activeMinutesScore: Double

    /// Weighted composite of RHR (30%), steps (30%), and active minutes
    /// (40%). Active minutes gets a small edge because it's the AHA's
    /// Life's Essential 8 physical-activity component; RHR and steps are
    /// supporting signals. If the month has no HR data, the composite
    /// downgrades to steps-only so a watch-off month doesn't crater.
    let composite: Double

    /// Lazy flag for the UI — false means we couldn't extract a resting HR
    /// so the composite is downgraded to steps-only.
    var hasHeartRateData: Bool { restingHeartRate != nil }
}

/// Pure-function module that turns (HeartRateGrid, StepGrid, DOB,
/// monthAnchor) into a MonthHealthScore. No HealthKit, no SwiftUI,
/// no globals — all logic is unit testable in isolation.
///
/// ### Evidence base
///
/// * **Resting HR norms**: Health eHeart study (UCSF) — 95th percentile
///   RHR is ≤95 bpm for age ≥60, ≤100 for 45–60, ≤110 for 18–45. The
///   age shift in `restingHeartRateScore` nudges the mapping accordingly.
/// * **RHR ↔ mortality**: Paris/Whitehall/Framingham 2024 meta-analysis —
///   dose-response across RHR 55→95 with cumulative risk. Used as the
///   basis for the piecewise-linear ramp.
/// * **Steps**: Lee et al. 2019 (Harvard) — mortality benefit plateaus at
///   ~7,500 steps/day in older adults. Mass General Brigham 2024 —
///   4,000 steps/day on just 1–2 days per week reduces CVD risk 27%.
enum HealthAnalyzer {
    /// Composite weights. Active minutes gets the largest share because
    /// it's the AHA Life's Essential 8 physical-activity component and
    /// the most directly-actionable signal. RHR and steps are
    /// supporting: one cardiovascular-fitness proxy, one daily
    /// consistency measure.
    static let restingHRWeight: Double = 0.30
    static let stepsWeight: Double = 0.30
    static let activeMinutesWeight: Double = 0.40

    /// AHA/WHO/ACSM physical-activity recommendation — 150 min/week of
    /// moderate-intensity, OR 75 min/week vigorous, OR a proportional
    /// mix where vigorous counts double. Used as the "100" anchor for
    /// the active-minutes score.
    static let weeklyActiveMinutesTarget: Double = 150

    /// Compute a month's score. Returns nil only if BOTH grids are absent;
    /// with either one present we emit a score (possibly downgraded).
    static func analyze(
        heartGrid: HeartRateGrid?,
        stepGrid: StepGrid?,
        dob: Date?,
        monthAnchor: Date,
        calendar: Calendar = .current
    ) -> MonthHealthScore? {
        guard heartGrid != nil || stepGrid != nil else { return nil }

        // --- Age at mid-month ----------------------------------------------
        // Age at the month's midpoint (day 15) so a month doesn't flip age
        // on the user's actual birthday boundary.
        let ageYears: Int? = dob.flatMap { dob in
            let midPoint = calendar.date(byAdding: .day, value: 14, to: monthAnchor) ?? monthAnchor
            return calendar.dateComponents([.year], from: dob, to: midPoint).year
        }

        // --- Resting HR ----------------------------------------------------
        let rhr: Double? = heartGrid.flatMap { restingHeartRate(grid: $0) }
        let rhrInt = rhr.map { Int($0.rounded()) }
        let rhrScore = restingHeartRateScore(rhr: rhr, age: ageYears)

        // --- Steps ---------------------------------------------------------
        let avgSteps = stepGrid.map(averageDailySteps) ?? 0
        let stepsSc = stepsScore(dailyAverage: avgSteps)

        // --- Active minutes ------------------------------------------------
        let moderateM = heartGrid.map { moderateMinutes(grid: $0, age: ageYears) } ?? 0
        let vigorousM = heartGrid.map { vigorousMinutes(grid: $0, age: ageYears) } ?? 0
        let days = heartGrid?.daysInMonth ?? 30
        let moderatePerWeek = perWeekMinutes(monthlyMinutes: moderateM, daysInMonth: days)
        let vigorousPerWeek = perWeekMinutes(monthlyMinutes: vigorousM, daysInMonth: days)
        let weekly = weeklyActiveMinutes(moderate: moderatePerWeek, vigorous: vigorousPerWeek)
        let activeSc = activeMinutesScore(weeklyEquivalent: weekly)

        // --- Composite -----------------------------------------------------
        // With HR data: weighted sum of all three components.
        // Without HR data: RHR and active-minutes both collapse (no HR =
        // no zones to count) so we downgrade to a steps-weighted
        // composite re-normalised to [0, 100].
        let composite: Double
        if rhr != nil {
            composite = max(0, min(100,
                rhrScore * restingHRWeight
                + stepsSc * stepsWeight
                + activeSc * activeMinutesWeight))
        } else {
            composite = max(0, min(100, stepsSc))
        }

        return MonthHealthScore(
            monthAnchor: monthAnchor,
            age: ageYears,
            restingHeartRate: rhrInt,
            restingHRScore: rhrScore,
            averageDailySteps: avgSteps,
            stepsScore: stepsSc,
            moderateMinutesPerWeek: moderatePerWeek,
            vigorousMinutesPerWeek: vigorousPerWeek,
            activeMinutesScore: activeSc,
            composite: composite
        )
    }

    // MARK: - Component extractors (exposed for tests + detail UI)

    /// Month-average resting heart rate. For each day we take the MINIMUM
    /// populated 30-min bucket — a reasonable proxy for sleep-time RHR
    /// given 30-min aggregation granularity. Days with no data are
    /// skipped. Returns nil only if every day is empty.
    static func restingHeartRate(grid: HeartRateGrid) -> Double? {
        var sum = 0.0
        var count = 0
        for d in 0..<grid.daysInMonth {
            var dayMin = Double.infinity
            for b in 0..<grid.bucketsPerDay {
                if let v = grid.cells[d][b], v < dayMin { dayMin = v }
            }
            if dayMin.isFinite {
                sum += dayMin
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return sum / Double(count)
    }

    /// Age-predicted maximal heart rate, via Tanaka (2001):
    /// `208 − 0.7 × age`. Mean absolute error ~7 bpm — superior to the
    /// older `220 − age` across most adult age ranges, particularly for
    /// over-40s. Defaults age to 60 (roughly the demographic sweet spot
    /// for users of this app) when DOB isn't set so zones are still
    /// sensible before the user fills in their profile.
    static func maxHeartRate(age: Int?) -> Double {
        let a = Double(age ?? 60)
        return 208 - 0.7 * a
    }

    /// Boundary BPMs between heart-rate intensity zones for a given age.
    /// Anchored to the AHA's zone definitions:
    ///   * Moderate: 50–70% of max HR
    ///   * Vigorous: 70–85% of max HR (and anything above — we lump
    ///     the peak zone in with vigorous since it counts the same for
    ///     the physical-activity guideline).
    struct HRZones: Equatable {
        let moderateLow: Double
        let moderateHigh: Double
        let vigorousHigh: Double
    }

    static func heartRateZones(age: Int?) -> HRZones {
        let m = maxHeartRate(age: age)
        return HRZones(
            moderateLow: m * 0.50,
            moderateHigh: m * 0.70,
            vigorousHigh: m * 0.85
        )
    }

    /// Total moderate-zone minutes across a month. Each 30-min bucket
    /// whose average BPM sits in [50% max, 70% max) contributes
    /// `minutesPerBucket` minutes. Bucket granularity is the
    /// resolution of "did this half-hour count?" — it's coarse, but
    /// matches how the user experiences a workout (you either did one
    /// at some intensity or you didn't).
    static func moderateMinutes(grid: HeartRateGrid, age: Int?) -> Int {
        let zones = heartRateZones(age: age)
        let minutesPerBucket = 1440 / Swift.max(1, grid.bucketsPerDay)
        var minutes = 0
        for d in 0..<grid.daysInMonth {
            for b in 0..<grid.bucketsPerDay {
                if let bpm = grid.cells[d][b],
                   bpm >= zones.moderateLow, bpm < zones.moderateHigh {
                    minutes += minutesPerBucket
                }
            }
        }
        return minutes
    }

    /// Total vigorous-zone minutes across a month — BPM ≥ 70% max HR.
    /// No upper cap: anything above 85% ("peak" zone) still counts as
    /// vigorous for the AHA physical-activity guideline.
    static func vigorousMinutes(grid: HeartRateGrid, age: Int?) -> Int {
        let zones = heartRateZones(age: age)
        let minutesPerBucket = 1440 / Swift.max(1, grid.bucketsPerDay)
        var minutes = 0
        for d in 0..<grid.daysInMonth {
            for b in 0..<grid.bucketsPerDay {
                if let bpm = grid.cells[d][b], bpm >= zones.moderateHigh {
                    minutes += minutesPerBucket
                }
            }
        }
        return minutes
    }

    /// Convert a monthly minute total into a per-week average. Used so
    /// the 150 min/week AHA target is a consistent reference regardless
    /// of month length (February and August shouldn't score differently
    /// for the same activity cadence).
    static func perWeekMinutes(monthlyMinutes: Int, daysInMonth: Int) -> Int {
        guard daysInMonth > 0 else { return 0 }
        let weeks = Double(daysInMonth) / 7.0
        return Int((Double(monthlyMinutes) / weeks).rounded())
    }

    /// Weekly-equivalent active minutes — moderate plus 2× vigorous.
    /// Matches the AHA equivalence: 75 vigorous min == 150 moderate min.
    static func weeklyActiveMinutes(moderate: Int, vigorous: Int) -> Int {
        moderate + 2 * vigorous
    }

    /// Map weekly-equivalent active minutes to a 0–100 score against the
    /// AHA 150 min/week target. Linear up to 150, then caps — the Lee
    /// 2011 and later dose-response literature shows diminishing returns
    /// past ~300 min/week, and for a general "are you doing the
    /// recommended thing?" score, capping at 100 = target is the right
    /// signal.
    static func activeMinutesScore(weeklyEquivalent: Int) -> Double {
        let we = Double(Swift.max(0, weeklyEquivalent))
        if we >= weeklyActiveMinutesTarget { return 100 }
        return 100 * we / weeklyActiveMinutesTarget
    }

    /// Month-average daily step total, counted only over days that had
    /// step data — a partial month with 10 days of 8,000 steps and 20
    /// blank days should score like an 8,000-steps-per-day month, not
    /// drag the average down with zeros that mean "no device".
    static func averageDailySteps(grid: StepGrid) -> Int {
        var totals: [Int] = []
        for d in 0..<grid.daysInMonth {
            var total = 0.0
            var anyData = false
            for b in 0..<grid.bucketsPerDay {
                if let v = grid.cells[d][b] { total += v; anyData = true }
            }
            if anyData { totals.append(Int(total.rounded())) }
        }
        guard !totals.isEmpty else { return 0 }
        return totals.reduce(0, +) / totals.count
    }

    // MARK: - Scoring functions

    /// Map a resting HR in bpm to a 0–100 score.
    ///
    /// Piecewise-linear, anchored to established age norms:
    ///   * ≤60 bpm → 100 (elite cardiac fitness)
    ///   * 60→75 linear 100→70 (fit)
    ///   * 75→85 linear 70→30 (average)
    ///   * 85→95 linear 30→0 (elevated)
    ///   * ≥95 bpm → 0 (concerning, especially over 60)
    ///
    /// Age shift: under-40s tolerate a slightly higher RHR at the same
    /// fitness level, over-60s slightly less. Shifts the mapping by
    /// ±2 bpm either way — small because the underlying cohort data
    /// shows the effect is modest.
    static func restingHeartRateScore(rhr: Double?, age: Int?) -> Double {
        guard let rhr = rhr else { return 0 }
        let ageShift: Double = {
            guard let age = age else { return 0 }
            if age < 40 { return -2 }    // more lenient — younger heart
            if age > 60 { return +2 }    // stricter — fitness matters more
            return 0
        }()
        let adjusted = rhr + ageShift
        if adjusted <= 60 { return 100 }
        if adjusted >= 95 { return 0 }
        if adjusted <= 75 {
            let t = (adjusted - 60) / 15
            return 100 - 30 * t
        }
        if adjusted <= 85 {
            let t = (adjusted - 75) / 10
            return 70 - 40 * t
        }
        let t = (adjusted - 85) / 10
        return 30 - 30 * t
    }

    /// Map a daily-step average to a 0–100 score.
    ///
    /// Anchored to the Lee 2019 plateau and Mass General 2024 floor:
    ///   * ≤2000  → linear 0→10 (sedentary)
    ///   * 2000→4000 linear 10→40 (approach to mortality-reduction floor)
    ///   * 4000→7500 linear 40→100 (plateau at 7,500/day)
    ///   * >7500 → 100
    ///
    /// Beyond 7,500 the evidence is flat — pushing to 10,000+ produces no
    /// measurable extra mortality benefit in meta-analysis, so the score
    /// caps rather than rewarding diminishing returns.
    static func stepsScore(dailyAverage: Int) -> Double {
        let avg = Double(max(0, dailyAverage))
        if avg <= 2000 {
            return 10 * (avg / 2000)
        }
        if avg <= 4000 {
            return 10 + 30 * ((avg - 2000) / 2000)
        }
        if avg <= 7500 {
            return 40 + 60 * ((avg - 4000) / 3500)
        }
        return 100
    }

    // MARK: - Cardiovascular efficiency (HR vs steps per bucket)

    /// One (steps, BPM) sample from a single 30-min bucket where the
    /// user was active. Used by the efficiency scatter to explore the
    /// relationship between exertion (steps per bucket) and heart
    /// response (BPM in the same bucket).
    struct EfficiencyPoint: Equatable, Hashable {
        let steps: Int
        let bpm: Double
    }

    /// Extract paired points from the month where the user was
    /// MEANINGFULLY ACTIVE — i.e. both HR and steps data exist for the
    /// bucket and the steps count is above `minStepsThreshold`.
    ///
    /// Sedentary buckets (hours of sitting) don't tell us about cardiac
    /// response to exertion, so filtering them out keeps the scatter
    /// honest — what remains is "what did my heart do when I moved?".
    /// Default threshold: 100 steps in a 30-min window — roughly
    /// equivalent to getting up and walking around briefly.
    ///
    /// The two grids must have identical shape (same month, same
    /// bucketing); returns an empty array on mismatch.
    static func efficiencyPoints(
        heartGrid: HeartRateGrid,
        stepGrid: StepGrid,
        minStepsThreshold: Int = 100
    ) -> [EfficiencyPoint] {
        guard heartGrid.bucketsPerDay == stepGrid.bucketsPerDay,
              heartGrid.daysInMonth == stepGrid.daysInMonth else { return [] }
        var points: [EfficiencyPoint] = []
        for d in 0..<heartGrid.daysInMonth {
            for b in 0..<heartGrid.bucketsPerDay {
                guard let bpm = heartGrid.cells[d][b],
                      let stepsD = stepGrid.cells[d][b] else { continue }
                let steps = Int(stepsD.rounded())
                if steps >= minStepsThreshold {
                    points.append(EfficiencyPoint(steps: steps, bpm: bpm))
                }
            }
        }
        return points
    }

    /// Least-squares linear regression of BPM on steps.
    /// Returns `(slope, intercept)` such that `bpm ≈ slope · steps + intercept`.
    /// The slope is the cardiovascular "cost" of exertion — BPM rise per
    /// unit step rate. Multiplied by 1000 for display it becomes the
    /// intuitive "BPM per 1,000 steps in a 30-min window".
    ///
    /// Returns nil when there aren't enough points for a meaningful fit
    /// (fewer than 3) or when all points have the same X (degenerate /
    /// vertical line).
    static func linearRegression(points: [EfficiencyPoint]) -> (slope: Double, intercept: Double)? {
        guard points.count >= 3 else { return nil }
        let n = Double(points.count)
        var sumX = 0.0, sumY = 0.0, sumXY = 0.0, sumXX = 0.0
        for p in points {
            let x = Double(p.steps)
            sumX += x
            sumY += p.bpm
            sumXY += x * p.bpm
            sumXX += x * x
        }
        let denom = n * sumXX - sumX * sumX
        guard denom > 0.0001 else { return nil }  // all X identical
        let slope = (n * sumXY - sumX * sumY) / denom
        let intercept = (sumY - slope * sumX) / n
        return (slope, intercept)
    }

    /// Colour band for a composite score, used by the gauge UI. Matches
    /// the heart-ramp semantic (red = worst, green = fit, gold = elite)
    /// but muted so the Health tab feels calmer than the red-zone surface.
    static func scoreBand(_ score: Double) -> ScoreBand {
        switch score {
        case ..<40:  return .low
        case 40..<60: return .belowAverage
        case 60..<75: return .average
        case 75..<90: return .good
        default:      return .elite
        }
    }
}

/// Qualitative score band used for gauge colouring and the short caption
/// under the number.
enum ScoreBand: String {
    case low, belowAverage, average, good, elite

    var label: String {
        switch self {
        case .low:          return "Needs attention"
        case .belowAverage: return "Below average"
        case .average:      return "Average"
        case .good:         return "Good"
        case .elite:        return "Excellent"
        }
    }
}
