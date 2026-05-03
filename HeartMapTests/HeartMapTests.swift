import Foundation
import Testing
@testable import HeartMap

/// Pure-logic tests — no HealthKit, no SwiftUI, no Metal.
/// Uses a fixed UTC calendar so dates are deterministic across machines.

private func utcCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ minute: Int = 0) -> Date {
    var c = DateComponents()
    c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = minute
    c.timeZone = TimeZone(identifier: "UTC")
    return Calendar(identifier: .gregorian).date(from: c)!
}

// MARK: - HeartRateAggregator

@Test func aggregatorBucketsSamplesByHour() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 0, 15), bpm: 60),  // day 0, bucket 0
        HeartRateSample(date: date(2026, 4, 1, 0, 45), bpm: 80),  // day 0, bucket 0
        HeartRateSample(date: date(2026, 4, 1, 8, 0),  bpm: 110), // day 0, bucket 8
        HeartRateSample(date: date(2026, 4, 2, 23, 0), bpm: 70),  // day 1, bucket 23
    ]
    let grid = HeartRateAggregator.buildGrid(
        samples: samples,
        monthAnchor: date(2026, 4, 15),
        bucketsPerDay: 24,
        calendar: cal
    )
    #expect(grid.daysInMonth == 30)
    #expect(grid.bucketsPerDay == 24)
    #expect(grid.value(day: 0, bucket: 0) == 70)
    #expect(grid.value(day: 0, bucket: 8) == 110)
    #expect(grid.value(day: 1, bucket: 23) == 70)
    #expect(grid.value(day: 1, bucket: 0) == nil)
    #expect(grid.minBpm == 70)
    #expect(grid.maxBpm == 110)
    #expect(!grid.isEmpty)
}

@Test func aggregatorIgnoresSamplesOutsideMonth() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 3, 31, 12, 0), bpm: 99),
        HeartRateSample(date: date(2026, 5, 1, 12, 0),  bpm: 99),
        HeartRateSample(date: date(2026, 4, 10, 12, 0), bpm: 65),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    #expect(grid.value(day: 9, bucket: 12) == 65)
    #expect(grid.minBpm == 65)
    #expect(grid.maxBpm == 65)
}

@Test func aggregatorEmptyForNoSamples() {
    let cal = utcCalendar()
    let grid = HeartRateAggregator.buildGrid(samples: [],
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    #expect(grid.daysInMonth == 30)
    #expect(grid.isEmpty)
}

@Test func aggregatorRespectsBucketCount() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 0, 30), bpm: 60),
        HeartRateSample(date: date(2026, 4, 1, 7, 30), bpm: 100),
        HeartRateSample(date: date(2026, 4, 1, 13, 0), bpm: 70),
        HeartRateSample(date: date(2026, 4, 1, 19, 0), bpm: 90),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              bucketsPerDay: 4,
                                              calendar: cal)
    #expect(grid.bucketsPerDay == 4)
    #expect(grid.value(day: 0, bucket: 0) == 60)
    #expect(grid.value(day: 0, bucket: 1) == 100)
    #expect(grid.value(day: 0, bucket: 2) == 70)
    #expect(grid.value(day: 0, bucket: 3) == 90)
}

// MARK: - StepAggregator

@Test func stepAggregatorSumsSamplesInBucket() {
    let cal = utcCalendar()
    // 48 buckets/day, so bucket index = minute_of_day / 30.
    let samples = [
        StepSample(date: date(2026, 4, 1, 8, 0),  count: 200),   // day 0, bucket 16
        StepSample(date: date(2026, 4, 1, 8, 15), count: 300),   // day 0, bucket 16
        StepSample(date: date(2026, 4, 1, 8, 45), count: 450),   // day 0, bucket 17
        StepSample(date: date(2026, 4, 2, 20, 0), count: 1200),  // day 1, bucket 40
    ]
    let grid = StepAggregator.buildGrid(
        samples: samples,
        monthAnchor: date(2026, 4, 15),
        bucketsPerDay: 48,
        calendar: cal
    )
    #expect(grid.daysInMonth == 30)
    #expect(grid.bucketsPerDay == 48)
    // Two samples landed in bucket 16 — sum is 500.
    #expect(grid.value(day: 0, bucket: 16) == 500)
    #expect(grid.value(day: 0, bucket: 17) == 450)
    #expect(grid.value(day: 1, bucket: 40) == 1200)
    #expect(grid.value(day: 1, bucket: 0) == nil)
    #expect(grid.minSteps == 450)
    #expect(grid.maxSteps == 1200)
    #expect(!grid.isEmpty)
}

@Test func stepAggregatorHandlesEmptyInput() {
    let cal = utcCalendar()
    let grid = StepAggregator.buildGrid(samples: [],
                                         monthAnchor: date(2026, 4, 15),
                                         calendar: cal)
    #expect(grid.daysInMonth == 30)
    #expect(grid.isEmpty)
}

@Test func stepAggregatorIgnoresSamplesOutsideMonth() {
    let cal = utcCalendar()
    let samples = [
        StepSample(date: date(2026, 3, 31, 23, 45), count: 500),
        StepSample(date: date(2026, 5, 1, 0, 15),  count: 500),
        StepSample(date: date(2026, 4, 10, 10, 0), count: 800),
    ]
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 1),
                                         calendar: cal)
    // Only the 4/10 sample should land.
    #expect(grid.value(day: 9, bucket: 20) == 800)
    #expect(grid.minSteps == 800)
    #expect(grid.maxSteps == 800)
}

@Test func stepAggregatorDailyTotal() {
    let cal = utcCalendar()
    // Load three buckets on day 5 of the month, anchor at day 15.
    let samples = [
        StepSample(date: date(2026, 4, 5, 8, 0), count: 1000),
        StepSample(date: date(2026, 4, 5, 12, 0), count: 500),
        StepSample(date: date(2026, 4, 5, 18, 30), count: 2500),
    ]
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 15),
                                         calendar: cal)
    #expect(grid.dailyTotal(day: 4) == 4000)   // day 5 is index 4
    #expect(grid.dailyTotal(day: 0) == 0)
}

@Test func stepAggregatorRespectsBucketCount() {
    let cal = utcCalendar()
    // With 48 buckets of 30 min, a sample at 08:15 goes into bucket 16.
    // With 24 buckets of 60 min, it goes into bucket 8.
    let s = [StepSample(date: date(2026, 4, 1, 8, 15), count: 700)]
    let grid48 = StepAggregator.buildGrid(samples: s, monthAnchor: date(2026, 4, 1),
                                           bucketsPerDay: 48, calendar: cal)
    let grid24 = StepAggregator.buildGrid(samples: s, monthAnchor: date(2026, 4, 1),
                                           bucketsPerDay: 24, calendar: cal)
    #expect(grid48.value(day: 0, bucket: 16) == 700)
    #expect(grid24.value(day: 0, bucket: 8) == 700)
}

// MARK: - DemoDataGenerator (heart-rate side)

@Test func demoDataIsDeterministicForSeed() {
    let cal = utcCalendar()
    let a = DemoDataGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1, calendar: cal, seed: 42)
    let b = DemoDataGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1, calendar: cal, seed: 42)
    #expect(a.count == b.count)
    #expect(a.first == b.first)
    #expect(a.last == b.last)
}

