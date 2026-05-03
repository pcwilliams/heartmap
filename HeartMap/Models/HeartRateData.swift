import Foundation

/// A single heart-rate sample as returned by HealthKit (or synthesised by the
/// demo data generator). `bpm` is beats per minute; `date` is the moment the
/// reading was taken.
struct HeartRateSample: Equatable, Hashable {
    let date: Date
    let bpm: Double
}

/// A workout session as reported by HealthKit. Used to label peaks in the
/// heart-rate landscape with the activity that produced them.
struct WorkoutSession: Equatable, Hashable {
    let start: Date
    let end: Date
    let activity: String        // human label, e.g. "Running", "Cycling"
    let symbol: String          // SF Symbol name
    let energyKcal: Double?
    let distanceMeters: Double?
}

/// Per-day activity summary used for the explanatory overlay. Generic across
/// display modes: `peakValue` is "peak BPM" in heart mode and "peak step-count
/// in a 30-min bucket" in step mode — `mode` lets consumers format the value
/// with the right unit.
///
/// `stepCount` always refers to the day's TOTAL steps, regardless of mode, so
/// the overlay can show daily context in either view.
struct DayActivity: Equatable {
    let date: Date
    let dayOfMonth: Int
    let peakValue: Int
    let peakHour: Int
    let workout: WorkoutSession?
    let stepCount: Int?
    let mode: DisplayMode
}

/// A 2D grid of average BPM readings for a single calendar month.
///
/// Rows = days of the month (1...daysInMonth).
/// Columns = time-of-day buckets (0..<bucketsPerDay), each spanning
/// `24 / bucketsPerDay` hours.
///
/// `cells[day][bucket]` is the *average* heart rate of all samples that fell
/// inside that bucket, or `nil` if no samples were recorded. Pure value type —
/// no HealthKit dependency, so it can be built and tested in isolation.
struct HeartRateGrid: Equatable, Codable {
    /// First day of the month, in the calendar used to build the grid.
    let monthStart: Date
    /// Number of calendar days in this month (28..31).
    let daysInMonth: Int
    /// Number of time-of-day buckets per day. Defaults to 24 (one per hour).
    let bucketsPerDay: Int
    /// Average BPM per (day, bucket). nil = no readings in that slot.
    /// Indexing: cells[dayIndex (0-based)][bucketIndex].
    let cells: [[Double?]]

    /// Smallest non-nil reading in the grid (used for colour normalisation).
    let minBpm: Double
    /// Largest non-nil reading in the grid.
    let maxBpm: Double

    /// True when every cell is nil — no data at all for the month.
    var isEmpty: Bool { minBpm > maxBpm }

    /// Returns the cell value or nil. Safe against out-of-range indices.
    func value(day: Int, bucket: Int) -> Double? {
        guard day >= 0, day < daysInMonth, bucket >= 0, bucket < bucketsPerDay else { return nil }
        return cells[day][bucket]
    }
}

/// Per-month activity correlation. For each day in the grid, finds the peak
/// heart-rate hour and pairs it with the workout (if any) that overlapped that
/// hour, plus the day's total step count. Pure function — testable in isolation.
enum ActivityCorrelator {
    static func dayActivities(
        grid: HeartRateGrid,
        workouts: [WorkoutSession],
        steps: [Date: Int],
        calendar: Calendar = .current
    ) -> [DayActivity] {
        var result: [DayActivity] = []
        for d in 0..<grid.daysInMonth {
            // Peak hour and value for this day.
            var peak: Double = -1
            var peakBucket = -1
            for b in 0..<grid.bucketsPerDay {
                if let v = grid.cells[d][b], v > peak { peak = v; peakBucket = b }
            }
            guard peak > 0, peakBucket >= 0 else { continue }

            guard let dayDate = calendar.date(byAdding: .day, value: d, to: grid.monthStart) else { continue }
            let dayStart = calendar.startOfDay(for: dayDate)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayDate

            // Convert the peak bucket back into an hour-of-day so we can
            // match against workout midpoints. Buckets are uniform across
            // 1440 minutes/day, so each one spans (1440 / bucketsPerDay)
            // minutes — just compute the start hour of that bucket.
            let minutesPerBucket = 1440 / max(1, grid.bucketsPerDay)
            let peakHour = (peakBucket * minutesPerBucket) / 60
            var best: WorkoutSession?
            var bestScore = Double.infinity
            for w in workouts where w.start < dayEnd && w.end > dayStart {
                let mid = w.start.addingTimeInterval(w.end.timeIntervalSince(w.start) / 2)
                let midHour = Double(calendar.component(.hour, from: mid))
                let score = abs(midHour - Double(peakHour))
                if score < bestScore { bestScore = score; best = w }
            }

            let stepCount = steps[dayStart]
            result.append(DayActivity(
                date: dayDate,
                dayOfMonth: d + 1,
                peakValue: Int(peak.rounded()),
                peakHour: peakHour,
                workout: best,
                stepCount: stepCount,
                mode: .heart
            ))
        }
        return result
    }

