import Foundation

/// Generates plausible synthetic heart-rate data so the app looks beautiful in
/// the simulator (which has no HealthKit data) and so the rendering can be
/// validated without relying on a real device or live readings.
///
/// The model is intentionally simple but produces a varied, realistic-looking
/// landscape:
///   • Resting baseline ~60 bpm with a slow circadian dip overnight
///   • Two activity bumps each day (morning workout, evening walk) whose
///     intensity varies by day-of-week and a slow seasonal modulation
///   • Per-sample jitter so adjacent buckets aren't identical
///
/// Pure functions — deterministic for a given seed, so tests can pin output.
enum DemoDataGenerator {
    /// Generate one sample per `intervalMinutes` minutes for `monthsBack`
    /// months ending today. Default 5-minute resolution gives ~12 samples per
    /// hour, plenty for averaging into hour buckets.
    static func generate(
        endingAt referenceDate: Date = Date(),
        monthsBack: Int = 12,
        intervalMinutes: Int = 5,
        calendar: Calendar = .current,
        seed: UInt64 = 0xC0FFEE
    ) -> [HeartRateSample] {
        var rng = SplitMix64(state: seed)
        var samples: [HeartRateSample] = []

        // Span: from start of (referenceDate - monthsBack months) to referenceDate.
        guard let spanStart = calendar.date(byAdding: .month, value: -monthsBack, to: referenceDate) else {
            return []
        }
        // Snap to start of that month for clean grid alignment.
        let comps = calendar.dateComponents([.year, .month], from: spanStart)
        guard let snapped = calendar.date(from: comps) else { return [] }

        let totalSeconds = referenceDate.timeIntervalSince(snapped)
        let stepSeconds = TimeInterval(intervalMinutes * 60)
        let stepCount = Int(totalSeconds / stepSeconds)
        samples.reserveCapacity(stepCount)

        for i in 0..<stepCount {
            let date = snapped.addingTimeInterval(Double(i) * stepSeconds)
            let bpm = syntheticBPM(at: date, calendar: calendar, rng: &rng)
            samples.append(HeartRateSample(date: date, bpm: bpm))
        }
        return samples
    }

    /// Synthetic BPM at a given moment. Combines circadian rhythm + activity
    /// peaks + a slow seasonal trend + noise.
    static func syntheticBPM(at date: Date, calendar: Calendar, rng: inout SplitMix64) -> Double {
        let hour = Double(calendar.component(.hour, from: date))
            + Double(calendar.component(.minute, from: date)) / 60.0
        let day = Double(calendar.component(.day, from: date))
        let weekday = calendar.component(.weekday, from: date)  // 1=Sun ... 7=Sat
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)

        // Circadian: low overnight (~52), creeps up during the day (~72).
        let circadianPhase = (hour - 4.0) / 24.0 * 2.0 * .pi
        let circadian = 62.0 + 8.0 * sin(circadianPhase)

        // Morning workout bump around 07:30 (weekdays only).
        let isWeekend = (weekday == 1 || weekday == 7)
        let morningCenter = isWeekend ? 9.5 : 7.5
        let morningSigma = 0.6
        let morningPeak = isWeekend ? 95.0 : 135.0
        let morningBump = morningPeak * exp(-pow((hour - morningCenter) / morningSigma, 2.0))

        // Evening walk/run around 18:30.
        let eveningCenter = 18.5
        let eveningSigma = 0.9
        let eveningPeak = isWeekend ? 110.0 : 120.0
        let eveningBump = eveningPeak * exp(-pow((hour - eveningCenter) / eveningSigma, 2.0))

        // Seasonal slow trend across the month (looks pretty in 3D).
        let seasonal = 4.0 * sin(dayOfYear / 30.0 * 2.0 * .pi)
        // Day-of-month wavelet adds gentle ridges.
        let dayWave = 3.0 * sin(day / 5.0 * 2.0 * .pi)

        // Noise.
        let noise = (rng.nextDouble() - 0.5) * 6.0