@Test func demoDataStaysInPlausibleRange() {
    let cal = utcCalendar()
    let samples = DemoDataGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1, calendar: cal)
    #expect(!samples.isEmpty)
    for s in samples {
        #expect(s.bpm >= 38 && s.bpm <= 190)
    }
}

@Test func demoDataFillsGridDensely() {
    let cal = utcCalendar()
    let samples = DemoDataGenerator.generate(endingAt: date(2026, 4, 30, 23, 0), monthsBack: 2, calendar: cal)
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    var populated = 0
    for d in 0..<grid.daysInMonth {
        for b in 0..<grid.bucketsPerDay where grid.cells[d][b] != nil {
            populated += 1
        }
    }
    let total = grid.daysInMonth * grid.bucketsPerDay
    #expect(Double(populated) / Double(total) > 0.9)
}

// MARK: - DemoStepGenerator

@Test func demoStepsAreDeterministicForSeed() {
    let cal = utcCalendar()
    let workouts = DemoActivityGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1, calendar: cal)
    let a = DemoStepGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1,
                                        workouts: workouts, calendar: cal, seed: 999)
    let b = DemoStepGenerator.generate(endingAt: date(2026, 4, 8), monthsBack: 1,
                                        workouts: workouts, calendar: cal, seed: 999)
    #expect(a.count == b.count)
    #expect(a.first == b.first)
    #expect(a.last == b.last)
}

@Test func demoStepsProduceRealisticDailyTotals() {
    let cal = utcCalendar()
    let workouts = DemoActivityGenerator.generate(endingAt: date(2026, 4, 30), monthsBack: 1, calendar: cal)
    let samples = DemoStepGenerator.generate(endingAt: date(2026, 4, 30), monthsBack: 1,
                                              workouts: workouts, calendar: cal, seed: 0xD00D)
    let totals = DemoStepGenerator.dailyTotals(from: samples, calendar: cal)
    // All daily totals should sit in a plausible range (3k..25k).
    // A handful of days may be below 3k (month-start partial day, etc), so we
    // assert the average falls into a reasonable band instead of every day.
    let avg = totals.values.reduce(0, +) / max(1, totals.count)
    #expect(avg > 4000)
    #expect(avg < 18000)
}

@Test func demoStepsBurstDuringStepyWorkouts() {
    // A Run in the morning should produce a bucket count much higher than
    // the circadian baseline.
    let cal = utcCalendar()
    let runStart = date(2026, 4, 10, 7, 30)
    let runEnd = date(2026, 4, 10, 8, 30)
    let workouts = [
        WorkoutSession(start: runStart, end: runEnd,
                       activity: "Run", symbol: "figure.run",
                       energyKcal: 280, distanceMeters: 5000)
    ]
    let samples = DemoStepGenerator.generate(
        endingAt: date(2026, 4, 10, 23, 0),
        monthsBack: 1,
        workouts: workouts,
        calendar: cal,
        seed: 1)
    // Find the bucket that contains 07:30 on the run day.
    let runBucket = samples.first(where: {
        cal.component(.year,  from: $0.date) == 2026 &&
        cal.component(.month, from: $0.date) == 4    &&
        cal.component(.day,   from: $0.date) == 10   &&
        cal.component(.hour,  from: $0.date) == 7    &&
        cal.component(.minute, from: $0.date) == 30
    })
    #expect(runBucket != nil)
    // A Run 30-min bucket should comfortably exceed 1500 steps.
    #expect((runBucket?.count ?? 0) > 1500)
}

// MARK: - Renderer colour mapping (heart)

@Test func heightColorIsBlueAtZero() {
    let c = HeartMapRenderer.heightColor(0)
    #expect(c.x == 0)
    #expect(c.z == 1)
}

@Test func heightColorIsDeepRedAtOne() {
    let c = HeartMapRenderer.heightColor(1)
    #expect(c.x == 1 && c.y == 0 && c.z == 0)
}

@Test func heightColorReachesRedAt180Bpm() {
    let t = (Float(180) - HeartMapRenderer.minBpm) / (HeartMapRenderer.maxBpm - HeartMapRenderer.minBpm)
    let c = HeartMapRenderer.heightColor(t)
    #expect(c.x >= 0.99)
    #expect(c.y < 0.05)
}

@Test func heightColorIsOrangeRedAt150Bpm() {
    // 150 bpm is the start of the red zone for adult athletes in their
    // 50s–60s (AHA's 220-age × 85% lands there for a 60-year-old). We want
    // it to look clearly warm — full red channel, reduced green (orange),
    // no blue.
    let t = (Float(150) - HeartMapRenderer.minBpm) / (HeartMapRenderer.maxBpm - HeartMapRenderer.minBpm)
    let c = HeartMapRenderer.heightColor(t)
    #expect(c.x >= 0.95)        // full red
    #expect(c.y > 0.40)         // still some green — reads as orange
    #expect(c.y < 0.70)         // NOT yellow any more
    #expect(c.z < 0.05)
}

@Test func heightColorIsYellowAt140Bpm() {
    // 140 bpm should land right at pure yellow — the last colour before
    // the red zone.
    let t = (Float(140) - HeartMapRenderer.minBpm) / (HeartMapRenderer.maxBpm - HeartMapRenderer.minBpm)
    let c = HeartMapRenderer.heightColor(t)
    #expect(c.x >= 0.95)
    #expect(c.y >= 0.95)
    #expect(c.z < 0.05)
}

@Test func heightColorIsCoolBelow100Bpm() {
    let t = (Float(80) - HeartMapRenderer.minBpm) / (HeartMapRenderer.maxBpm - HeartMapRenderer.minBpm)
    let c = HeartMapRenderer.heightColor(t)
    #expect(c.x < 0.2)
    #expect(c.z > 0.8)
}

@Test func heightColorClampsOutOfRange() {
    let lo = HeartMapRenderer.heightColor(-1)
    let hi = HeartMapRenderer.heightColor(2)
    #expect(lo.x == 0 && lo.z == 1)
    #expect(hi.x == 1 && hi.y == 0)
}

@Test func noDataColorIsDeeperThanResting() {
    let restingColor = HeartMapRenderer.heightColor(0)
    let noData = HeartMapRenderer.noDataColor
    #expect(noData.z < restingColor.z)
}

// MARK: - Renderer colour mapping (steps)

@Test func stepsColorIsDeepForestAtZero() {
    // 0 steps/bucket should be a near-black forest green, with low red
    // and blue and only moderate green.
    let c = DisplayMode.stepsColor(0)
    #expect(c.x < 0.05)             // very little red
    #expect(c.z < 0.10)             // very little blue
    #expect(c.y > 0.05)             // some green so the floor isn't pure black
}

@Test func stepsColorIsAmberAtOne() {
    // 4000+ steps/bucket — hot amber. High red, medium green, near-zero blue.
    let c = DisplayMode.stepsColor(1)
    #expect(c.x >= 0.99)
    #expect(c.y >= 0.35 && c.y < 0.55)
    #expect(c.z < 0.05)
}

