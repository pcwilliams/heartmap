import Foundation
import HealthKit

/// Thin async wrapper around HealthKit's heart-rate query.
///
/// Pure I/O — no aggregation, no smoothing — so the rest of the app deals only
/// with `[HeartRateSample]`. The aggregation logic lives in `HeartRateAggregator`
/// and is unit tested without HealthKit.
///
/// Authorization is requested lazily on the first fetch. If the user denies
/// access (or runs in the simulator with no data) the service simply returns an
/// empty array, and the view model falls back to demo data.
actor HealthKitService {
    static let shared = HealthKitService()

    private let store = HKHealthStore()
    private var didRequestAuth = false

    private var heartRateType: HKQuantityType {
        HKQuantityType.quantityType(forIdentifier: .heartRate)!
    }

    private var stepCountType: HKQuantityType {
        HKQuantityType.quantityType(forIdentifier: .stepCount)!
    }

    private var readTypes: Set<HKObjectType> {
        [heartRateType, stepCountType, HKObjectType.workoutType()]
    }

    /// True only on devices that actually expose HealthKit data. The simulator
    /// reports `true` but contains no samples — handle that by checking the
    /// returned array.
    nonisolated var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    /// Ask the user to grant read access to heart rate, step count, and
    /// workouts in a single combined prompt. Idempotent — only triggers the
    /// system dialog the first time per launch.
    func requestAuthorization() async throws {
        guard isAvailable, !didRequestAuth else { return }
        didRequestAuth = true
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    /// Fetch all heart-rate samples between `start` and `end`. Returns an
    /// empty array on error or when no readings are present.
    func fetchSamples(start: Date, end: Date) async -> [HeartRateSample] {
        guard isAvailable else { return [] }
        try? await requestAuthorization()

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let unit = HKUnit.count().unitDivided(by: .minute())

        return await withCheckedContinuation { continuation in
            let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: heartRateType,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, results, _ in
                let samples: [HeartRateSample] = (results as? [HKQuantitySample])?.map { sample in
                    HeartRateSample(
                        date: sample.startDate,
                        bpm: sample.quantity.doubleValue(for: unit)
                    )
                } ?? []
                continuation.resume(returning: samples)
            }
            store.execute(query)
        }
    }

    /// Fetch all workout sessions in the date window. Used by the explanatory
    /// overlay to label heart-rate peaks with the activity that produced them.
    func fetchWorkouts(start: Date, end: Date) async -> [WorkoutSession] {
        guard isAvailable else { return [] }
        try? await requestAuthorization()

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, results, _ in
                let workouts: [WorkoutSession] = (results as? [HKWorkout])?.map { w in
                    let energy = w.totalEnergyBurned?.doubleValue(for: .kilocalorie())
                    let dist = w.totalDistance?.doubleValue(for: .meter())
                    return WorkoutSession(
                        start: w.startDate,
                        end: w.endDate,
                        activity: Self.label(for: w.workoutActivityType),
                        symbol: Self.symbol(for: w.workoutActivityType),
                        energyKcal: energy,
                        distanceMeters: dist
                    )
                } ?? []
                continuation.resume(returning: workouts)
            }
            store.execute(query)
        }
    }

    /// Fetch step-count totals bucketed by day. Returns a `[Date: Int]` keyed
    /// by start-of-day in the supplied calendar.
    ///
    /// Still used by the heart-rate view so the activity overlay can show
    /// daily context next to a BPM peak without paying for the full bucketed
    /// query when the user hasn't switched to step mode.
    func fetchDailySteps(start: Date, end: Date, calendar: Calendar = .current) async -> [Date: Int] {
        guard isAvailable else { return [:] }
        try? await requestAuthorization()

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        var interval = DateComponents()
        interval.day = 1
        let anchor = calendar.startOfDay(for: start)

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: stepCountType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchor,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, results, _ in
                var out: [Date: Int] = [:]
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let sum = stats.sumQuantity()?.doubleValue(for: HKUnit.count()) {
                        out[calendar.startOfDay(for: stats.startDate)] = Int(sum)
                    }
                }
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }

    /// Fetch step counts bucketed at `bucketMinutes` granularity (default
    /// 30 min — matching the surface grid). Returns one `StepSample` per
    /// non-empty bucket, with `date` set to the bucket's start time and
    /// `count` the sum of steps in that bucket.
    ///
    /// Uses `HKStatisticsCollectionQuery` with `.cumulativeSum` — the same
    /// mechanism as `fetchDailySteps`, just with a finer interval. HealthKit
    /// does the bucket aggregation itself so this returns trimmed, pre-summed
    /// data rather than millions of individual pedometer samples.
    func fetchBucketedSteps(
        start: Date,
        end: Date,
        bucketMinutes: Int = 30,
        calendar: Calendar = .current
    ) async -> [StepSample] {
        guard isAvailable else { return [] }
        try? await requestAuthorization()

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        var interval = DateComponents()
        interval.minute = bucketMinutes
        // Align buckets to the start-of-day of `start` so wall-clock times
        // line up with the surface grid (00:00, 00:30, 01:00, ...).
        let anchor = calendar.startOfDay(for: start)

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(
                quantityType: stepCountType,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum,
                anchorDate: anchor,
                intervalComponents: interval
            )
            query.initialResultsHandler = { _, results, _ in
                var out: [StepSample] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    if let sum = stats.sumQuantity()?.doubleValue(for: HKUnit.count()), sum > 0 {
                        out.append(StepSample(date: stats.startDate, count: Int(sum)))
                    }
                }
                continuation.resume(returning: out)
            }
            store.execute(query)
        }
    }

    // MARK: - Activity type → label / symbol

    nonisolated static func label(for type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "Run"
        case .walking: return "Walk"
        case .cycling: return "Cycle"
        case .swimming: return "Swim"
        case .hiking: return "Hike"
        case .yoga: return "Yoga"
        case .functionalStrengthTraining, .traditionalStrengthTraining: return "Strength"
        case .highIntensityIntervalTraining: return "HIIT"
        case .rowing: return "Row"
        case .elliptical: return "Elliptical"
        case .stairs, .stairClimbing: return "Stairs"
        case .dance: return "Dance"
        case .tennis: return "Tennis"
        case .soccer: return "Football"
        case .basketball: return "Basketball"
        case .mixedCardio: return "Cardio"
        case .coreTraining: return "Core"
        case .pilates: return "Pilates"
        default: return "Workout"
        }
    }

    nonisolated static func symbol(for type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .cycling: return "bicycle"
        case .swimming: return "figure.pool.swim"
        case .hiking: return "figure.hiking"
        case .yoga: return "figure.yoga"
        case .functionalStrengthTraining, .traditionalStrengthTraining: return "dumbbell.fill"
        case .highIntensityIntervalTraining: return "flame.fill"
        case .rowing: return "figure.rower"
        case .elliptical: return "figure.elliptical"
        case .stairs, .stairClimbing: return "figure.stairs"
        case .dance: return "figure.dance"
        case .tennis: return "figure.tennis"
        case .soccer: return "soccerball"
        case .basketball: return "basketball.fill"
        case .mixedCardio: return "heart.fill"
        case .coreTraining: return "figure.core.training"
        case .pilates: return "figure.pilates"
        default: return "figure.mixed.cardio"
        }
    }
}
