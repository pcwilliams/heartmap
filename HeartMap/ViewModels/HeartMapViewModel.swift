import Foundation
import SwiftUI

/// Owns the raw HealthKit samples, the per-month grids for BOTH display modes
/// (heart rate and step count), and the currently selected month + mode.
/// Exposes a `currentSurface` package that the Metal view forwards to the
/// renderer, plus mode-appropriate range text and peak-activity lists for the
/// SwiftUI overlays.
///
/// Data acquisition strategy is three-phase for fast perceived performance:
///
///   1. **Cache seed** (synchronous, ~5 ms). Read every per-month grid from
///      the disk cache written by the previous session. If the current month
///      has a cached grid, publish it immediately — the user sees the
///      surface within the first frame on a warm launch.
///   2. **Current month refresh** (few hundred ms). Run a fresh HK query for
///      the current month only, build both grids, publish, and write back to
///      the cache.
///   3. **Older months** (background, ~1 s per month). Walk back through
///      months 1..23, fetching one month at a time in parallel between HR and
///      steps. Each month's result is published to the main actor and written
///      to the cache as soon as it lands — the progress gauge ticks up
///      continuously and the user can scroll into already-fetched older
///      months without waiting for the rest.
///
/// On a simulator or where HealthKit returns nothing for month 0, we fall
/// back to the demo generators so the UI is never empty.
@MainActor
final class HeartMapViewModel: ObservableObject {
    /// Total number of months the user can scroll through (back from today).
    let monthsBack: Int

    /// Current month index. 0 = current month, monthsBack-1 = oldest month.
    @Published var monthIndex: Int = 0

    /// True while phase 1 (cache seed) + phase 2 (current-month refresh) is
    /// still in progress. Older months loading in the background don't
    /// block this flag — they just tick the progress gauge.
    @Published private(set) var isLoading = true

    /// Source of the data currently displayed (drives the small badge in UI).
    @Published private(set) var dataSource: DataSource = .demo

    /// Which metric the surface is currently rendering. Changes here are
    /// immediately persisted to UserDefaults and force a re-derivation of
    /// `currentSurface` + `topPeaks` so the Metal view sees the new mode.
    @Published var displayMode: DisplayMode {
        didSet {
            guard displayMode != oldValue else { return }
            UserDefaults.standard.set(displayMode.rawValue, forKey: DisplayMode.userDefaultsKey)
            refreshDerivedForCurrentMonth()
        }
    }

    /// The rendering package for the currently selected (month, mode). Passed
    /// through to the renderer as-is — the renderer handles normalisation
    /// using the supplied scale endpoints and picks the ramp from `mode`.
    @Published private(set) var currentSurface: CurrentSurface?

    /// Top peak days for the current (month, mode). Drives the top-right
    /// activity overlay. Values are mode-specific (BPM peak in heart mode,
    /// 30-min step bucket peak in step mode).
    @Published private(set) var topPeaks: [DayActivity] = []

    /// Per-mode progress counters. Exposed via `monthsLoaded` for the active
    /// mode so the gauge tracks whichever surface the user is looking at.
    @Published private(set) var heartMonthsLoaded: Int = 0
    @Published private(set) var stepMonthsLoaded: Int = 0

    var monthsLoaded: Int {
        displayMode == .heart ? heartMonthsLoaded : stepMonthsLoaded
    }

    enum DataSource: String { case healthKit = "Apple Health", demo = "Demo Data" }

    /// Renderer-bound package. The view/renderer never peeks at the
    /// underlying HR or step grids — this is the full surface specification.
    struct CurrentSurface: Equatable {
        let cells: [[Double?]]
        let daysInMonth: Int
        let bucketsPerDay: Int
        let scaleMin: Double
        let scaleMax: Double
        let mode: DisplayMode
    }

    // MARK: - Caches (in-memory)

    private var heartGrids: [HeartRateGrid?] = []
    private var stepGrids: [StepGrid?] = []
    private var allWorkouts: [WorkoutSession] = []
    /// Daily step totals used by the activity overlay in both modes.
    /// Populated incrementally as monthly step fetches land.
    private var dailyStepTotals: [Date: Int] = [:]
    private let calendar: Calendar
    private let useDemoData: Bool
    private let cache = GridCacheStore()