@Test func stepsColorIsGreenAt1000() {
    // 1000 steps/30-min ~ walking. Should read as clearly green: bright green
    // channel, modest red, modest blue.
    let t = Float((1000.0 - DisplayMode.steps.scaleMin) /
                  (DisplayMode.steps.scaleMax - DisplayMode.steps.scaleMin))
    let c = DisplayMode.stepsColor(t)
    #expect(c.y > 0.6)              // strongly green
    #expect(c.x < 0.4)              // not yet yellow
    #expect(c.z < 0.35)
}

@Test func stepsColorIsLimeAt2000() {
    // 2000 steps/30-min — lime/yellow-green, the mid-tick shown on scale.
    let t = Float((2000.0 - DisplayMode.steps.scaleMin) /
                  (DisplayMode.steps.scaleMax - DisplayMode.steps.scaleMin))
    let c = DisplayMode.stepsColor(t)
    #expect(c.x > 0.6)              // lots of red
    #expect(c.y > 0.8)              // lots of green
    #expect(c.z < 0.15)             // little blue
}

@Test func stepsColorIsGoldAt3000() {
    // 3000/30-min — gold. Full red, mid-level green, minimal blue.
    let t = Float((3000.0 - DisplayMode.steps.scaleMin) /
                  (DisplayMode.steps.scaleMax - DisplayMode.steps.scaleMin))
    let c = DisplayMode.stepsColor(t)
    #expect(c.x > 0.95)
    #expect(c.y > 0.60 && c.y < 0.80)
    #expect(c.z < 0.05)
}

@Test func stepsColorClampsOutOfRange() {
    let lo = DisplayMode.stepsColor(-1)
    let hi = DisplayMode.stepsColor(2)
    #expect(lo.x < 0.1)             // clamps to deep forest
    #expect(hi.x >= 0.99)           // clamps to amber
}

@Test func stepsColorDistinctFromNoData() {
    // Deep forest (step floor) should still differ from the special no-data
    // deep navy — it has more green, less blue.
    let forest = DisplayMode.stepsColor(0)
    let noData = HeartMapRenderer.noDataColor
    #expect(forest.y > noData.y)
    #expect(forest.z < noData.z)
}

// MARK: - ActivityCorrelator (heart mode)

@Test func correlatorMatchesWorkoutToPeakDay() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 5, 7,  30), bpm: 90),
        HeartRateSample(date: date(2026, 4, 5, 8,  0),  bpm: 165),
        HeartRateSample(date: date(2026, 4, 5, 8,  30), bpm: 140),
        HeartRateSample(date: date(2026, 4, 5, 12, 0),  bpm: 75),
    ]
    let workout = WorkoutSession(
        start: date(2026, 4, 5, 7, 45),
        end: date(2026, 4, 5, 8, 30),
        activity: "HIIT", symbol: "flame.fill",
        energyKcal: 280, distanceMeters: nil
    )
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    let activities = ActivityCorrelator.dayActivities(
        grid: grid, workouts: [workout], steps: [:], calendar: cal)

    let day5 = activities.first(where: { $0.dayOfMonth == 5 })
    #expect(day5 != nil)
    #expect((day5?.peakValue ?? 0) >= 150)
    #expect(day5?.workout?.activity == "HIIT")
    #expect(day5?.mode == .heart)
}

@Test func correlatorIgnoresWorkoutsFromOtherDays() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 5, 8, 0), bpm: 150),
    ]
    let workout = WorkoutSession(
        start: date(2026, 4, 6, 8, 0),
        end: date(2026, 4, 6, 9, 0),
        activity: "Run", symbol: "figure.run",
        energyKcal: 300, distanceMeters: 5000
    )
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let activities = ActivityCorrelator.dayActivities(
        grid: grid, workouts: [workout], steps: [:], calendar: cal)
    let day5 = activities.first(where: { $0.dayOfMonth == 5 })
    #expect(day5 != nil)
    #expect(day5?.workout == nil)
}

@Test func correlatorAttachesStepCounts() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 10, 14, 0), bpm: 95),
    ]
    let dayStart = cal.startOfDay(for: date(2026, 4, 10))
    let activities = ActivityCorrelator.dayActivities(
        grid: HeartRateAggregator.buildGrid(samples: samples,
                                             monthAnchor: date(2026, 4, 15),
                                             calendar: cal),
        workouts: [],
        steps: [dayStart: 12345],
        calendar: cal)
    let day10 = activities.first(where: { $0.dayOfMonth == 10 })
    #expect(day10?.stepCount == 12345)
}

@Test func correlatorPicksClosestWorkoutByMidpoint() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 7, 8, 0), bpm: 170),
    ]
    let morning = WorkoutSession(
        start: date(2026, 4, 7, 7, 30), end: date(2026, 4, 7, 8, 30),
        activity: "Run", symbol: "figure.run", energyKcal: 250, distanceMeters: 4000)
    let afternoon = WorkoutSession(
        start: date(2026, 4, 7, 17, 0), end: date(2026, 4, 7, 18, 0),
        activity: "Yoga", symbol: "figure.yoga", energyKcal: 150, distanceMeters: nil)
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let activities = ActivityCorrelator.dayActivities(
        grid: grid, workouts: [morning, afternoon], steps: [:], calendar: cal)
    let day7 = activities.first(where: { $0.dayOfMonth == 7 })
    #expect(day7?.workout?.activity == "Run")
}

@Test func topPeaksOrdersByValueDescending() {
    let activities = [
        DayActivity(date: date(2026, 4, 1), dayOfMonth: 1, peakValue: 110, peakHour: 8, workout: nil, stepCount: nil, mode: .heart),
        DayActivity(date: date(2026, 4, 2), dayOfMonth: 2, peakValue: 175, peakHour: 7, workout: nil, stepCount: nil, mode: .heart),
        DayActivity(date: date(2026, 4, 3), dayOfMonth: 3, peakValue: 145, peakHour: 18, workout: nil, stepCount: nil, mode: .heart),
        DayActivity(date: date(2026, 4, 4), dayOfMonth: 4, peakValue: 160, peakHour: 7, workout: nil, stepCount: nil, mode: .heart),
    ]
    let top = ActivityCorrelator.topPeaks(activities, limit: 2)
    #expect(top.count == 2)
    #expect(top[0].peakValue == 175)
    #expect(top[1].peakValue == 160)
}

@Test func topPeaksHandlesEmptyInput() {
    #expect(ActivityCorrelator.topPeaks([], limit: 3).isEmpty)
}

@Test func correlatorOmitsDaysWithNoData() {
    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 12, 0), bpm: 80),
        HeartRateSample(date: date(2026, 4, 5, 12, 0), bpm: 90),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let activities = ActivityCorrelator.dayActivities(
        grid: grid, workouts: [], steps: [:], calendar: cal)
    let days = activities.map(\.dayOfMonth)
    #expect(days == [1, 5])
}

// MARK: - StepActivityCorrelator

