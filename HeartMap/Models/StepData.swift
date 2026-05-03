import Foundation

/// A single step-count reading covering an interval. `count` is the number
/// of steps recorded between `date` and the implicit end of the interval
/// (set by whoever produced the sample — HealthKit's bucketed query uses
/// 30-minute intervals; the demo generator matches that).
struct StepSample: Equatable, Hashable {
    /// Start of the reporting interval.
    let date: Date
    /// Steps recorded in the interval.
    let count: Int
}

/// A 2D grid of step counts for a single calendar month.
///
/// Shape matches `HeartRateGrid` so the renderer can treat both the same way.
/// Rows = days of the month (1...daysInMonth).
/// Columns = time-of-day buckets (0..<bucketsPerDay).
///
/// `cells[day][bucket]` is the SUM of steps recorded in that bucket (unlike
/// heart rate which averages — steps are a count, summing is the natural
/// aggregation). `nil` means no readings at all were observed for that slot.
struct StepGrid: Equatable, Codable {
    let monthStart: Date
    let daysInMonth: Int
    let bucketsPerDay: Int
    let cells: [[Double?]]

    /// Smallest non-nil bucket sum in the grid.
    let minSteps: Double
    /// Largest non-nil bucket sum in the grid.
    let maxSteps: Double

    /// True when every cell is nil.
    var isEmpty: Bool { minSteps > maxSteps }

    /// Returns the cell value or nil. Safe against out-of-range indices.
    func value(day: Int, bucket: Int) -> Double? {
        guard day >= 0, day < daysInMonth, bucket >= 0, bucket < bucketsPerDay else { return nil }
        return cells[day][bucket]
    }

    /// Daily total steps for a given day index (0-based) — sum across all
    /// buckets. Used by the activity overlay to show daily context next to
    /// the peak bucket value.
    func dailyTotal(day: Int) -> Int {
        guard day >= 0, day < daysInMonth else { return 0 }
        var total = 0.0
        for b in 0..<bucketsPerDay {
            if let v = cells[day][b] { total += v }
        }
        return Int(total.rounded())
    }
}

/// Builds `StepGrid`s from `StepSample` arrays. Pure functions — no HealthKit,
/// no UIKit, no globals — so the aggregation logic can be unit tested in
/// isolation with synthetic input.
enum StepAggregator {
    /// Bucket samples into a per-month grid. Multiple samples that land in
    /// the same bucket are SUMMED (natural aggregation for counts). Samples
    /// outside the anchor month are silently dropped. Matching `HeartRateAggregator`
    /// API so the two flows look the same from the outside.
    static func buildGrid(
        samples: [StepSample],
        monthAnchor: Date,
        bucketsPerDay: Int = 48,
        calendar: Calendar = .current
    ) -> StepGrid {
        precondition(bucketsPerDay > 0 && 1440 % bucketsPerDay == 0,
                     "bucketsPerDay must evenly divide 1440 minutes (a day)")

        let comps = calendar.dateComponents([.year, .month], from: monthAnchor)
        guard let monthStart = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: monthStart) else {
            return StepGrid(monthStart: monthAnchor, daysInMonth: 0,
                            bucketsPerDay: bucketsPerDay, cells: [],
                            minSteps: .infinity, maxSteps: -.infinity)
        }
        let daysInMonth = range.count
        let minutesPerBucket = 1440 / bucketsPerDay

        var sums = Array(repeating: Array(repeating: 0.0, count: bucketsPerDay), count: daysInMonth)
        var counts = Array(repeating: Array(repeating: 0, count: bucketsPerDay), count: daysInMonth)

        for sample in samples {
            guard let dayDate = calendar.date(from: calendar.dateComponents([.year, .month, .day], from: sample.date)),
                  let dayDiff = calendar.dateComponents([.day], from: monthStart, to: dayDate).day,
                  dayDiff >= 0, dayDiff < daysInMonth else { continue }
            let sampleComps = calendar.dateComponents([.year, .month], from: sample.date)
            if sampleComps.year != comps.year || sampleComps.month != comps.month { continue }

            let hour = calendar.component(.hour, from: sample.date)
            let minute = calendar.component(.minute, from: sample.date)
            let minutesIntoDay = hour * 60 + minute
            let bucket = min(bucketsPerDay - 1, minutesIntoDay / minutesPerBucket)
            sums[dayDiff][bucket] += Double(sample.count)
            counts[dayDiff][bucket] += 1
        }

        var cells: [[Double?]] = Array(repeating: Array(repeating: nil, count: bucketsPerDay), count: daysInMonth)
        var minSteps = Double.infinity
        var maxSteps = -Double.infinity
        for d in 0..<daysInMonth {
            for b in 0..<bucketsPerDay where counts[d][b] > 0 {
                let sum = sums[d][b]
                cells[d][b] = sum
                if sum < minSteps { minSteps = sum }
                if sum > maxSteps { maxSteps = sum }
            }
        }

        return StepGrid(
            monthStart: monthStart,
            daysInMonth: daysInMonth,
            bucketsPerDay: bucketsPerDay,
            cells: cells,
            minSteps: minSteps,
            maxSteps: maxSteps
        )
    }
}

/// Per-month peak correlation for step counts. Mirrors
/// `ActivityCorrelator.dayActivities` but ranks by per-bucket step sum
/// instead of peak BPM.
enum StepActivityCorrelator {
    static func dayActivities(
        grid: StepGrid,
        workouts: [WorkoutSession],
        dailyTotals: [Date: Int]? = nil,
        calendar: Calendar = .current
    ) -> [DayActivity] {
        var result: [DayActivity] = []
        for d in 0..<grid.daysInMonth {
            var peak: Double = -1
            var peakBucket = -1
            for b in 0..<grid.bucketsPerDay {
                if let v = grid.cells[d][b], v > peak { peak = v; peakBucket = b }
            }
            guard peak > 0, peakBucket >= 0 else { continue }

            guard let dayDate = calendar.date(byAdding: .day, value: d, to: grid.monthStart) else { continue }
            let dayStart = calendar.startOfDay(for: dayDate)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayDate

            let minutesPerBucket = 1440 / max(1, grid.bucketsPerDay)
            let peakHour = (peakBucket * minutesPerBucket) / 60

            // Match against the workout whose midpoint sits closest to the
            // peak hour — same scoring as heart-rate correlation.
            var best: WorkoutSession?
            var bestScore = Double.infinity
            for w in workouts where w.start < dayEnd && w.end > dayStart {
                let mid = w.start.addingTimeInterval(w.end.timeIntervalSince(w.start) / 2)
                let midHour = Double(calendar.component(.hour, from: mid))
                let score = abs(midHour - Double(peakHour))
                if score < bestScore { bestScore = score; best = w }
            }

            // Use the caller-supplied daily total if available (authoritative
            // when we've separately fetched daily scalars); otherwise fall
            // back to summing the grid ourselves for self-consistency.
            let dailyTotal = dailyTotals?[dayStart] ?? grid.dailyTotal(day: d)

            result.append(DayActivity(
                date: dayDate,
                dayOfMonth: d + 1,
                peakValue: Int(peak.rounded()),
                peakHour: peakHour,
                workout: best,
                stepCount: dailyTotal,
                mode: .steps
            ))
        }
        return result
    }

    static func topPeaks(_ activities: [DayActivity], limit: Int = 3) -> [DayActivity] {
        Array(activities.sorted(by: { $0.peakValue > $1.peakValue }).prefix(limit))
    }
}