    /// Top-N peak days for the month, sorted by descending peak value (BPM in
    /// heart mode). Used by the explanatory overlay to highlight a month's
    /// most intense moments.
    static func topPeaks(_ activities: [DayActivity], limit: Int = 3) -> [DayActivity] {
        Array(activities.sorted(by: { $0.peakValue > $1.peakValue }).prefix(limit))
    }
}

/// Builds `HeartRateGrid`s from raw `HeartRateSample` arrays. Pure functions —
/// no HealthKit, no UIKit, no globals — so the aggregation logic can be unit
/// tested with synthetic data.
enum HeartRateAggregator {
    /// Bucket samples for the calendar month containing `monthAnchor` into a
    /// grid of `bucketsPerDay` columns and N-day rows.
    ///
    /// Samples outside the month are silently ignored. Multiple samples that
    /// fall in the same bucket are averaged. Buckets with no samples remain
    /// `nil`. Uses the supplied `calendar` (defaulting to `.current`) so tests
    /// can pin a fixed timezone.
    static func buildGrid(
        samples: [HeartRateSample],
        monthAnchor: Date,
        bucketsPerDay: Int = 24,
        calendar: Calendar = .current
    ) -> HeartRateGrid {
        precondition(bucketsPerDay > 0 && 1440 % bucketsPerDay == 0,
                     "bucketsPerDay must evenly divide 1440 minutes (a day)")

        let comps = calendar.dateComponents([.year, .month], from: monthAnchor)
        guard let monthStart = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else {
            return HeartRateGrid(monthStart: monthAnchor, daysInMonth: 0,
                                 bucketsPerDay: bucketsPerDay, cells: [],
                                 minBpm: .infinity, maxBpm: -.infinity)
        }
        let daysInMonth = range.count
        let minutesPerBucket = 1440 / bucketsPerDay

        // Running sums for averaging.
        var sums = Array(repeating: Array(repeating: 0.0, count: bucketsPerDay), count: daysInMonth)
        var counts = Array(repeating: Array(repeating: 0, count: bucketsPerDay), count: daysInMonth)

        for sample in samples {
            guard let dayDate = calendar.date(from: calendar.dateComponents([.year, .month, .day], from: sample.date)),
                  let dayDiff = calendar.dateComponents([.day], from: monthStart, to: dayDate).day,
                  dayDiff >= 0, dayDiff < daysInMonth else { continue }
            // Cross-month guard: ensure same year+month.
            let sampleComps = calendar.dateComponents([.year, .month], from: sample.date)
            if sampleComps.year != comps.year || sampleComps.month != comps.month { continue }

            let hour = calendar.component(.hour, from: sample.date)
            let minute = calendar.component(.minute, from: sample.date)
            let minutesIntoDay = hour * 60 + minute
            let bucket = min(bucketsPerDay - 1, minutesIntoDay / minutesPerBucket)
            sums[dayDiff][bucket] += sample.bpm
            counts[dayDiff][bucket] += 1
        }

        var cells: [[Double?]] = Array(repeating: Array(repeating: nil, count: bucketsPerDay), count: daysInMonth)
        var minBpm = Double.infinity
        var maxBpm = -Double.infinity
        for d in 0..<daysInMonth {
            for b in 0..<bucketsPerDay where counts[d][b] > 0 {
                let avg = sums[d][b] / Double(counts[d][b])
                cells[d][b] = avg
                if avg < minBpm { minBpm = avg }
                if avg > maxBpm { maxBpm = avg }
            }
        }

        return HeartRateGrid(
            monthStart: monthStart,
            daysInMonth: daysInMonth,
            bucketsPerDay: bucketsPerDay,
            cells: cells,
            minBpm: minBpm,
            maxBpm: maxBpm
        )
    }
}