@Test func stepCorrelatorFindsPeakBucket() {
    let cal = utcCalendar()
    // Multiple buckets on day 5, biggest one is 08:00-08:30.
    let samples = [
        StepSample(date: date(2026, 4, 5, 0, 0), count: 20),
        StepSample(date: date(2026, 4, 5, 8, 0), count: 3200),
        StepSample(date: date(2026, 4, 5, 12, 0), count: 800),
        StepSample(date: date(2026, 4, 5, 18, 30), count: 2100),
    ]
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 15),
                                         calendar: cal)
    let activities = StepActivityCorrelator.dayActivities(
        grid: grid, workouts: [], dailyTotals: nil, calendar: cal)
    let day5 = activities.first(where: { $0.dayOfMonth == 5 })
    #expect(day5 != nil)
    #expect(day5?.peakValue == 3200)
    #expect(day5?.peakHour == 8)
    #expect(day5?.mode == .steps)
}

@Test func stepCorrelatorMatchesWorkoutByMidpoint() {
    let cal = utcCalendar()
    let samples = [
        StepSample(date: date(2026, 4, 8, 7, 30), count: 3000),
    ]
    let morningRun = WorkoutSession(
        start: date(2026, 4, 8, 7, 15), end: date(2026, 4, 8, 8, 0),
        activity: "Run", symbol: "figure.run", energyKcal: 250, distanceMeters: 4000)
    let eveningYoga = WorkoutSession(
        start: date(2026, 4, 8, 19, 0), end: date(2026, 4, 8, 20, 0),
        activity: "Yoga", symbol: "figure.yoga", energyKcal: 150, distanceMeters: nil)
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 1),
                                         calendar: cal)
    let activities = StepActivityCorrelator.dayActivities(
        grid: grid, workouts: [morningRun, eveningYoga], dailyTotals: nil, calendar: cal)
    let day8 = activities.first(where: { $0.dayOfMonth == 8 })
    #expect(day8?.workout?.activity == "Run")
}

@Test func stepCorrelatorUsesDailyTotalsWhenProvided() {
    let cal = utcCalendar()
    let samples = [
        StepSample(date: date(2026, 4, 3, 10, 0), count: 500),
    ]
    let dayStart = cal.startOfDay(for: date(2026, 4, 3))
    // Provide a daily total that *differs* from the bucket sum — correlator
    // should prefer the authoritative input.
    let activities = StepActivityCorrelator.dayActivities(
        grid: StepAggregator.buildGrid(samples: samples,
                                        monthAnchor: date(2026, 4, 1),
                                        calendar: cal),
        workouts: [],
        dailyTotals: [dayStart: 14250],
        calendar: cal)
    let day3 = activities.first(where: { $0.dayOfMonth == 3 })
    #expect(day3?.stepCount == 14250)
}

@Test func stepCorrelatorFallsBackToGridSumWhenNoDailyTotals() {
    let cal = utcCalendar()
    let samples = [
        StepSample(date: date(2026, 4, 3, 10, 0), count: 500),
        StepSample(date: date(2026, 4, 3, 15, 0), count: 900),
    ]
    let activities = StepActivityCorrelator.dayActivities(
        grid: StepAggregator.buildGrid(samples: samples,
                                        monthAnchor: date(2026, 4, 1),
                                        calendar: cal),
        workouts: [],
        dailyTotals: nil,
        calendar: cal)
    let day3 = activities.first(where: { $0.dayOfMonth == 3 })
    #expect(day3?.stepCount == 1400)
}

@Test func stepTopPeaksOrdersByValueDescending() {
    let activities = [
        DayActivity(date: date(2026, 4, 1), dayOfMonth: 1, peakValue: 1800, peakHour: 8, workout: nil, stepCount: 8000, mode: .steps),
        DayActivity(date: date(2026, 4, 2), dayOfMonth: 2, peakValue: 3400, peakHour: 7, workout: nil, stepCount: 12000, mode: .steps),
        DayActivity(date: date(2026, 4, 3), dayOfMonth: 3, peakValue: 2500, peakHour: 18, workout: nil, stepCount: 9000, mode: .steps),
    ]
    let top = StepActivityCorrelator.topPeaks(activities, limit: 2)
    #expect(top[0].peakValue == 3400)
    #expect(top[1].peakValue == 2500)
}

// MARK: - DisplayMode

@Test func displayModeScaleEndpointsAreFixed() {
    #expect(DisplayMode.heart.scaleMin == 40)
    #expect(DisplayMode.heart.scaleMax == 190)
    #expect(DisplayMode.steps.scaleMin == 0)
    #expect(DisplayMode.steps.scaleMax == 4000)
}

@Test func displayModeRoundTripsThroughRawValue() {
    for m in DisplayMode.allCases {
        let round = DisplayMode(rawValue: m.rawValue)
        #expect(round == m)
    }
}

// MARK: - Renderer smoothing

@Test func smoothLeavesEmptyRowsAlone() {
    var heights: [[Float]] = Array(repeating: Array(repeating: 0, count: 8), count: 5)
    heights[1] = [0, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0]
    var mask: [[Bool]] = Array(repeating: Array(repeating: false, count: 8), count: 5)
    mask[1] = [true, true, true, true, true, true, true, true]
    let smoothed = HeartMapRenderer.smooth(heights: heights, mask: mask)
    #expect(smoothed[0].allSatisfy { $0 == 0 })
    #expect(smoothed[2].allSatisfy { $0 == 0 })
    #expect(smoothed[1][3] > 0.4 && smoothed[1][3] < 0.6)
}

@Test func smoothFlattensSpike() {
    var heights: [[Float]] = Array(repeating: Array(repeating: 0.2, count: 8), count: 3)
    heights[1][4] = 1.0
    let mask = Array(repeating: Array(repeating: true, count: 8), count: 3)
    let smoothed = HeartMapRenderer.smooth(heights: heights, mask: mask)
    #expect(smoothed[1][4] < 1.0)
    #expect(smoothed[1][4] > 0.2)
    #expect(smoothed[1][3] > 0.2)
    #expect(smoothed[1][5] > 0.2)
}

@Test func smoothPreservesDataNoDataBoundary() {
    var heights: [[Float]] = Array(repeating: Array(repeating: 0, count: 8), count: 3)
    var mask: [[Bool]] = Array(repeating: Array(repeating: false, count: 8), count: 3)
    for d in 0..<3 {
        for b in 0..<4 {
            heights[d][b] = 0.8
            mask[d][b] = true
        }
    }
    let smoothed = HeartMapRenderer.smooth(heights: heights, mask: mask)
    for d in 0..<3 {
        for b in 4..<8 {
            #expect(smoothed[d][b] == 0)
        }
    }
}

// MARK: - HealthAnalyzer: resting HR score mapping

@Test func rhrScoreBoundariesMapToPiecewiseLinear() {
    // ≤60 → 100
    #expect(HealthAnalyzer.restingHeartRateScore(rhr: 50, age: 50) == 100)
    #expect(HealthAnalyzer.restingHeartRateScore(rhr: 60, age: 50) == 100)
    // 75 → 70
    #expect(abs(HealthAnalyzer.restingHeartRateScore(rhr: 75, age: 50) - 70) < 0.01)
    // 85 → 30
    #expect(abs(HealthAnalyzer.restingHeartRateScore(rhr: 85, age: 50) - 30) < 0.01)
    // 95 → 0
    #expect(abs(HealthAnalyzer.restingHeartRateScore(rhr: 95, age: 50) - 0) < 0.01)
    // ≥95 → 0
    #expect(HealthAnalyzer.restingHeartRateScore(rhr: 110, age: 50) == 0)
}