        let bpm = circadian + morningBump + eveningBump + seasonal + dayWave + noise
        return max(38.0, min(190.0, bpm))
    }
}

/// Generates demo workouts that line up with the heart-rate peaks produced
/// by `DemoDataGenerator`. The demo BPM curve has a morning workout bump on
/// weekdays and an evening walk every day, so we synthesise matching
/// `WorkoutSession` records the activity overlay can correlate against.
///
/// Daily step totals are no longer generated here — they're derived from
/// `DemoStepGenerator`'s bucketed output so the two views stay perfectly
/// consistent (what you see in the surface is exactly what sums to the
/// daily number shown in the overlay).
enum DemoActivityGenerator {
    static func generate(
        endingAt referenceDate: Date = Date(),
        monthsBack: Int = 12,
        calendar: Calendar = .current
    ) -> [WorkoutSession] {
        guard let spanStart = calendar.date(byAdding: .month, value: -monthsBack, to: referenceDate) else {
            return []
        }
        let comps = calendar.dateComponents([.year, .month], from: spanStart)
        guard let snapped = calendar.date(from: comps) else { return [] }

        var workouts: [WorkoutSession] = []

        let dayStep = TimeInterval(86400)
        var current = snapped
        while current < referenceDate {
            let weekday = calendar.component(.weekday, from: current)
            let isWeekend = (weekday == 1 || weekday == 7)
            let day = calendar.component(.day, from: current)
            let dow = calendar.component(.weekday, from: current)

            // Morning workout (weekdays). 30-45 min around 07:30.
            if !isWeekend {
                let dur: TimeInterval = 30 * 60 + Double((day * 137) % 900)
                if let start = calendar.date(bySettingHour: 7, minute: 30, second: 0, of: current) {
                    let end = start.addingTimeInterval(dur)
                    let activities: [(String, String)] = [
                        ("Run", "figure.run"),
                        ("HIIT", "flame.fill"),
                        ("Strength", "dumbbell.fill"),
                        ("Cycle", "bicycle"),
                    ]
                    let pick = activities[(day + dow) % activities.count]
                    workouts.append(WorkoutSession(
                        start: start, end: end,
                        activity: pick.0, symbol: pick.1,
                        energyKcal: 240 + Double((day * 19) % 120),
                        distanceMeters: pick.0 == "Run" ? 4000 + Double((day * 53) % 2000) : nil
                    ))
                }
            }

            // Evening walk every day, ~30 min around 18:30.
            if let start = calendar.date(bySettingHour: 18, minute: 30, second: 0, of: current) {
                let end = start.addingTimeInterval(30 * 60)
                workouts.append(WorkoutSession(
                    start: start, end: end,
                    activity: "Walk", symbol: "figure.walk",
                    energyKcal: 110 + Double((day * 7) % 40),
                    distanceMeters: 2000 + Double((day * 31) % 800)
                ))
            }

            current = current.addingTimeInterval(dayStep)
        }

        return workouts
    }
}