    /// 48 buckets/day = 30-min slots. Matches HealthKit's step interval and
    /// aligns with Apple Watch's typical HR logging cadence.
    private let bucketsPerDay = 48

    init(monthsBack: Int = 12,
         useDemoData: Bool = false,
         calendar: Calendar = .current,
         initialMode: DisplayMode? = nil) {
        self.monthsBack = monthsBack
        self.useDemoData = useDemoData
        self.calendar = calendar
        let persisted = UserDefaults.standard
            .string(forKey: DisplayMode.userDefaultsKey)
            .flatMap(DisplayMode.init(rawValue:))
        self.displayMode = initialMode ?? persisted ?? .heart
    }

    /// Kick off the initial load. Safe to call multiple times — only the
    /// first call has any effect.
    func loadIfNeeded() async {
        guard isLoading else { return }
        await reload()
    }

    /// Force a refetch + re-aggregation. Runs through the three phases
    /// described on the class comment.
    func reload() async {
        isLoading = true

        // Reset in-memory caches; keep disk cache intact.
        heartGrids = Array(repeating: nil, count: monthsBack)
        stepGrids = Array(repeating: nil, count: monthsBack)
        heartMonthsLoaded = 0
        stepMonthsLoaded = 0

        if useDemoData {
            await runDemoLoad()
            return
        }

        // --- Phase 1: disk-cache seed (synchronous, fast) -------------------
        // Pull every per-month grid we previously persisted. If the current
        // month has cached data we publish it immediately — the user sees
        // something on screen before HealthKit has even been queried.
        seedFromDiskCache()
        refreshDerivedForCurrentMonth()
        if currentSurface != nil {
            // Warm launch — show the cached surface now, let phase 2 refresh
            // it in the background.
            isLoading = false
        }

        // --- Phase 2: workouts + current-month refresh ----------------------
        let end = Date()
        guard let rangeStart = calendar.date(byAdding: .month, value: -monthsBack, to: end) else {
            isLoading = false; return
        }

        // Workouts for the full range — small query, returns fast.
        allWorkouts = await HealthKitService.shared.fetchWorkouts(start: rangeStart, end: end)

        // Current month: fetch HR + steps in parallel. If both return empty,
        // fall back to demo (simulator / denied permission / fresh device).
        let initialIndex = monthIndex
        let (monthStart, monthEnd) = monthBounds(for: initialIndex)
        async let hrForCurrent = HealthKitService.shared.fetchSamples(start: monthStart, end: monthEnd)
        async let stepsForCurrent = HealthKitService.shared.fetchBucketedSteps(
            start: monthStart, end: monthEnd,
            bucketMinutes: 1440 / bucketsPerDay, calendar: calendar)
        let hrSamples = await hrForCurrent
        let stepSamples = await stepsForCurrent

        if hrSamples.isEmpty && stepSamples.isEmpty && heartGrids[initialIndex] == nil {
            // No real data and no cached data — go demo.
            await runDemoLoad()
            return
        }

        dataSource = .healthKit

        // Build + publish current month grids from the fresh fetch.
        await buildAndPublishCurrentMonth(
            index: initialIndex,
            heartSamples: hrSamples,
            stepSamples: stepSamples)

        isLoading = false

        // --- Phase 3: older months stream in ---------------------------------
        // Each month's HR and step fetches run in parallel. Months are
        // walked in order (1, 2, 3, ...) so the user scrolling back through
        // history tends to hit already-fetched data.
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            for i in 0..<self.monthsBack where i != initialIndex {
                await self.fetchAndPublishMonth(i)
            }
        }
    }

    // MARK: - Phase 1 helpers

    private func seedFromDiskCache() {
        for i in 0..<monthsBack {
            if let g = cache.loadHeart(monthsBack: i) {
                heartGrids[i] = g
                heartMonthsLoaded += 1
                // Seed daily step totals from the cache as well, if present.
                if let st = cache.loadSteps(monthsBack: i) {
                    stepGrids[i] = st
                    stepMonthsLoaded += 1
                    for d in 0..<st.daysInMonth {
                        guard let dayDate = calendar.date(byAdding: .day, value: d, to: st.monthStart) else { continue }
                        let dayStart = calendar.startOfDay(for: dayDate)
                        dailyStepTotals[dayStart] = st.dailyTotal(day: d)
                    }
                }
            }
        }
        dataSource = (heartMonthsLoaded > 0) ? .healthKit : .demo
    }

    // MARK: - Phase 2 / 3 helpers

    /// Inclusive start, exclusive end of the calendar month at `index`
    /// months back. Used to bound per-month HK queries.
    private func monthBounds(for index: Int) -> (Date, Date) {
        let now = Date()
        let anchor = calendar.date(byAdding: .month, value: -index, to: now) ?? now
        let comps = calendar.dateComponents([.year, .month], from: anchor)
        let monthStart = calendar.date(from: comps) ?? anchor
        let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? anchor
        // Clamp monthEnd to now so we don't ask HK for future samples on the
        // current month — safer and slightly quicker.
        return (monthStart, min(monthEnd, now))
    }

    private func buildAndPublishCurrentMonth(index: Int,
                                             heartSamples: [HeartRateSample],
                                             stepSamples: [StepSample]) async {
        let anchor = calendar.date(byAdding: .month, value: -index, to: Date()) ?? Date()
        let cal = calendar
        let bpd = bucketsPerDay

        // Build both grids off-main — each is a linear scan.
        let (hrGrid, stepGrid) = await Task.detached(priority: .userInitiated) {
            let h = HeartRateAggregator.buildGrid(
                samples: heartSamples, monthAnchor: anchor,
                bucketsPerDay: bpd, calendar: cal)
            let s = StepAggregator.buildGrid(
                samples: stepSamples, monthAnchor: anchor,
                bucketsPerDay: bpd, calendar: cal)
            return (h, s)
        }.value

        // In-memory update.
        let heartWasLoaded = heartGrids[index] != nil
        let stepWasLoaded = stepGrids[index] != nil
        heartGrids[index] = hrGrid
        stepGrids[index] = stepGrid
        if !heartWasLoaded { heartMonthsLoaded += 1 }
        if !stepWasLoaded { stepMonthsLoaded += 1 }

        // Accumulate daily step totals for the activity overlay.
        absorbDailyTotals(from: stepGrid)

        // Persist.
        cache.saveHeart(hrGrid, monthsBack: index)
        cache.saveSteps(stepGrid, monthsBack: index)

        refreshDerivedForCurrentMonth()
    }

    private func fetchAndPublishMonth(_ index: Int) async {
        let (monthStart, monthEnd) = monthBounds(for: index)
        async let hr = HealthKitService.shared.fetchSamples(start: monthStart, end: monthEnd)
        async let steps = HealthKitService.shared.fetchBucketedSteps(
            start: monthStart, end: monthEnd,
            bucketMinutes: 1440 / bucketsPerDay, calendar: calendar)
        let hrSamples = await hr
        let stepSamples = await steps
        await publishFetched(index: index,
                              heartSamples: hrSamples,
                              stepSamples: stepSamples)
    }

    private func publishFetched(index: Int,
                                 heartSamples: [HeartRateSample],
                                 stepSamples: [StepSample]) async {
        let anchor = calendar.date(byAdding: .month, value: -index, to: Date()) ?? Date()
        let cal = calendar
        let bpd = bucketsPerDay

        let (hrGrid, stepGrid) = await Task.detached(priority: .utility) {
            let h = HeartRateAggregator.buildGrid(
                samples: heartSamples, monthAnchor: anchor,
                bucketsPerDay: bpd, calendar: cal)
            let s = StepAggregator.buildGrid(
                samples: stepSamples, monthAnchor: anchor,
                bucketsPerDay: bpd, calendar: cal)
            return (h, s)
        }.value

        let heartWasLoaded = heartGrids[index] != nil
        let stepWasLoaded = stepGrids[index] != nil
        heartGrids[index] = hrGrid
        stepGrids[index] = stepGrid
        if !heartWasLoaded { heartMonthsLoaded += 1 }
        if !stepWasLoaded { stepMonthsLoaded += 1 }

        absorbDailyTotals(from: stepGrid)

        cache.saveHeart(hrGrid, monthsBack: index)
        cache.saveSteps(stepGrid, monthsBack: index)

        if index == monthIndex {
            refreshDerivedForCurrentMonth()
        }
    }

    private func absorbDailyTotals(from grid: StepGrid) {
        for d in 0..<grid.daysInMonth {
            guard let dayDate = calendar.date(byAdding: .day, value: d, to: grid.monthStart) else { continue }
            let dayStart = calendar.startOfDay(for: dayDate)
            dailyStepTotals[dayStart] = grid.dailyTotal(day: d)
        }
    }

    // MARK: - Demo path

    /// Synthetic data path — used in the simulator, when permission is
    /// denied, or when HK returns empty even after a full fetch.
    private func runDemoLoad() async {
        dataSource = .demo

        let mb = monthsBack
        let cal = calendar
        let bpd = bucketsPerDay

        let (samples, workouts, stepSamples) = await Task.detached(priority: .userInitiated) {
            let s = DemoDataGenerator.generate(monthsBack: mb, calendar: cal)
            let w = DemoActivityGenerator.generate(monthsBack: mb, calendar: cal)
            let st = DemoStepGenerator.generate(monthsBack: mb, workouts: w, calendar: cal)
            return (s, w, st)
        }.value
        allWorkouts = workouts
        dailyStepTotals = DemoStepGenerator.dailyTotals(from: stepSamples, calendar: cal)

        // Reset + build every month from the synthetic data. Fast enough to
        // do in one shot — demo data is deterministic and small.
        heartGrids = Array(repeating: nil, count: monthsBack)
        stepGrids = Array(repeating: nil, count: monthsBack)
        heartMonthsLoaded = 0
        stepMonthsLoaded = 0

        let initialIndex = monthIndex
        let firstAnchor = cal.date(byAdding: .month, value: -initialIndex, to: Date()) ?? Date()
        let firstHeart = await Task.detached(priority: .userInitiated) {
            HeartRateAggregator.buildGrid(samples: samples, monthAnchor: firstAnchor,
                                           bucketsPerDay: bpd, calendar: cal)
        }.value
        let firstStep = await Task.detached(priority: .userInitiated) {
            StepAggregator.buildGrid(samples: stepSamples, monthAnchor: firstAnchor,
                                      bucketsPerDay: bpd, calendar: cal)
        }.value
        heartGrids[initialIndex] = firstHeart
        stepGrids[initialIndex] = firstStep
        heartMonthsLoaded = 1
        stepMonthsLoaded = 1
        refreshDerivedForCurrentMonth()
        isLoading = false

        Task.detached(priority: .utility) { [weak self, samples, stepSamples] in
            guard let self else { return }
            let count = self.monthsBack
            for i in 0..<count where i != initialIndex {
                let anchor = cal.date(byAdding: .month, value: -i, to: Date()) ?? Date()
                let h = HeartRateAggregator.buildGrid(
                    samples: samples, monthAnchor: anchor,
                    bucketsPerDay: bpd, calendar: cal)
                let s = StepAggregator.buildGrid(
                    samples: stepSamples, monthAnchor: anchor,
                    bucketsPerDay: bpd, calendar: cal)
                await self.publishDemoMonth(index: i, heart: h, steps: s)
            }
        }
    }

    private func publishDemoMonth(index: Int, heart: HeartRateGrid, steps: StepGrid) {
        guard index >= 0, index < heartGrids.count else { return }
        let heartWasLoaded = heartGrids[index] != nil
        let stepWasLoaded = stepGrids[index] != nil
        heartGrids[index] = heart
        stepGrids[index] = steps
        if !heartWasLoaded { heartMonthsLoaded += 1 }
        if !stepWasLoaded { stepMonthsLoaded += 1 }
        if index == monthIndex {
            refreshDerivedForCurrentMonth()
        }
    }

    // MARK: - Month navigation

    func setMonthIndex(_ index: Int) {
        let clamped = max(0, min(monthsBack - 1, index))
        guard clamped != monthIndex else { return }
        monthIndex = clamped
        refreshDerivedForCurrentMonth()
    }

    /// Recompute `currentSurface` and `topPeaks` for the current (month, mode).
    private func refreshDerivedForCurrentMonth() {
        let idx = monthIndex
        switch displayMode {
        case .heart:
            if let g = heartGrids[safe: idx] ?? nil, !g.isEmpty {
                currentSurface = CurrentSurface(
                    cells: g.cells,
                    daysInMonth: g.daysInMonth,
                    bucketsPerDay: g.bucketsPerDay,
                    scaleMin: DisplayMode.heart.scaleMin,
                    scaleMax: DisplayMode.heart.scaleMax,
                    mode: .heart)
                topPeaks = ActivityCorrelator.topPeaks(
                    ActivityCorrelator.dayActivities(grid: g,
                                                      workouts: allWorkouts,
                                                      steps: dailyStepTotals,
                                                      calendar: calendar))
            } else {
                currentSurface = nil
                topPeaks = []
            }
        case .steps:
            if let g = stepGrids[safe: idx] ?? nil, !g.isEmpty {
                currentSurface = CurrentSurface(
                    cells: g.cells,
                    daysInMonth: g.daysInMonth,
                    bucketsPerDay: g.bucketsPerDay,
                    scaleMin: DisplayMode.steps.scaleMin,
                    scaleMax: DisplayMode.steps.scaleMax,
                    mode: .steps)
                topPeaks = StepActivityCorrelator.topPeaks(
                    StepActivityCorrelator.dayActivities(grid: g,
                                                          workouts: allWorkouts,
                                                          dailyTotals: dailyStepTotals,
                                                          calendar: calendar))
            } else {
                currentSurface = nil
                topPeaks = []
            }
        }
    }

    // MARK: - Convenience accessors used by the views

    var daysInCurrentMonth: Int { currentSurface?.daysInMonth ?? 0 }

    var currentMonthAnchor: Date {
        calendar.date(byAdding: .month, value: -monthIndex, to: Date()) ?? Date()
    }

    /// Three-letter month abbreviation + year (e.g. "Dec 2025"). Using the
    /// abbreviation rather than the full name keeps the header title a
    /// consistent width across months — no shrink-to-fit, no adjacent
    /// controls sliding around when the user scrolls from "May" to
    /// "December".
    var currentMonthTitle: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yyyy"
        return formatter.string(from: currentMonthAnchor)
    }

    var currentRangeText: String {
        switch displayMode {
        case .heart:
            guard let g = heartGrids[safe: monthIndex] ?? nil, !g.isEmpty else { return "—" }
            return "\(Int(g.minBpm.rounded())) – \(Int(g.maxBpm.rounded())) bpm"
        case .steps:
            guard let g = stepGrids[safe: monthIndex] ?? nil, !g.isEmpty else { return "—" }
            return "\(Int(g.minSteps.rounded())) – \(Int(g.maxSteps.rounded())) / 30m"
        }
    }

    var currentRange: (min: Int, max: Int) {
        switch displayMode {
        case .heart:
            guard let g = heartGrids[safe: monthIndex] ?? nil, !g.isEmpty else { return (50, 120) }
            return (Int(g.minBpm.rounded()), Int(g.maxBpm.rounded()))
        case .steps:
            guard let g = stepGrids[safe: monthIndex] ?? nil, !g.isEmpty else { return (0, 3000) }
            return (Int(g.minSteps.rounded()), Int(g.maxSteps.rounded()))
        }
    }

    // MARK: - Export helpers (used by CLI scripts via -export)

    func heartGrid(at index: Int) -> HeartRateGrid? { heartGrids[safe: index] ?? nil }
    func stepGrid(at index: Int) -> StepGrid? { stepGrids[safe: index] ?? nil }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