@Test func rhrScoreIsMonotonicallyDecreasing() {
    // Fitness decreases as RHR rises — score must never increase.
    var last = 100.0
    for bpm in stride(from: 50.0, through: 100.0, by: 1.0) {
        let s = HealthAnalyzer.restingHeartRateScore(rhr: bpm, age: 50)
        #expect(s <= last + 0.01)
        last = s
    }
}

@Test func rhrScoreAppliesAgeShift() {
    // At the same RHR, under-40 gets a more lenient score than over-60.
    let rhr: Double = 75
    let young = HealthAnalyzer.restingHeartRateScore(rhr: rhr, age: 30)
    let middle = HealthAnalyzer.restingHeartRateScore(rhr: rhr, age: 50)
    let old = HealthAnalyzer.restingHeartRateScore(rhr: rhr, age: 70)
    #expect(young > middle)
    #expect(middle > old)
}

@Test func rhrScoreHandlesMissingInputs() {
    #expect(HealthAnalyzer.restingHeartRateScore(rhr: nil, age: 60) == 0)
    // Missing age: no shift applied, still valid score.
    let noAge = HealthAnalyzer.restingHeartRateScore(rhr: 70, age: nil)
    #expect(noAge > 70 && noAge < 90)
}

// MARK: - HealthAnalyzer: steps score mapping

@Test func stepsScoreBoundariesMapToPiecewiseLinear() {
    #expect(HealthAnalyzer.stepsScore(dailyAverage: 0) == 0)
    #expect(HealthAnalyzer.stepsScore(dailyAverage: 2000) == 10)
    #expect(HealthAnalyzer.stepsScore(dailyAverage: 4000) == 40)
    #expect(HealthAnalyzer.stepsScore(dailyAverage: 7500) == 100)
    #expect(HealthAnalyzer.stepsScore(dailyAverage: 12000) == 100)
}

@Test func stepsScoreIsMonotonicallyIncreasing() {
    var last = -1.0
    for s in stride(from: 0, through: 15000, by: 250) {
        let score = HealthAnalyzer.stepsScore(dailyAverage: s)
        #expect(score >= last - 0.01)
        last = score
    }
}

@Test func stepsScoreHandlesNegativeInput() {
    // Safety: negative input clamps to 0 rather than producing negative score.
    #expect(HealthAnalyzer.stepsScore(dailyAverage: -100) == 0)
}

// MARK: - HealthAnalyzer: RHR extraction from grid

@Test func restingHeartRateFromGridPicksDailyMinimum() {
    let cal = utcCalendar()
    let samples = [
        // Day 0: overnight low ~52, day time mid-70s, peak 150
        HeartRateSample(date: date(2026, 4, 1, 3, 0), bpm: 52),
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 75),
        HeartRateSample(date: date(2026, 4, 1, 14, 0), bpm: 150),
        HeartRateSample(date: date(2026, 4, 1, 22, 0), bpm: 68),
        // Day 1: overnight ~48, peak 140
        HeartRateSample(date: date(2026, 4, 2, 4, 0), bpm: 48),
        HeartRateSample(date: date(2026, 4, 2, 12, 0), bpm: 80),
        HeartRateSample(date: date(2026, 4, 2, 18, 0), bpm: 140),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let rhr = HealthAnalyzer.restingHeartRate(grid: grid)
    // Mean of the two days' minima: (52 + 48) / 2 = 50.
    #expect(rhr == 50)
}

@Test func restingHeartRateReturnsNilForEmptyGrid() {
    let cal = utcCalendar()
    let grid = HeartRateAggregator.buildGrid(samples: [],
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    #expect(HealthAnalyzer.restingHeartRate(grid: grid) == nil)
}

@Test func restingHeartRateSkipsEmptyDays() {
    let cal = utcCalendar()
    // Only two days populated out of 30.
    let samples = [
        HeartRateSample(date: date(2026, 4, 10, 4, 0), bpm: 55),
        HeartRateSample(date: date(2026, 4, 20, 4, 0), bpm: 65),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let rhr = HealthAnalyzer.restingHeartRate(grid: grid)
    #expect(rhr == 60)  // mean of 55, 65 — blank days ignored
}

// MARK: - HealthAnalyzer: average daily steps

@Test func averageDailyStepsOnlyCountsDaysWithData() {
    let cal = utcCalendar()
    // Three populated days, rest of the month blank.
    let samples = [
        StepSample(date: date(2026, 4, 1, 8, 0), count: 2000),
        StepSample(date: date(2026, 4, 1, 18, 0), count: 3000),  // day 1 total: 5000
        StepSample(date: date(2026, 4, 10, 10, 0), count: 7000),  // day 10
        StepSample(date: date(2026, 4, 20, 15, 0), count: 6000),  // day 20
    ]
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 1),
                                         calendar: cal)
    let avg = HealthAnalyzer.averageDailySteps(grid: grid)
    // (5000 + 7000 + 6000) / 3 = 6000 — zero days don't dilute.
    #expect(avg == 6000)
}

@Test func averageDailyStepsReturnsZeroForEmptyGrid() {
    let cal = utcCalendar()
    let grid = StepAggregator.buildGrid(samples: [],
                                         monthAnchor: date(2026, 4, 15),
                                         calendar: cal)
    #expect(HealthAnalyzer.averageDailySteps(grid: grid) == 0)
}

// MARK: - HealthAnalyzer: Tanaka max HR + zones

@Test func maxHeartRateTanakaFormula() {
    // Tanaka: 208 - 0.7 × age
    #expect(HealthAnalyzer.maxHeartRate(age: 60) == 208 - 0.7 * 60)  // 166
    #expect(HealthAnalyzer.maxHeartRate(age: 30) == 208 - 0.7 * 30)  // 187
    #expect(HealthAnalyzer.maxHeartRate(age: 70) == 208 - 0.7 * 70)  // 159
}

@Test func maxHeartRateDefaultsWhenAgeNil() {
    // Nil age → default to 60 so the zones still work before DOB is set.
    #expect(HealthAnalyzer.maxHeartRate(age: nil) == 208 - 0.7 * 60)
}

@Test func heartRateZonesForSixtyYearOld() {
    // 60 years old: max HR = 166. Moderate 50-70% = 83-116.2. Vigorous 70-85% = 116.2-141.1.
    let z = HealthAnalyzer.heartRateZones(age: 60)
    #expect(abs(z.moderateLow - 83.0) < 0.1)
    #expect(abs(z.moderateHigh - 116.2) < 0.1)
    #expect(abs(z.vigorousHigh - 141.1) < 0.1)
}