/// Generates plausible synthetic step-count data for the step surface, matching
/// the workout schedule produced by `DemoActivityGenerator` so the two
/// visualisations tell a consistent story. Deterministic for a fixed seed.
///
/// Produces one `StepSample` per `bucketMinutes` interval (default 30 min to
/// match the surface grid). The step rate is driven by three overlays:
///   • Circadian baseline — near-zero overnight, steady 400–700/hr mid-day
///   • Workout boost — step-y activities (Run / Walk / Hike) add a big burst
///     over their duration; non-step-y ones (Cycle / Strength / Yoga) add
///     only a token amount
///   • Per-bucket jitter — a small random walk so the surface isn't glassy
///
/// This design means daily totals vary naturally (~6–14k depending on workout
/// mix), weekday bumps align with morning workouts, and evening walks create
/// a second peak every day — mirroring the BPM curve's own two-peak-per-day
/// structure.
enum DemoStepGenerator {
    static func generate(
        endingAt referenceDate: Date = Date(),
        monthsBack: Int = 12,
        workouts: [WorkoutSession],
        bucketMinutes: Int = 30,
        calendar: Calendar = .current,
        seed: UInt64 = 0xFEEDBEEF
    ) -> [StepSample] {
        precondition(bucketMinutes > 0 && 1440 % bucketMinutes == 0,
                     "bucketMinutes must evenly divide 1440")
        var rng = SplitMix64(state: seed)
        guard let spanStart = calendar.date(byAdding: .month, value: -monthsBack, to: referenceDate) else {
            return []
        }
        let comps = calendar.dateComponents([.year, .month], from: spanStart)
        guard let snapped = calendar.date(from: comps) else { return [] }

        // Index workouts by start-of-day for cheap per-bucket lookup.
        var workoutsByDay: [Date: [WorkoutSession]] = [:]
        for w in workouts {
            let day = calendar.startOfDay(for: w.start)
            workoutsByDay[day, default: []].append(w)
        }

        let bucketSeconds = TimeInterval(bucketMinutes * 60)
        var samples: [StepSample] = []
        samples.reserveCapacity(Int(referenceDate.timeIntervalSince(snapped) / bucketSeconds))

        var current = snapped
        while current < referenceDate {
            let hour = calendar.component(.hour, from: current)
            let weekday = calendar.component(.weekday, from: current)
            let isWeekend = (weekday == 1 || weekday == 7)
            let dayStart = calendar.startOfDay(for: current)

            // Circadian steps-per-hour during passive activity (i.e. before
            // any workout boost is applied).
            let circadianPerHour: Double
            switch hour {
            case 0..<6:   circadianPerHour = 5        // asleep
            case 6..<8:   circadianPerHour = 220      // waking / getting ready
            case 8..<12:  circadianPerHour = isWeekend ? 380 : 580
            case 12..<14: circadianPerHour = 720      // lunch walk
            case 14..<18: circadianPerHour = 500
            case 18..<22: circadianPerHour = 380
            default:      circadianPerHour = 35       // winding down
            }

            // Workout contribution for this bucket — overlap fraction × the
            // activity's step-per-bucket rate.
            var workoutSteps: Double = 0
            let bucketEnd = current.addingTimeInterval(bucketSeconds)
            for w in workoutsByDay[dayStart] ?? [] {
                let overlap = min(w.end, bucketEnd).timeIntervalSince(max(w.start, current))
                guard overlap > 0 else { continue }
                let fraction = overlap / bucketSeconds
                let perBucket: Double
                switch w.activity {
                case "Run":      perBucket = 3400
                case "Walk":     perBucket = 2700
                case "Hike":     perBucket = 3000
                case "HIIT":     perBucket = 1200
                case "Strength": perBucket = 400
                case "Cycle":    perBucket = 200
                case "Yoga":     perBucket = 100
                default:         perBucket = 800
                }
                workoutSteps += perBucket * fraction
            }

            let bucketFraction = Double(bucketMinutes) / 60.0
            let baseSteps = circadianPerHour * bucketFraction
            // Jitter — ±30% of base, clamped to non-negative total.
            let noise = (rng.nextDouble() - 0.5) * baseSteps * 0.6
            let total = max(0, baseSteps + noise + workoutSteps)

            samples.append(StepSample(date: current, count: Int(total.rounded())))
            current = current.addingTimeInterval(bucketSeconds)
        }

        return samples
    }

    /// Sum samples by calendar day. Used so the overlay's daily step total
    /// matches the surface exactly — no drift between the two numbers.
    static func dailyTotals(from samples: [StepSample], calendar: Calendar = .current) -> [Date: Int] {
        var out: [Date: Int] = [:]
        for s in samples {
            let day = calendar.startOfDay(for: s.date)
            out[day, default: 0] += s.count
        }
        return out
    }
}

/// Tiny deterministic PRNG (SplitMix64). Lets demo generation be reproducible
/// for tests without dragging in any external dependencies.
struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextDouble() -> Double {
        // Map to [0, 1).
        Double(next() >> 11) / Double(1 << 53)
    }
}