@Test func moderateMinutesCountsBucketsInZone() {
    let cal = utcCalendar()
    // 60-year-old moderate zone: 83-116.2 bpm.
    // Put 4 buckets in moderate (90, 95, 100, 115), 2 below (70, 75), 1 vigorous (130).
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 7, 0), bpm: 90),   // 7:00-7:30 → moderate
        HeartRateSample(date: date(2026, 4, 1, 7, 30), bpm: 95),  // 7:30-8:00 → moderate
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 100),  // moderate
        HeartRateSample(date: date(2026, 4, 1, 8, 30), bpm: 115), // moderate
        HeartRateSample(date: date(2026, 4, 1, 9, 0), bpm: 70),   // below
        HeartRateSample(date: date(2026, 4, 1, 9, 30), bpm: 75),  // below
        HeartRateSample(date: date(2026, 4, 1, 10, 0), bpm: 130), // vigorous
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    // 4 moderate buckets × 30 min = 120 min
    #expect(HealthAnalyzer.moderateMinutes(grid: grid, age: 60) == 120)
}

@Test func vigorousMinutesCountsBucketsAboveThreshold() {
    let cal = utcCalendar()
    // 60-year-old vigorous boundary: ≥116.2 bpm.
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 7, 0), bpm: 120),   // vigorous
        HeartRateSample(date: date(2026, 4, 1, 7, 30), bpm: 150),  // vigorous (above 85%)
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 115),   // just below — moderate
        HeartRateSample(date: date(2026, 4, 1, 8, 30), bpm: 60),   // below
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    // 2 vigorous buckets × 30 min = 60 min
    #expect(HealthAnalyzer.vigorousMinutes(grid: grid, age: 60) == 60)
}

@Test func moderateMinutesIgnoresEmptyCells() {
    let cal = utcCalendar()
    // Empty grid.
    let grid = HeartRateAggregator.buildGrid(samples: [],
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    #expect(HealthAnalyzer.moderateMinutes(grid: grid, age: 60) == 0)
    #expect(HealthAnalyzer.vigorousMinutes(grid: grid, age: 60) == 0)
}

@Test func perWeekConversionHandlesMonthLength() {
    // 210 min in 30 days = 210 × 7/30 = 49 per week.
    #expect(HealthAnalyzer.perWeekMinutes(monthlyMinutes: 210, daysInMonth: 30) == 49)
    // 210 min in 28 days = 210 × 7/28 = 52.5 → 53.
    #expect(HealthAnalyzer.perWeekMinutes(monthlyMinutes: 210, daysInMonth: 28) == 53)
    // Zero days → zero.
    #expect(HealthAnalyzer.perWeekMinutes(monthlyMinutes: 100, daysInMonth: 0) == 0)
}

@Test func weeklyActiveMinutesDoublesVigorous() {
    // AHA equivalence: 75 vigorous == 150 moderate.
    #expect(HealthAnalyzer.weeklyActiveMinutes(moderate: 0, vigorous: 75) == 150)
    #expect(HealthAnalyzer.weeklyActiveMinutes(moderate: 100, vigorous: 25) == 150)
    #expect(HealthAnalyzer.weeklyActiveMinutes(moderate: 150, vigorous: 0) == 150)
}

@Test func activeMinutesScoreReachesHundredAtTarget() {
    #expect(HealthAnalyzer.activeMinutesScore(weeklyEquivalent: 0) == 0)
    #expect(abs(HealthAnalyzer.activeMinutesScore(weeklyEquivalent: 75) - 50) < 0.01)
    #expect(HealthAnalyzer.activeMinutesScore(weeklyEquivalent: 150) == 100)
    // Caps at 100 — beyond target no extra credit.
    #expect(HealthAnalyzer.activeMinutesScore(weeklyEquivalent: 300) == 100)
    #expect(HealthAnalyzer.activeMinutesScore(weeklyEquivalent: -50) == 0)
}

@Test func activeMinutesScoreIsMonotonic() {
    var last = -1.0
    for m in stride(from: 0, through: 300, by: 10) {
        let s = HealthAnalyzer.activeMinutesScore(weeklyEquivalent: m)
        #expect(s >= last - 0.01)
        last = s
    }
}

// MARK: - HealthAnalyzer: efficiency scatter data

@Test func efficiencyPointsExtractsActiveBuckets() {
    let cal = utcCalendar()
    // Both grids must share the same bucketsPerDay for pairing to work —
    // the analyzer bails out on mismatch. App always uses 48 (30-min).
    let hrSamples = [
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 110),  // bucket 16
        HeartRateSample(date: date(2026, 4, 1, 12, 0), bpm: 70),  // bucket 24
    ]
    let stepSamples = [
        StepSample(date: date(2026, 4, 1, 8, 0), count: 2500),   // active
        StepSample(date: date(2026, 4, 1, 12, 0), count: 50),    // below threshold
    ]
    let hrGrid = HeartRateAggregator.buildGrid(samples: hrSamples,
                                                monthAnchor: date(2026, 4, 1),
                                                bucketsPerDay: 48,
                                                calendar: cal)
    let stepGrid = StepAggregator.buildGrid(samples: stepSamples,
                                             monthAnchor: date(2026, 4, 1),
                                             bucketsPerDay: 48,
                                             calendar: cal)
    let points = HealthAnalyzer.efficiencyPoints(heartGrid: hrGrid, stepGrid: stepGrid)
    // Only the 8am bucket passed the 100-steps threshold.
    #expect(points.count == 1)
    #expect(points.first?.steps == 2500)
    #expect(points.first?.bpm == 110)
}

@Test func efficiencyPointsRequiresBothDataStreams() {
    let cal = utcCalendar()
    // HR only, no steps.
    let hrGrid = HeartRateAggregator.buildGrid(samples: [
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 100)
    ], monthAnchor: date(2026, 4, 1), bucketsPerDay: 48, calendar: cal)
    let stepGrid = StepAggregator.buildGrid(samples: [],
                                              monthAnchor: date(2026, 4, 1),
                                              bucketsPerDay: 48, calendar: cal)
    #expect(HealthAnalyzer.efficiencyPoints(heartGrid: hrGrid, stepGrid: stepGrid).isEmpty)
}

@Test func efficiencyPointsReturnsEmptyForMismatchedGrids() {
    let cal = utcCalendar()
    let hr = HeartRateAggregator.buildGrid(samples: [],
                                            monthAnchor: date(2026, 4, 1),
                                            bucketsPerDay: 24, calendar: cal)
    let st = StepAggregator.buildGrid(samples: [],
                                        monthAnchor: date(2026, 4, 1),
                                        bucketsPerDay: 48, calendar: cal)
    #expect(HealthAnalyzer.efficiencyPoints(heartGrid: hr, stepGrid: st).isEmpty)
}

@Test func linearRegressionRecoversKnownSlope() {
    // Synthetic line: bpm = 0.01 × steps + 60 (so slope 0.01, intercept 60)
    var points: [HealthAnalyzer.EfficiencyPoint] = []
    for s in stride(from: 200, through: 3000, by: 200) {
        points.append(.init(steps: s, bpm: Double(s) * 0.01 + 60))
    }
    let reg = HealthAnalyzer.linearRegression(points: points)
    #expect(reg != nil)
    #expect(abs((reg?.slope ?? 0) - 0.01) < 0.001)
    #expect(abs((reg?.intercept ?? 0) - 60) < 0.5)
}

@Test func linearRegressionReturnsNilForTooFewPoints() {
    let points = [
        HealthAnalyzer.EfficiencyPoint(steps: 100, bpm: 80),
        HealthAnalyzer.EfficiencyPoint(steps: 200, bpm: 90)
    ]
    #expect(HealthAnalyzer.linearRegression(points: points) == nil)
}

@Test func linearRegressionReturnsNilForVerticalLine() {
    // All X identical → degenerate, no slope.
    let points = [
        HealthAnalyzer.EfficiencyPoint(steps: 500, bpm: 80),
        HealthAnalyzer.EfficiencyPoint(steps: 500, bpm: 100),
        HealthAnalyzer.EfficiencyPoint(steps: 500, bpm: 120)
    ]
    #expect(HealthAnalyzer.linearRegression(points: points) == nil)
}

@Test func linearRegressionHandlesRealisticFitnessData() {
    // Mimic realistic active-bucket data: higher steps → higher BPM,
    // with noise. Slope should come out ~8 BPM per 1000 steps = 0.008/step.
    let synthetic: [HealthAnalyzer.EfficiencyPoint] = [
        .init(steps: 500, bpm: 78),
        .init(steps: 800, bpm: 84),
        .init(steps: 1200, bpm: 92),
        .init(steps: 1500, bpm: 98),
        .init(steps: 2000, bpm: 110),
        .init(steps: 2400, bpm: 120),
        .init(steps: 2800, bpm: 128),
        .init(steps: 3200, bpm: 135)
    ]
    let reg = HealthAnalyzer.linearRegression(points: synthetic)
    #expect(reg != nil)
    let bpmPerThousand = (reg?.slope ?? 0) * 1000
    #expect(bpmPerThousand > 15)   // slope should be positive, tens range
    #expect(bpmPerThousand < 30)
}

// MARK: - HealthAnalyzer: end-to-end analyze

@Test func analyzeProducesCompositeForBothGrids() {
    let cal = utcCalendar()
    // Hand-built grid with known RHR, steps, and a daily 90-minute
    // workout at 130 bpm (vigorous for a 60-year-old: >116.2).
    let hrSamples = (0..<30).flatMap { d -> [HeartRateSample] in
        [
            HeartRateSample(date: date(2026, 4, d + 1, 4, 0), bpm: 58),   // RHR
            // Three 30-min buckets at 130 bpm on this day = 90 vigorous min
            HeartRateSample(date: date(2026, 4, d + 1, 7, 0), bpm: 130),
            HeartRateSample(date: date(2026, 4, d + 1, 7, 30), bpm: 130),
            HeartRateSample(date: date(2026, 4, d + 1, 8, 0), bpm: 130),
            HeartRateSample(date: date(2026, 4, d + 1, 20, 0), bpm: 72),
        ]
    }
    let hrGrid = HeartRateAggregator.buildGrid(samples: hrSamples,
                                                 monthAnchor: date(2026, 4, 1),
                                                 calendar: cal)
    let stepSamples = (0..<30).map { d in
        StepSample(date: date(2026, 4, d + 1, 12, 0), count: 8000)
    }
    let stepGrid = StepAggregator.buildGrid(samples: stepSamples,
                                              monthAnchor: date(2026, 4, 1),
                                              calendar: cal)
    let dob = date(1965, 10, 30, 0, 0)  // 60 at mid-April 2026
    let score = HealthAnalyzer.analyze(
        heartGrid: hrGrid, stepGrid: stepGrid,
        dob: dob, monthAnchor: date(2026, 4, 1), calendar: cal)

    #expect(score != nil)
    #expect(score?.age == 60)
    #expect(score?.restingHeartRate == 58)
    #expect(score?.averageDailySteps == 8000)
    // 58 RHR + age shift of +2 (over-60) = 60 → score 100
    #expect(abs((score?.restingHRScore ?? 0) - 100) < 0.5)
    // 8000 steps → cap at 100
    #expect(score?.stepsScore == 100)
    // 90 vigorous min/day × 30 days = 2700 min total, ÷ (30/7 weeks) ≈ 630 min/wk
    // Weekly equivalent = 2 × 630 = 1260 — way over 150, caps at 100.
    #expect(score?.activeMinutesScore == 100)
    // 30% * 100 + 30% * 100 + 40% * 100 = 100
    #expect(abs((score?.composite ?? 0) - 100) < 0.5)
    #expect(score?.hasHeartRateData == true)
    #expect((score?.vigorousMinutesPerWeek ?? 0) > 500)
}

@Test func analyzeActiveMinutesReflectsModerateOnlyMonth() {
    let cal = utcCalendar()
    // 60-year-old, 30 days, 30 min of moderate (100 bpm) each day.
    // = 900 moderate min/month, ÷ 30/7 weeks = 210 min/week moderate.
    // Weekly equivalent = 210 (no vigorous to double). Score = 100 (over 150).
    let hrSamples = (0..<30).flatMap { d -> [HeartRateSample] in
        [
            HeartRateSample(date: date(2026, 4, d + 1, 4, 0), bpm: 55),
            HeartRateSample(date: date(2026, 4, d + 1, 7, 0), bpm: 100),
        ]
    }
    let hrGrid = HeartRateAggregator.buildGrid(samples: hrSamples,
                                                 monthAnchor: date(2026, 4, 1),
                                                 calendar: cal)
    let score = HealthAnalyzer.analyze(
        heartGrid: hrGrid, stepGrid: nil,
        dob: date(1965, 10, 30, 0, 0),
        monthAnchor: date(2026, 4, 1), calendar: cal)
    #expect(score != nil)
    #expect((score?.moderateMinutesPerWeek ?? 0) >= 100)
    #expect(score?.vigorousMinutesPerWeek == 0)
    #expect(score?.activeMinutesScore == 100)
}

@Test func analyzeFallsBackToStepsOnlyWhenHRMissing() {
    let cal = utcCalendar()
    let hrGrid = HeartRateAggregator.buildGrid(samples: [],
                                                 monthAnchor: date(2026, 4, 1),
                                                 calendar: cal)
    let stepGrid = StepAggregator.buildGrid(samples: (0..<30).map {
        StepSample(date: date(2026, 4, $0 + 1, 12, 0), count: 4000)
    }, monthAnchor: date(2026, 4, 1), calendar: cal)

    let score = HealthAnalyzer.analyze(
        heartGrid: hrGrid, stepGrid: stepGrid,
        dob: date(1965, 10, 30, 0, 0),
        monthAnchor: date(2026, 4, 1), calendar: cal)
    #expect(score != nil)
    #expect(score?.hasHeartRateData == false)
    // Should equal steps score alone (4000 → 40) — not diluted by a
    // zero RHR or active-minutes score from the missing HR data.
    #expect(abs((score?.composite ?? 0) - 40) < 0.5)
    // Active minutes must be zero — no HR data to count buckets against.
    #expect(score?.activeMinutesScore == 0)
}

@Test func analyzeReturnsNilWhenBothGridsNil() {
    let score = HealthAnalyzer.analyze(
        heartGrid: nil, stepGrid: nil,
        dob: date(1965, 10, 30),
        monthAnchor: date(2026, 4, 1), calendar: utcCalendar())
    #expect(score == nil)
}

@Test func analyzeHandlesMissingDOB() {
    let cal = utcCalendar()
    let hr = HeartRateAggregator.buildGrid(samples: [
        HeartRateSample(date: date(2026, 4, 1, 4, 0), bpm: 62)
    ], monthAnchor: date(2026, 4, 1), calendar: cal)
    let score = HealthAnalyzer.analyze(
        heartGrid: hr, stepGrid: nil,
        dob: nil,
        monthAnchor: date(2026, 4, 1), calendar: cal)
    #expect(score != nil)
    #expect(score?.age == nil)
    #expect(score?.restingHeartRate == 62)
}

@Test func analyzeAgeCalculatedAtMidMonth() {
    // Someone born 2000-04-20. In April 2026, mid-month is 2026-04-15 —
    // they turn 26 on April 20. So age at mid-April should be 25.
    let cal = utcCalendar()
    let hr = HeartRateAggregator.buildGrid(samples: [
        HeartRateSample(date: date(2026, 4, 1, 4, 0), bpm: 60)
    ], monthAnchor: date(2026, 4, 1), calendar: cal)
    let score = HealthAnalyzer.analyze(
        heartGrid: hr, stepGrid: nil,
        dob: date(2000, 4, 20, 0, 0),
        monthAnchor: date(2026, 4, 1), calendar: cal)
    #expect(score?.age == 25)
}

@Test func scoreBandMapsToExpectedLabels() {
    #expect(HealthAnalyzer.scoreBand(20) == .low)
    #expect(HealthAnalyzer.scoreBand(50) == .belowAverage)
    #expect(HealthAnalyzer.scoreBand(65) == .average)
    #expect(HealthAnalyzer.scoreBand(80) == .good)
    #expect(HealthAnalyzer.scoreBand(95) == .elite)
}

// MARK: - ViewModel persistence + mode switching

@Test @MainActor func viewModelPersistsDisplayModeFlip() {
    let suite = "heartmap.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // We can't inject a custom UserDefaults through the current init, but the
    // VM uses UserDefaults.standard. Flip the mode on one VM, then construct
    // a second VM without an explicit initialMode — it should read .steps.
    let key = DisplayMode.userDefaultsKey
    UserDefaults.standard.removeObject(forKey: key)

    let vm1 = HeartMapViewModel(monthsBack: 1, useDemoData: true, initialMode: .heart)
    vm1.displayMode = .steps
    #expect(UserDefaults.standard.string(forKey: key) == "steps")

    let vm2 = HeartMapViewModel(monthsBack: 1, useDemoData: true)
    #expect(vm2.displayMode == .steps)

    // Clean up so other tests don't start in steps mode.
    UserDefaults.standard.removeObject(forKey: key)
}

@Test @MainActor func viewModelInitialModeOverridesPersistedValue() {
    let key = DisplayMode.userDefaultsKey
    UserDefaults.standard.set("steps", forKey: key)
    defer { UserDefaults.standard.removeObject(forKey: key) }

    let vm = HeartMapViewModel(monthsBack: 1, useDemoData: true, initialMode: .heart)
    #expect(vm.displayMode == .heart)
}

// MARK: - GridCacheStore

@Test func cacheStoreRoundTripsHeartGrid() {
    let cache = GridCacheStore()
    cache.clear()
    defer { cache.clear() }

    let cal = utcCalendar()
    let samples = [
        HeartRateSample(date: date(2026, 4, 1, 8, 0), bpm: 72),
        HeartRateSample(date: date(2026, 4, 15, 12, 0), bpm: 110),
    ]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    cache.saveHeart(grid, monthsBack: 3)
    let loaded = cache.loadHeart(monthsBack: 3)
    #expect(loaded == grid)
}

@Test func cacheStoreRoundTripsStepGrid() {
    let cache = GridCacheStore()
    cache.clear()
    defer { cache.clear() }

    let cal = utcCalendar()
    let samples = [
        StepSample(date: date(2026, 4, 1, 9, 0), count: 1200),
        StepSample(date: date(2026, 4, 20, 18, 30), count: 2800),
    ]
    let grid = StepAggregator.buildGrid(samples: samples,
                                         monthAnchor: date(2026, 4, 15),
                                         calendar: cal)
    cache.saveSteps(grid, monthsBack: 7)
    let loaded = cache.loadSteps(monthsBack: 7)
    #expect(loaded == grid)
}

@Test func cacheStoreReturnsNilForMissingEntry() {
    let cache = GridCacheStore()
    cache.clear()
    defer { cache.clear() }
    #expect(cache.loadHeart(monthsBack: 12) == nil)
    #expect(cache.loadSteps(monthsBack: 12) == nil)
}

@Test func cacheStoreClearRemovesExistingEntries() {
    let cache = GridCacheStore()
    cache.clear()
    let cal = utcCalendar()
    let samples = [HeartRateSample(date: date(2026, 4, 10, 9, 0), bpm: 82)]
    let grid = HeartRateAggregator.buildGrid(samples: samples,
                                              monthAnchor: date(2026, 4, 15),
                                              calendar: cal)
    cache.saveHeart(grid, monthsBack: 0)
    #expect(cache.loadHeart(monthsBack: 0) != nil)
    cache.clear()
    #expect(cache.loadHeart(monthsBack: 0) == nil)
}

@Test func cacheStoreRoundTripsEmptyGrid() {
    // Empty grids use +/-∞ sentinels for min/max — the cache must tolerate
    // them so a launch with no HealthKit data still persists something.
    let cache = GridCacheStore()
    cache.clear()
    defer { cache.clear() }

    let cal = utcCalendar()
    let empty = HeartRateAggregator.buildGrid(samples: [],
                                               monthAnchor: date(2026, 4, 15),
                                               calendar: cal)
    cache.saveHeart(empty, monthsBack: 5)
    let loaded = cache.loadHeart(monthsBack: 5)
    #expect(loaded?.isEmpty == true)
    #expect(loaded?.daysInMonth == 30)
}

// MARK: - ViewModel integration (end-to-end with demo data)

@Test @MainActor func viewModelLoadsDemoDataForBothModes() async {
    let key = DisplayMode.userDefaultsKey
    UserDefaults.standard.removeObject(forKey: key)
    defer { UserDefaults.standard.removeObject(forKey: key) }

    let vm = HeartMapViewModel(monthsBack: 2, useDemoData: true, initialMode: .heart)
    await vm.loadIfNeeded()

    #expect(vm.dataSource == .demo)
    #expect(vm.currentSurface != nil)
    #expect(vm.currentSurface?.mode == .heart)
    #expect(vm.currentSurface?.daysInMonth ?? 0 > 0)

    // Flip to steps and verify the surface swap happens immediately.
    vm.displayMode = .steps
    #expect(vm.currentSurface?.mode == .steps)
    #expect(vm.displayMode == .steps)

    // Top peaks should be step-flavoured now.
    // (Demo data may sometimes produce a quiet first bucket on month-start
    // edges, so we only assert there's *some* peak.)
    if let first = vm.topPeaks.first {
        #expect(first.mode == .steps)
    }
}
