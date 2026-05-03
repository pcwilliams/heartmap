
# iOS Development Conventions

Native iOS apps built with Swift and SwiftUI. No storyboards, no external dependencies.

## Tech Stack

- **Language:** Swift 5
- **UI Framework:** SwiftUI (no storyboards, no XIBs)
- **Minimum Target:** iOS 17.0+ (some projects use iOS 18.0+)
- **Xcode:** 16+
- **Device:** iPhone only (`TARGETED_DEVICE_FAMILY = 1`)
- **Orientation:** Portrait only
- **Dependencies:** Zero external dependencies — pure Apple frameworks only (SwiftUI, MapKit, CoreLocation, Photos, CryptoKit, Swift Charts, etc.)

## Architecture

All projects follow **MVVM** with SwiftUI's reactive data binding:

- **View models** are `ObservableObject` classes with `@Published` properties, observed via `@StateObject` in views
- **Views** are declarative SwiftUI — no UIKit unless wrapping a system controller (e.g. `SFSafariViewController`)
- **Services/API clients** use the `actor` pattern for thread safety
- **Networking** uses native `URLSession` with `async/await` — no external HTTP libraries
- **View models** are annotated `@MainActor` when they drive UI state

## Project Structure

Each project follows this standard layout:

```
ProjectName/
├── ProjectName.xcodeproj/
├── CLAUDE.md                    # Developer reference
├── README.md                    # User-facing documentation
├── architecture.html            # Interactive Mermaid.js architecture diagrams
├── tutorial.html                # Build narrative with prompts and responses
└── ProjectName/
    ├── App/
    │   ├── ProjectNameApp.swift # @main entry point
    │   └── ContentView.swift    # Root view / navigation
    ├── Models/                  # Data model structs and SwiftData @Models
    ├── Views/                   # SwiftUI views
    │   └── Components/          # Reusable view components
    ├── Services/                # API clients, managers, business logic
    ├── ViewModels/              # ObservableObject state management
    ├── Extensions/              # Formatters and helpers
    └── Assets.xcassets/
        ├── AppIcon.appiconset/  # 1024x1024 icons (standard, dark, tinted)
        └── AccentColor.colorset/
```

Smaller projects (e.g. Where) may flatten this into fewer files — simplicity over ceremony.

## Xcode Project File (project.pbxproj)

Projects are created and maintained by writing `project.pbxproj` directly, not via the Xcode GUI. When adding new Swift files to a target that doesn't use file system sync, register in four places:

1. **PBXBuildFile section** — build file entry
2. **PBXFileReference section** — file reference entry
3. **PBXGroup** — add to the appropriate group's `children` list
4. **PBXSourcesBuildPhase** — add build file to the target's Sources phase

ID patterns vary per project but follow a consistent incrementing convention within each project. Test targets may use `PBXFileSystemSynchronizedRootGroup` (Xcode 16+), meaning test files are auto-discovered.

## Build Verification

Always verify the build after any code change:

```bash
xcodebuild -project ProjectName.xcodeproj -scheme ProjectName \
  -destination 'generic/platform=iOS' build \
  CODE_SIGNING_ALLOWED=NO 2>&1 | tail -5
```

A clean result ends with `** BUILD SUCCEEDED **`. Fix any errors before considering a task complete.

## Testing

```bash
xcodebuild -project ProjectName.xcodeproj -scheme ProjectName \
  -destination 'platform=iOS Simulator,name=iPhone 16' test \
  CODE_SIGNING_ALLOWED=NO
```

- Use **in-memory containers** for SwiftData tests (fast, isolated)
- Use the **Swift Testing framework** (`import Testing`, `@Test`, `#expect()`) for newer projects
- **Extract pure decision logic as `internal static` methods** with explicit parameters so tests can inject values directly — avoid testing through singletons, UserDefaults, or system frameworks
- Test files that use Foundation types must `import Foundation` alongside `import Testing`

### Simulator Testing with Launch Arguments

For apps with multiple modes or views, add **launch argument parsing** so visual testing can be fully automated from the command line — never try to tap simulator UI with AppleScript (it's unreliable). Parse `ProcessInfo.processInfo.arguments` in the root view to accept flags like `-mode <value>`.

**Launch arguments must override persisted settings.** When an app uses `@AppStorage` or `UserDefaults`, launch arguments must be applied *after* persistence loads (e.g. in `onAppear`) so they take priority. Return optionals from launch-arg parsers (nil = no override).

```swift
// In ContentView or root view
private static func initialMode() -> Mode {
    let args = ProcessInfo.processInfo.arguments
    if let idx = args.firstIndex(of: "-mode"), idx + 1 < args.count {
        return Mode(rawValue: args[idx + 1]) ?? .default
    }
    return .default
}
```

Then test each mode from the command line:

```bash
xcrun simctl install booted path/to/App.app
xcrun simctl privacy booted grant microphone com.bundle.id  # if needed
xcrun simctl terminate booted com.bundle.id
xcrun simctl launch booted com.bundle.id -- -mode someMode
sleep 2
xcrun simctl io booted screenshot /tmp/screenshot.png
```

This pattern was established in ShiftingSands and adopted in Spectrum. Every new project with multiple visual states should support this from the start.

### Bundled Test Files for Hardware-Dependent Features

When a feature depends on hardware input (microphone, GPS, camera), create **bundled test files** that exercise the same code path in the simulator:

- **Audio**: Generate WAV files with Python — pure tones (440Hz sine), multi-tone sequences, periodic beats. Bundle and play via `-testfile <name>` launch argument.
- **Location**: Bundle JSON files with known GPS coordinates for map-based testing.
- **Images**: Bundle sample photos with known EXIF data for photo-processing features.

The DSP/processing pipeline shouldn't know or care whether input comes from hardware or a test file.

```python
import wave, struct, math
sample_rate = 44100
samples = []
for freq, duration in [(261.63, 1.5), (329.63, 1.5), (440.0, 1.5), (0, 1.0)]:
    for i in range(int(sample_rate * duration)):
        t = i / sample_rate
        value = 0.7 * math.sin(2 * math.pi * freq * t) if freq > 0 else 0
        samples.append(int(value * 32767))
with wave.open('test.wav', 'w') as f:
    f.setnchannels(1); f.setsampwidth(2); f.setframerate(sample_rate)
    f.writeframes(struct.pack('<' + 'h' * len(samples), *samples))
```

### Diagnostic Logging for Algorithm Debugging

For complex algorithms (DSP, ML, signal processing), add **structured diagnostic logging** gated behind a launch argument:

```swift
// In the engine/service
static var verboseLogging = false

// In the algorithm
if Self.verboseLogging {
    alog("PITCH DBG: acPeak=\(peak) lag=\(lag) freq=\(freq)Hz")
}

// In ContentView onAppear
if args.contains("-pitchlog") { AudioEngine.verboseLogging = true }
```

**What to log:** algorithm confidence metrics, which branch/threshold was taken, input characteristics, state changes.

**What NOT to log every frame:** raw sample values, full array contents, unchanged state.

Use change-only logging for display state and periodic logging for diagnostics (every Nth frame).

### Reading Logs from Simulator and Device

```bash
# Simulator: read the app's Documents directory
CONTAINER=$(xcrun simctl get_app_container booted com.bundle.id data)
cat "$CONTAINER/Documents/app.log"

# Clear log before a test run
> "$CONTAINER/Documents/app.log"

# Device: stream logs via:
xcrun devicectl device syslog --device <udid>
```

### Performance Testing in the DSP/Rendering Pipeline

For real-time processing, measure execution time against the time budget:

```swift
let start = CACurrentMediaTime()
// ... processing ...
let elapsed = CACurrentMediaTime() - start
dspTimingSum += elapsed
dspTimingCount += 1
if elapsed > dspTimingMax { dspTimingMax = elapsed }
if dspTimingCount % 100 == 0 {
    let avgMs = (dspTimingSum / Double(dspTimingCount)) * 1000
    let maxMs = dspTimingMax * 1000
    let budgetMs = Double(bufferSize) / Double(sampleRate) * 1000
    alog("DSP PERF: avg=\(avgMs)ms, max=\(maxMs)ms, budget=\(budgetMs)ms")
}
```

Budget = time between callbacks (e.g. 2048 samples at 44.1kHz = 46.4ms). If average exceeds ~50% of budget, optimise before adding features.

### Simulator vs Device Differences

The simulator does NOT replicate everything. Always test on device for:

- **Microphone input** (simulator has no mic hardware)
- **GPS / CoreLocation** (simulator uses simulated locations)
- **Audio session behaviour** (`.playAndRecord` fails on simulator — use `.playback` with `#if targetEnvironment(simulator)`)
- **Sample rates** (simulator often uses 44.1kHz, device may use 48kHz — parameterise, don't hardcode)
- **Real-world signal characteristics** (voice has harmonics, vibrato, breath noise that pure test tones lack)
- **Hardware format edge cases** (0 Hz sample rate, 0 input channels — detect and alert the user)

## Key Patterns

### Persistence

- **SwiftData** for structured app data (e.g. PillRecord)
- **UserDefaults / @AppStorage** for preferences, settings, and cache
- **iOS Keychain** for API credentials and secrets (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`)
- **JSON encoding** in UserDefaults for lightweight structured data (e.g. portfolio, saved places)

### Networking

- **Graceful degradation:** The app should work with reduced functionality when API calls fail. Isolate independent API calls in separate `do/catch` blocks so one failure doesn't take down the others
- **Task cancellation:** Cancel in-flight tasks before starting new ones. Check `Task.isCancelled` before publishing results
- **Debouncing:** Use 0.8-second debounce for rapid user interactions (e.g. map panning) to prevent API spam
- **Caching:** Cache API responses with TTLs in UserDefaults (e.g. 5-min for quotes, 30-min for historical data)

### Concurrency

- **Actor-based services** for thread-safe API clients
- **`async let` for parallel fetching** of independent data
- Wrap work in an unstructured `Task` inside `.refreshable` to prevent SwiftUI from cancelling structured concurrency children when `@Published` properties trigger re-renders
- **`Task.detached(.utility)`** for background work like photo library scanning
- **Swift 6 concurrency:** Use `guard let self else { return }` in detached task closures; copy mutable `var` to `let` before `await MainActor.run`

### Timers

- Prefer **one-shot `DispatchWorkItem`** over polling `Timer.publish`
- Avoid always-running timers — schedule on demand, cancel on completion

### SwiftUI

- **`.id()` modifier** on views for animated identity changes (e.g. month transitions)
- **GeometryReader** for proportional layouts
- **Asymmetric slide transitions** with tracked direction state
- **NavigationStack** with `.toolbar` and `.sheet` for settings
- **`.refreshable`** for pull-to-refresh
- **Segmented pickers** for mode selection (chart periods, map styles, etc.)
- **@AppStorage** for persisting UI preferences across launches
- **`.contentShape(Rectangle())`** for full-row tap targets

### GPU rendering — 3D surfaces, terrain, waterfalls, landscapes

For any feature that renders a 2D value field as a lit, animated 3D surface (frequency × time, day × hour, X × Y × any-Z, ridgelines, terrain), use the **`3dsurface`** skill. It captures the canonical Metal pipeline, mesh, camera math, lighting, smoothing, and animation patterns extracted from HeartMap and Spectrum — including the non-obvious decisions (fixed colour scales, smoothing-decoupled-from-colour, face normals, locked camera) that make a surface read as *stunning* rather than just correct.

### Apple Health / HealthKit

For any feature that reads heart rate, steps, workouts, sleep, or other Apple Health data, use the **`healthkit`** skill. It captures the actor-based service shape, authorization (single combined prompt; read perms aren't queryable), the optimized fetch patterns (per-month queries, server-side bucketing via `HKStatisticsCollectionQuery + .cumulativeSum`, parallel `async let`), the three-phase load (disk-cache seed → current-month refresh → background stream), the empty-result fallback to demo data, infinity-safe JSON disk caching, workout activity type → label/symbol mapping, and entitlements/provisioning gotchas (wildcard profiles can't carry HealthKit).

For *clinical interpretation* of that data — fitness scores, resting heart rate calculations, AHA active-minute zones, age-adjusted scoring, evidence-based step thresholds — use the **`health`** skill. It's platform-agnostic (useful in web dashboards too) and always carries an explicit "not medical advice" disclaimer.

## App Icons

Generated programmatically using **Python/Pillow** — not designed in a graphics tool. Three variants at 1024x1024:

- **Standard** (light mode)
- **Dark** (dark mode)
- **Tinted** (greyscale for tinted mode)

Referenced in `Contents.json` with `luminosity` appearance variants. Use `Image.new("RGB", ...)` not `"RGBA"` — iOS strips alpha for app icons, causing compositing artefacts with semi-transparent overlays.

## Documentation

Each project includes four living documents that must be kept up to date:

### CLAUDE.md (developer reference)

Must be updated whenever: a file, model, view, or service is added/removed; an architectural decision is made; a new API is integrated; a non-obvious bug is fixed; build configuration or project structure changes.

This is the single source of truth for project context. A future session should be able to read CLAUDE.md and understand the entire project without exploring the codebase.

### README.md (user-facing)

Must be updated whenever: features are added/changed/removed; setup instructions change; project structure changes significantly; screenshots become outdated.

### architecture.html (architecture diagrams)

Interactive Mermaid.js diagrams. Must be updated whenever: view hierarchy changes; data flow changes; new major subsystems are added.

Use `graph TD` for readability. Load Mermaid.js from CDN. Apply the shared dark theme with CSS custom properties and project-appropriate accent colours.

### tutorial.html (build narrative)

A step-by-step record of how the app was built. Must be updated whenever: a significant new feature is added; a major refactor is made; an interesting problem is solved through iterative prompting.

**Prompt tone:** Use collaborative language — "Could we try...", "How about...", "I'd love it if..." rather than imperatives. Use "I'm seeing..." for problems rather than assertive declarations.

### Formatting conventions

- Plain Markdown in `.md` files (no inline HTML except README badges). Images use `![alt](src)` syntax, not `<img>` tags
- HTML docs use a shared dark theme with CSS custom properties and Mermaid.js loaded from CDN
- HTML docs include a hero screenshot in a phone-frame wrapper (black background, rounded corners, drop shadow) below the title/badges

## Common Gotchas

- **Keychain: always delete before add** to avoid `errSecDuplicateItem`
- **SwiftUI `.refreshable` cancels structured concurrency** — wrap network calls in an unstructured `Task`
- **Wikimedia geosearch caps at 10,000m radius** — clamp before sending
- **Wikipedia disambiguation pages** — filter out articles where extract contains "may refer to"

---


# HealthKit — Patterns from HeartMap

Reference implementation: `~/appledev/heartmap/HeartMap/{Services/HealthKitService.swift, ViewModels/HeartMapViewModel.swift, Services/GridCacheStore.swift}`. Read those if any pattern below is unclear.

This skill is the **iOS framework mechanics** — how to ask HealthKit for data efficiently and how to structure the surrounding caching/loading. For *clinical* interpretation of the data (RHR scoring, AHA active-minute zones, evidence-based thresholds), see the `health` skill.

## When to use

Any iOS project that reads samples from Apple Health: heart rate, steps, workouts, sleep, distance, energy burned, HRV, VO2 max, body mass, blood oxygen, mindful minutes, etc. The patterns here scale beyond heart-and-steps — the same query shapes, authorization model, and three-phase load apply to every quantity type.

## The actor-based service

A single `actor` exposed as a `static let shared` is the right shape:

- **Actor** — serialises HK access, no locking required.
- **Lazy auth** — request authorization on first fetch, not at app launch. Lets the user see the UI before the system prompt appears.
- **Empty-array on failure** — never throws to callers. Pure I/O; aggregation lives elsewhere and is unit-testable without HealthKit.

```swift
import HealthKit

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

    nonisolated var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Idempotent — only triggers the system dialog the first time per launch.
    /// Combine ALL read types into one call so the user sees a single prompt
    /// rather than a cascade of dialogs.
    func requestAuthorization() async throws {
        guard isAvailable, !didRequestAuth else { return }
        didRequestAuth = true
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }
}
```

**Single combined auth prompt.** Don't request types one-at-a-time — gather every read type the app will *ever* need and request them in one call at first fetch. Adding new types later triggers a fresh prompt only for the new ones.

## Optimized data fetching

The single most important rule: **let HealthKit do the aggregation server-side**. Pulling raw samples for two years and bucketing them in your code is orders of magnitude slower than `HKStatisticsCollectionQuery` with `.cumulativeSum`, which returns pre-bucketed totals. The two query shapes:

### `HKSampleQuery` — for individual readings (heart rate)

Use for quantity types where each sample is its own data point and you want to aggregate yourself (taking the min/max/percentile, computing time-of-day distributions, etc.).

```swift
func fetchSamples(start: Date, end: Date) async -> [HeartRateSample] {
    guard isAvailable else { return [] }
    try? await requestAuthorization()

    let predicate = HKQuery.predicateForSamples(
        withStart: start, end: end, options: .strictStartDate)
    let unit = HKUnit.count().unitDivided(by: .minute())  // bpm

    return await withCheckedContinuation { continuation in
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
        let query = HKSampleQuery(
            sampleType: heartRateType,
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [sort]
        ) { _, results, _ in
            let samples: [HeartRateSample] = (results as? [HKQuantitySample])?.map { s in
                HeartRateSample(date: s.startDate,
                                bpm: s.quantity.doubleValue(for: unit))
            } ?? []
            continuation.resume(returning: samples)
        }
        store.execute(query)
    }
}
```

### `HKStatisticsCollectionQuery` — for bucketed totals (steps, distance, energy)

Use for cumulative quantities where you want pre-summed totals at fixed intervals. The same query supports daily totals (`interval.day = 1`), 30-min buckets (`interval.minute = 30`), 5-min buckets, hourly — anything. The key is the `anchorDate` aligning buckets to wall-clock boundaries.

```swift
func fetchBucketedSteps(
    start: Date, end: Date,
    bucketMinutes: Int = 30,
    calendar: Calendar = .current
) async -> [StepSample] {
    guard isAvailable else { return [] }
    try? await requestAuthorization()

    let predicate = HKQuery.predicateForSamples(
        withStart: start, end: end, options: .strictStartDate)
    var interval = DateComponents()
    interval.minute = bucketMinutes
    // Align buckets to start-of-day so wall-clock times line up
    // (00:00, 00:30, 01:00, ...) — not "30 min from query start".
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
                if let sum = stats.sumQuantity()?.doubleValue(for: HKUnit.count()),
                   sum > 0 {
                    out.append(StepSample(date: stats.startDate, count: Int(sum)))
                }
            }
            continuation.resume(returning: out)
        }
        store.execute(query)
    }
}
```

**Why this matters in numbers.** A heavy Apple Watch user generates ~300 step samples per day. Two years × 365 × 300 ≈ 220K samples. Pulling those raw and bucketing them in Swift is many seconds. The same data via `HKStatisticsCollectionQuery` at 30-min granularity returns ~35K pre-summed buckets server-side — fast enough to feel instant on a per-month basis.

### `.cumulativeSum` vs `.discreteAverage`

| Quantity type | Aggregation | Why |
|---------------|-------------|-----|
| stepCount, distanceWalkingRunning, activeEnergyBurned, basalEnergyBurned, flightsClimbed, appleExerciseTime, appleStandTime | **`.cumulativeSum`** | These are *counts* over a window — sum is the only sensible aggregation |
| heartRate, restingHeartRate, walkingHeartRateAverage, oxygenSaturation, respiratoryRate, bodyTemperature, bodyMass | **`.discreteAverage`** (or fetch raw via `HKSampleQuery`) | These are *measurements at a point in time* — averaging buckets is fine for surface plots; raw samples are better when you need the distribution |

Raw heart-rate samples via `HKSampleQuery` is the right call when you want each reading's exact timestamp (e.g. for time-of-day distributions, for taking a *minimum* per day rather than mean, for correlating with workout boundaries). Use `.discreteAverage` when you only need summary stats per bucket.

## Workouts

Workout queries are simpler — they return `HKWorkout` objects directly:

```swift
func fetchWorkouts(start: Date, end: Date) async -> [WorkoutSession] {
    guard isAvailable else { return [] }
    try? await requestAuthorization()

    let predicate = HKQuery.predicateForSamples(
        withStart: start, end: end, options: .strictStartDate)
    return await withCheckedContinuation { continuation in
        let query = HKSampleQuery(
            sampleType: HKObjectType.workoutType(),
            predicate: predicate,
            limit: HKObjectQueryNoLimit,
            sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]
        ) { _, results, _ in
            let out: [WorkoutSession] = (results as? [HKWorkout])?.map { w in
                WorkoutSession(
                    start: w.startDate, end: w.endDate,
                    activity: Self.label(for: w.workoutActivityType),
                    symbol: Self.symbol(for: w.workoutActivityType),
                    energyKcal: w.totalEnergyBurned?.doubleValue(for: .kilocalorie()),
                    distanceMeters: w.totalDistance?.doubleValue(for: .meter()))
            } ?? []
            continuation.resume(returning: out)
        }
        store.execute(query)
    }
}
```

### `HKWorkoutActivityType` → label + SF Symbol

Workouts come back tagged with a numeric `HKWorkoutActivityType`. Map to user-readable labels and SF Symbols once, in a `nonisolated static func`:

```swift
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
```

## The three-phase load — instant warm launches, interactive cold launches

The single most impactful pattern for HealthKit-driven apps. Splits the load into three phases so the user sees data within the first frame on a warm launch and within ~500ms on a cold launch:

```
t=0ms      Phase 1 — CACHE SEED (synchronous)
              Read every per-month grid from disk cache.
              If current month has cached data, publish immediately.
              isLoading = false. User sees surface on frame 1.

t<500ms    Phase 2 — CURRENT-MONTH REFRESH
              async let HR + async let steps for current month only.
              Build grids off-main, publish, write to cache.

           Phase 3 — OLDER MONTHS STREAM IN (background)
              Task.detached(priority: .utility) walks i=1..N-1.
              Each month: parallel HR + steps fetches, aggregate,
              publish to main actor, persist as it lands.
```

The whole orchestration:

```swift
@MainActor
final class HealthLoader: ObservableObject {
    @Published private(set) var isLoading = true

    func reload() async {
        isLoading = true

        // PHASE 1 — disk cache seed (synchronous, ~5ms)
        seedFromDiskCache()
        if currentMonthHasCachedData {
            isLoading = false  // user sees something on frame 1
        }

        // PHASE 2 — current-month refresh
        let initialIndex = monthIndex
        let (monthStart, monthEnd) = monthBounds(for: initialIndex)
        // Parallel fetches via async let — saves a round-trip
        async let hr = HealthKitService.shared.fetchSamples(
            start: monthStart, end: monthEnd)
        async let steps = HealthKitService.shared.fetchBucketedSteps(
            start: monthStart, end: monthEnd, bucketMinutes: 30)
        let hrSamples = await hr
        let stepSamples = await steps

        // Demo-fallback heuristic — see "When HealthKit returns empty" below
        if hrSamples.isEmpty && stepSamples.isEmpty && !currentMonthHasCachedData {
            await runDemoLoad()
            return
        }

        await buildAndPublishCurrentMonth(
            index: initialIndex,
            heartSamples: hrSamples, stepSamples: stepSamples)
        isLoading = false

        // PHASE 3 — older months stream in
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            for i in 0..<self.monthsBack where i != initialIndex {
                await self.fetchAndPublishMonth(i)
            }
        }
    }
}
```

### Per-month query bounds

Always clamp `monthEnd` to `Date()` for the current month — there's no point asking HealthKit for future samples, and on the day boundary it slightly speeds the query:

```swift
private func monthBounds(for index: Int) -> (Date, Date) {
    let now = Date()
    let anchor = calendar.date(byAdding: .month, value: -index, to: now) ?? now
    let comps = calendar.dateComponents([.year, .month], from: anchor)
    let monthStart = calendar.date(from: comps) ?? anchor
    let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) ?? anchor
    return (monthStart, min(monthEnd, now))
}
```

### Aggregation off-main

Even though HealthKit returns small per-month payloads, aggregating samples into a `[[Double?]]` grid is a linear scan that doesn't belong on the main thread when you're driving a 60fps Metal view. Use a `Task.detached(priority: .userInitiated)` for current-month, `.utility` for background months:

```swift
let (hrGrid, stepGrid) = await Task.detached(priority: .userInitiated) {
    let h = HeartRateAggregator.buildGrid(samples: hrSamples, ...)
    let s = StepAggregator.buildGrid(samples: stepSamples, ...)
    return (h, s)
}.value
```

## When HealthKit returns empty — the demo-fallback heuristic

The single nastiest HealthKit gotcha: **read permission is write-only-queryable**. `authorizationStatus(for:)` only reports the *sharing* (write) status. There is no API that tells you whether the user granted read access. The only signal you have is empty results — which could mean:

1. User denied read permission
2. User has no data for this type (new device, no Apple Watch)
3. Running on the simulator (which reports `isHealthDataAvailable = true` but contains nothing)
4. Running on a device with data but in a date range with no samples

The robust heuristic: **if the current month's fetch returns empty AND there's no cached data for that month, fall back to demo data.** This handles all four cases gracefully — a user with denied permission sees demo instead of a blank screen, a simulator session shows the same demo, and the app *only* falls back when there's truly nothing to show:

```swift
if hrSamples.isEmpty && stepSamples.isEmpty && heartGrids[initialIndex] == nil {
    await runDemoLoad()
    return
}
```

The pre-condition `heartGrids[initialIndex] == nil` is key — if there's cached data, that means a previous session *did* have data, so the empty result is probably a transient glitch, not a permission denial. Don't downgrade a previously-working user to demo on a hiccup.

## Disk cache — JSON with infinity-safe encoding

`PropertyListEncoder` doesn't round-trip `[[Double?]]` reliably and chokes on `±∞`/`NaN`. Use `JSONEncoder` with a non-conforming float strategy. The `±∞` matters because empty grids commonly use sentinel values like `minBpm > maxBpm` (with `min = +∞`, `max = -∞`) to indicate "no data":

```swift
struct GridCacheStore {
    private let root: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // The schema version (`v1`) lives in the path. Bump to invalidate.
        self.root = caches.appendingPathComponent("AppName/v1", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "+Inf", negativeInfinity: "-Inf", nan: "NaN")
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "+Inf", negativeInfinity: "-Inf", nan: "NaN")
        return dec
    }

    func load<T: Decodable>(_ type: T.Type, filename: String) -> T? {
        let url = root.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.makeDecoder().decode(T.self, from: data)
    }

    func save<T: Encodable>(_ value: T, filename: String) {
        let url = root.appendingPathComponent(filename)
        guard let data = try? Self.makeEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
```

**Use the caches directory, not Documents.** iOS may evict caches under memory pressure — that's fine, missing files just trigger a fresh fetch on next launch. Documents is for user-generated content that the OS must preserve and sync.

**Schema versioning via path.** Put `v1` in the directory name. When the grid structure changes, bump to `v2` — old cache files become invisible to the app and iOS reclaims them eventually. No need for a migration step.

## Demo data generators

Bundled deterministic generators for simulator and authorization-denied paths. Use a seeded PRNG (e.g. SplitMix64) so the same seed always produces the same data — makes screenshot testing reproducible:

- `DemoDataGenerator` — synthesises heart-rate samples from a circadian curve + workout bumps + seasonal drift + per-sample noise
- `DemoActivityGenerator` — generates plausible workout sessions (weekday morning HIIT/Run/Strength, daily evening walks)
- `DemoStepGenerator` — produces 30-min step buckets correlated with the workout list, so demo screenshots tell a coherent story across modes

Wire it as automatic fallback (see above) and expose `-mode demo` as a launch arg for forced demo on a device with real data.

## Entitlements + Info.plist + provisioning

| File | Key | Value | Notes |
|------|-----|-------|-------|
| `*.entitlements` | `com.apple.developer.healthkit` | `<true/>` | Required |
| `*.entitlements` | `com.apple.developer.healthkit.access` | empty array (or specific access types like `health-records`) | Optional — clinical records require it |
| `Info.plist` | `NSHealthShareUsageDescription` | "Show your heart rate as a 3D landscape" (user-visible) | Required for read access |
| `Info.plist` | `NSHealthUpdateUsageDescription` | (only if app writes to HealthKit) | Skip if read-only |

### First device deploy of a new bundle ID

**Wildcard provisioning profiles never include HealthKit** — they cover only generic capabilities. The first device deploy of a new bundle ID with HealthKit must:

1. Be done from an Xcode signed in to the developer portal (not just a saved cert)
2. Use `xcodebuild -allowProvisioningUpdates` (or the GUI's "Automatically manage signing")

This lets the toolchain create an explicit App ID for `com.yourorg.AppName` with the HealthKit capability and generate a matching profile. Subsequent builds work without `-allowProvisioningUpdates`.

```bash
xcodebuild -project AppName.xcodeproj -scheme AppName \
    -destination 'platform=iOS,name=Paul's iPhone' \
    -allowProvisioningUpdates \
    build
```

### Combined auth prompt

A reminder about UX: list every read type the app will *ever* need in the `readTypes` set. The system prompt shows them all in one screen the first time, and once granted, returning users never see it again. Adding a new type later triggers a prompt only for the new one.

## Common gotchas

| Symptom | Cause | Fix |
|---------|-------|-----|
| App returns empty arrays for everything | Read perm denied (un-queryable) | Empty-result fallback to demo data |
| Simulator shows nothing | Simulator has no HK data even when `isHealthDataAvailable = true` | Fall back to demo on empty |
| First-launch query takes seconds | Two years of bucketed steps in one query | Per-month queries; three-phase load |
| Cache decode fails on empty grids | `±∞` sentinels not survivable in default JSON | `nonConformingFloatEncodingStrategy = .convertToString` |
| Build fails on first device deploy | Wildcard profile lacks HealthKit | Sign into Xcode + `-allowProvisioningUpdates` |
| ObjC exception "missing usage description" | `NSHealthShareUsageDescription` absent from `Info.plist` | Add it (empty string is rejected — provide a real reason) |
| Step counts seem doubled | Multiple sources writing the same data (e.g. iPhone + Watch) | HK auto-deduplicates for `HKStatisticsCollectionQuery`; verify using `sumQuantity()` not summing per-source |
| Bucket times don't align to clock | Anchor not set to a wall-clock boundary | `anchor = calendar.startOfDay(for: start)` |
| Auth prompt flashes every launch | `requestAuthorization()` not idempotent | Guard with `didRequestAuth` flag |
| Data appears under `.utility` priority | Background phase upgrading main thread cancellation | Use `Task.detached(priority: .utility)` not `Task.detached(priority: .background)` (background can be paused for hours) |

## What this skill doesn't cover

- **Clinical interpretation** — RHR scoring, AHA active-minute zones, evidence-based thresholds, age-adjusted scoring. See the **`health`** skill.
- **HealthKit writes** — `HKHealthStore.save(_:)`, building `HKQuantitySample`/`HKWorkoutBuilder`. Add when needed; the read patterns above all transfer.
- **HealthKit observers** — `HKObserverQuery` for "tell me when new data arrives" backgrounding. Useful for widgets and complications; out of scope here.
- **Health Records / clinical** — `HKClinicalRecord` requires extra entitlements and a separate auth flow.

## Reference implementation

Single source of truth: `~/appledev/heartmap/HeartMap/`. Read:

- `Services/HealthKitService.swift` — the actor, every query shape, the workout label/symbol map
- `ViewModels/HeartMapViewModel.swift` — the three-phase load, demo fallback, async-let parallelism
- `Services/GridCacheStore.swift` — JSON with infinity-safe encoding
- `Services/DemoDataGenerator.swift` — deterministic synthetic data for empty-result fallback
- `HeartMap/HeartMap.entitlements` + `HeartMap/Info.plist` — the deployment glue

---


# Health — Clinical Domain Conventions

This skill captures the **clinical/scoring layer** that turns raw health data into meaningful, evidence-based numbers. It's deliberately platform-agnostic — the same RHR scoring ramp, AHA zone definitions, and Tanaka max-HR formula apply whether the data came from HealthKit, Google Fit, a chest strap, or a CSV upload.

For the iOS-specific HealthKit fetch/cache mechanics, see the `healthkit` skill. The two compose: `healthkit` produces grids; `health` interprets them.

Reference implementation: `~/appledev/heartmap/HeartMap/Models/HealthScore.swift` (`HealthAnalyzer` enum) and the surrounding tests.

## When to use

Whenever an app needs to *interpret* health data — compute a "fitness score", classify a heart-rate bucket as moderate/vigorous, decide whether a daily step count meets recommendations, derive resting heart rate from a stream of readings, or display a gauge that means something more than "your raw number". Use even outside iOS — the science doesn't depend on the framework.

## The disclaimer rule (always)

Every UI that surfaces a health score MUST carry an explicit "not medical advice" disclaimer in the same view. Common phrasings:

- *"This is an informational summary, not a medical assessment. Speak to a clinician about your cardiovascular health."*
- *"Approximate indication only — consult your doctor for medical advice."*

Reasoning: piecewise-linear scoring against published thresholds is *evidence-informed* but is not a clinical diagnostic. Apps that look diagnostic without being diagnostic are misleading and, in some jurisdictions, regulated as medical devices. The disclaimer is non-negotiable.

## The pure-function HealthAnalyzer pattern

All scoring lives in a `HealthAnalyzer` enum (or namespace) of `static func`s. No frameworks, no globals, no I/O — takes data in, returns a score struct out:

```swift
enum HealthAnalyzer {
    static func analyze(
        heartGrid: HeartRateGrid?,
        stepGrid: StepGrid?,
        dob: Date?,
        monthAnchor: Date,
        calendar: Calendar = .current
    ) -> MonthHealthScore? { ... }
}
```

Why this shape:

- **Testable in isolation** — every threshold, ramp, and zone boundary gets a unit test without HealthKit/SwiftUI/network
- **Cheap to recompute** — pure function, no caching needed; safe to call on every slider tick from already-cached grids
- **Portable** — drop the same module into a Swift web server, a macOS dashboard, a future Android port
- **Inspectable** — every component score (RHR, steps, active minutes) is also exposed via a single-purpose `static func` so the UI can show the breakdown

## Resting heart rate (RHR)

### Definition and proxy

Apple Health computes RHR with proprietary signal processing across the day. With aggregated 30-min buckets you don't have that, but a robust proxy is **the daily minimum populated bucket, averaged across days that had data**:

```swift
static func restingHeartRate(grid: HeartRateGrid) -> Double? {
    var sum = 0.0, count = 0
    for d in 0..<grid.daysInMonth {
        var dayMin = Double.infinity
        for b in 0..<grid.bucketsPerDay {
            if let v = grid.cells[d][b], v < dayMin { dayMin = v }
        }
        if dayMin.isFinite { sum += dayMin; count += 1 }
    }
    guard count > 0 else { return nil }
    return sum / Double(count)
}
```

The reasoning: most people's lowest BPM during a day is during sleep or quiet sitting, which is exactly what RHR is supposed to measure. Per-day-min averages out brief disturbances (bathroom trip, brief snack) that would skew a single 24-hour minimum. Days with no data are skipped — a partial month should not score worse than a complete one for the same cadence.

### Scoring ramp

Piecewise-linear, anchored to age norms from the Health eHeart study (UCSF) and the Paris/Whitehall/Framingham 2024 mortality dose-response meta-analysis:

```
≤60 bpm   → 100  (elite cardiac fitness)
60→75     → 100→70 linear  (fit)
75→85     → 70→30 linear   (average)
85→95     → 30→0 linear    (elevated)
≥95 bpm   → 0    (concerning, especially over 60)
```

### Age shift

Under-40s tolerate a slightly higher RHR at the same fitness level; over-60s slightly less. Apply a small ±2 bpm shift to the input before mapping — small because the underlying cohort data shows the effect is modest:

```swift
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
```

## Steps

### Daily-average extraction

Same partial-month rule as RHR — only count days that had data. A user with 10 days of 8,000 steps and 20 blank days (Watch was off) should score like an 8,000-step-per-day month, not get dragged down by zeros:

```swift
static func averageDailySteps(grid: StepGrid) -> Int {
    var totals: [Int] = []
    for d in 0..<grid.daysInMonth {
        var total = 0.0; var anyData = false
        for b in 0..<grid.bucketsPerDay {
            if let v = grid.cells[d][b] { total += v; anyData = true }
        }
        if anyData { totals.append(Int(total.rounded())) }
    }
    guard !totals.isEmpty else { return 0 }
    return totals.reduce(0, +) / totals.count
}
```

### Scoring ramp

Anchored to Lee et al. 2019 (Lancet Public Health) — mortality benefit plateaus at ~7,500 steps/day in older adults — and Mass General Brigham 2024 — 4,000 steps/day on just 1–2 days per week reduces CVD risk 27%:

```
≤2,000      → 0→10 linear     (sedentary)
2,000→4,000 → 10→40 linear    (approach to mortality-reduction floor)
4,000→7,500 → 40→100 linear   (plateau zone)
>7,500      → 100              (cap — diminishing returns past here)
```

```swift
static func stepsScore(dailyAverage: Int) -> Double {
    let avg = Double(max(0, dailyAverage))
    if avg <= 2000 { return 10 * (avg / 2000) }
    if avg <= 4000 { return 10 + 30 * ((avg - 2000) / 2000) }
    if avg <= 7500 { return 40 + 60 * ((avg - 4000) / 3500) }
    return 100
}
```

The cap matters: meta-analyses show no measurable extra mortality benefit past ~7,500 steps. Don't reward 15,000-step days with a higher score than 7,500 — that's not what the science says, and it discourages users who already meet the goal.

## Active minutes — Tanaka + AHA zones

This is the most evidence-backed component because it's the AHA's Life's Essential 8 physical-activity component (Circulation 2022).

### Maximum heart rate — Tanaka, not 220−age

The Tanaka (2001) formula is **`208 − 0.7 × age`**, with a mean absolute error of ~7 bpm — significantly more accurate than the older `220 − age` across most adult ranges, particularly for over-40s. Use Tanaka by default:

```swift
static func maxHeartRate(age: Int?) -> Double {
    let a = Double(age ?? 60)  // default to 60 — the demographic sweet spot
    return 208 - 0.7 * a
}
```

The default age (60 in the example) should match your app's demographic. For a general-purpose app, defaulting somewhere in the 40–60 range gives sensible zones before the user fills in their profile.

### AHA heart-rate zones

The AHA Life's Essential 8 / `2018 Physical Activity Guidelines` define zones as percentages of max HR:

```
Moderate: 50–70% of max HR
Vigorous: 70–85% of max HR (and above — peak rolls into vigorous for the guideline)
```

There is **no upper cap on vigorous** for the activity guideline — anything ≥70% counts as vigorous, including the "peak" zone above 85%. Lump them together when scoring:

```swift
struct HRZones: Equatable {
    let moderateLow: Double      // 50% of max
    let moderateHigh: Double     // 70% of max
    let vigorousHigh: Double     // 85% of max — informational only
}

static func heartRateZones(age: Int?) -> HRZones {
    let m = maxHeartRate(age: age)
    return HRZones(
        moderateLow: m * 0.50,
        moderateHigh: m * 0.70,
        vigorousHigh: m * 0.85
    )
}

static func moderateMinutes(grid: HeartRateGrid, age: Int?) -> Int {
    let zones = heartRateZones(age: age)
    let minutesPerBucket = 1440 / max(1, grid.bucketsPerDay)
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

static func vigorousMinutes(grid: HeartRateGrid, age: Int?) -> Int {
    let zones = heartRateZones(age: age)
    let minutesPerBucket = 1440 / max(1, grid.bucketsPerDay)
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
```

**Bucket granularity = "did this half-hour count?"** With 30-min buckets a workout that pushed your average BPM to 130 for the bucket is a 30-minute moderate (or vigorous) session, even if only 22 of those minutes were actually above threshold. This matches how users experience exertion — *"I went for a run this morning"* — better than trying to count exact minutes.

### Per-week conversion

Convert monthly minutes into a per-week average so the AHA's 150 min/week target works consistently regardless of month length (February vs August):

```swift
static func perWeekMinutes(monthlyMinutes: Int, daysInMonth: Int) -> Int {
    guard daysInMonth > 0 else { return 0 }
    let weeks = Double(daysInMonth) / 7.0
    return Int((Double(monthlyMinutes) / weeks).rounded())
}
```

### Weekly equivalent — moderate + 2 × vigorous

The AHA equivalence rule: **75 minutes of vigorous activity per week is equivalent to 150 minutes of moderate**. So in scoring, vigorous minutes count double:

```swift
static func weeklyActiveMinutes(moderate: Int, vigorous: Int) -> Int {
    moderate + 2 * vigorous
}
```

### Active-minutes scoring

Linear ramp up to the AHA target (150 min/week of moderate-equivalent), then cap:

```swift
static let weeklyActiveMinutesTarget: Double = 150

static func activeMinutesScore(weeklyEquivalent: Int) -> Double {
    let we = Double(max(0, weeklyEquivalent))
    if we >= weeklyActiveMinutesTarget { return 100 }
    return 100 * we / weeklyActiveMinutesTarget
}
```

The cap matters for the same reason as steps: dose-response literature (Lee 2011 onward) shows clear diminishing returns past ~300 min/week. *Reaching the recommendation* is the right thing to celebrate; *exceeding it* is fine but doesn't get extra points.

## Composite score

The 30/30/40 weighting from HeartMap, with reasoning:

```swift
static let restingHRWeight: Double = 0.30
static let stepsWeight: Double = 0.30
static let activeMinutesWeight: Double = 0.40
```

- **Active minutes (40%)** — most evidence-backed, most directly actionable, AHA Life's Essential 8 component
- **RHR (30%)** — cardiac fitness proxy, mortality dose-response evidence
- **Steps (30%)** — daily-consistency signal, easier to track without a Watch

### Missing-data fallback (critical UX)

If a month has no HR data (Apple Watch in a drawer, or month 23 of history for someone whose Watch arrived mid-history), **both** the RHR and active-minutes components collapse to zero — that would crater the composite for a month that was probably fine. Downgrade gracefully to steps-only:

```swift
let composite: Double
if rhr != nil {
    composite = max(0, min(100,
        rhrScore * restingHRWeight
        + stepsSc * stepsWeight
        + activeSc * activeMinutesWeight))
} else {
    composite = max(0, min(100, stepsSc))
}
```

The result is a steps-only composite (0–100) when HR is absent, full composite otherwise. The UI surfaces this via a `hasHeartRateData` flag so the gauge label can read *"Activity score"* vs *"Cardiovascular score"*.

## Mid-month age anchor

Always compute age at the **midpoint of the month** (`monthAnchor + 14 days`), not at month start or end. Otherwise a month containing the user's birthday flips age mid-way and creates a tiny score discontinuity. Trivial to fix, irritating to debug:

```swift
let ageYears: Int? = dob.flatMap { dob in
    let midPoint = calendar.date(byAdding: .day, value: 14, to: monthAnchor) ?? monthAnchor
    return calendar.dateComponents([.year], from: dob, to: midPoint).year
}
```

## Score banding for UI

Map the 0–100 composite to a small set of qualitative bands. The bands matter more for UI than for math — the gauge arc colour, the caption label, the colour of the number itself:

```swift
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

static func scoreBand(_ score: Double) -> ScoreBand {
    switch score {
    case ..<40:   return .low
    case 40..<60: return .belowAverage
    case 60..<75: return .average
    case 75..<90: return .good
    default:      return .elite
    }
}
```

The thresholds (40 / 60 / 75 / 90) are tuned so a healthy demographic in the AHA-recommended cadence lands at "Good" / "Excellent", and a sedentary period reads as "Below average" / "Needs attention". Avoid "Bad" / "Failure" / red-alert framing — the disclaimer is doing the medical-advice load; the UI should encourage, not alarm.

## Cardiovascular efficiency — BPM vs steps

A second-tier analysis that explores the *relationship* between exertion and heart response. The cleaner the linear relationship, the steeper the slope, the less fit you are at that exertion level. Lower slope = fitter heart for the same workload.

### Sedentary-bucket filter

Hours of sitting at a desk don't tell you anything about cardiac response to exertion. Filter buckets where the user was actually moving:

```swift
struct EfficiencyPoint: Equatable, Hashable {
    let steps: Int
    let bpm: Double
}

static func efficiencyPoints(
    heartGrid: HeartRateGrid,
    stepGrid: StepGrid,
    minStepsThreshold: Int = 100  // ~brief walk in a 30-min bucket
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
```

### Linear regression

Vanilla least-squares slope. Returns nil for fewer than 3 points or for degenerate (all-X-identical) data:

```swift
static func linearRegression(points: [EfficiencyPoint]) -> (slope: Double, intercept: Double)? {
    guard points.count >= 3 else { return nil }
    let n = Double(points.count)
    var sumX = 0.0, sumY = 0.0, sumXY = 0.0, sumXX = 0.0
    for p in points {
        let x = Double(p.steps)
        sumX += x; sumY += p.bpm
        sumXY += x * p.bpm; sumXX += x * x
    }
    let denom = n * sumXX - sumX * sumX
    guard denom > 0.0001 else { return nil }
    let slope = (n * sumXY - sumX * sumY) / denom
    let intercept = (sumY - slope * sumX) / n
    return (slope, intercept)
}
```

### Display the slope as "BPM per 1,000 steps"

Multiply by 1000 — `slope * 1000` — for an intuitive number. *"My heart rises ~32 bpm per extra 1,000 steps in a 30-min window. Lower is fitter."* Trending this number across months is a reasonable proxy for cardiovascular adaptation.

## Evidence base — quick reference

| Claim | Source |
|-------|--------|
| Tanaka max-HR formula `208 − 0.7 × age` | Tanaka, Monahan, Seals 2001 (J Am Coll Cardiol). MAE ~7 bpm; superior to `220 − age` particularly above 40. |
| AHA HR zones (50–70% moderate, 70%+ vigorous) | AHA / WHO / ACSM physical-activity guidelines. AHA Life's Essential 8 (Circulation 2022). |
| 150 min/week moderate target | 2018 US Physical Activity Guidelines (HHS); reaffirmed in WHO 2020 guidelines. |
| Vigorous counts double | AHA equivalence rule: 75 min vigorous = 150 min moderate. |
| Steps plateau at ~7,500/day | Lee, Shiroma, et al. 2019 (Lancet Public Health) — older women cohort, plateau confirmed. Saint-Maurice 2020 (JAMA) replicated in mixed-age cohort. |
| Steps floor at ~4,000/day | Mass General Brigham 2024 — 4,000 steps on 1–2 days/week reduces CVD risk 27%. |
| RHR ↔ mortality dose-response | Pooled Paris Prospective + Whitehall + Framingham analysis 2024. RHR 55→95 cumulative risk dose-response. |
| RHR age norms | Health eHeart Study (UCSF) — 95th percentile cutoffs: ≤95 bpm for ≥60, ≤100 for 45–60, ≤110 for 18–45. |
| RHR proxy via daily minimum | Apple Health's published methodology + practical concordance check on real device data. |

## Common gotchas

| Symptom | Cause | Fix |
|---------|-------|-----|
| Score craters during a watch-off month | Composite penalises missing HR | Downgrade to steps-only when `restingHeartRate == nil` |
| Score flips on user's birthday mid-month | Age computed at month boundary | Anchor age at `monthAnchor + 14 days` |
| Wildly high active-minute counts | Counting buckets where threshold barely brushed | Use ≥ thresholds carefully; lump "peak" zone into vigorous (don't double-count) |
| Sedentary user gets surprising "Average" | Score bands too generous | Anchor band thresholds to *what good actually looks like*: 75 = "Good" requires meeting AHA guideline + reasonable RHR + ~7k steps |
| Single-day spike inflates monthly score | Aggregation accidentally summed-not-averaged | RHR averages daily-mins; active-minutes is the SUM, scaled per-week; steps averages over populated days |
| Low score driven entirely by one component | No fallback when component lacks data | Each scorer returns a sensible 0 for missing input; composite handles missing HR specially |
| User sees "Excellent" with no Watch | Steps-only fallback hits 100 too easily | Decide if you want a steps-only "Excellent" or to cap steps-only at "Good" — HeartMap allows it; some apps don't |
| Disagreement with Apple Health's RHR | Using mean instead of daily-min | Daily-min averaged across days is the closest 30-min-bucket proxy |

## What this skill doesn't cover

- **HealthKit fetch mechanics** — actor service, query shapes, three-phase load, demo fallback. See the **`healthkit`** skill.
- **Sleep, HRV, VO2 max scoring** — not yet researched. When adding, follow the same shape: pure function, evidence-based ramp, missing-data fallback, disclaimer.
- **Exercise prescription / workout planning** — different domain (programming exertion, not measuring it).
- **Clinical risk calculators** (ASCVD, Framingham risk) — these have specific input requirements and regulatory implications. Don't lift these patterns to compute clinical risk scores without qualified review.

## Reference implementation

`~/appledev/heartmap/HeartMap/Models/HealthScore.swift` — full `HealthAnalyzer` enum with every threshold, ramp, zone calc, regression, and band. Plus 35+ unit tests in `HeartMapTests/HeartMapTests.swift` covering boundary values, monotonicity, age shifts, missing-input handling, and end-to-end synthetic-input verification.

---


# 3D Surface Rendering — Battle-Tested Patterns

Both HeartMap (`heart-rate × day × hour`) and Spectrum (`amplitude × frequency × time`) independently converged on essentially the same 3D-surface pipeline. This skill captures that pipeline as a reusable starting point — the shader pair, vertex layout, camera math, mesh construction, animation discipline, and the small handful of decisions that make a surface *stunning* rather than merely correct.

The two reference implementations live in:

- `~/appledev/heartmap/HeartMap/Rendering/{HeartMapRenderer.swift,Shaders.metal}`
- `~/appledev/spectrum/Spectrum/Rendering/{MetalRenderer.swift,Shaders.metal}`

Read those if any pattern below is unclear — they're the ground truth.

## When to use

A 3D surface is the right tool when you have a 2D grid of values that varies in two independent dimensions (time × something, day × hour, X × Y) and you want the user to *feel* the shape of the data — peaks, valleys, ridges, isolated spikes. It is not the right tool for sparse data, categorical data, or anything that would read better as a chart, table, or flat heatmap.

## The shader pair (canonical)

Both projects use identical Metal shaders for the surface pipeline. Use this verbatim — it is the settled answer:

```metal
#include <metal_stdlib>
using namespace metal;

// Must match Swift's SurfaceVertex layout exactly:
// SIMD3<Float> + SIMD3<Float> + SIMD4<Float> = 48 bytes stride.
struct SurfaceVertexIn {
    float3 position;
    float3 normal;
    float4 color;
};

// Must match Swift's SurfaceUniforms layout:
// float4x4 (64) + float4 (16) = 80 bytes.
struct SurfaceUniforms {
    float4x4 mvpMatrix;
    float4 lightDirectionAndAmbient;  // xyz = light dir, w = ambient
};

struct SurfaceVertexOut {
    float4 position [[position]];
    float4 color;
    float3 normal;
};

vertex SurfaceVertexOut surface_vertex(
    const device SurfaceVertexIn* vertices [[buffer(0)]],
    constant SurfaceUniforms& uniforms [[buffer(1)]],
    uint vid [[vertex_id]])
{
    SurfaceVertexOut out;
    out.position = uniforms.mvpMatrix * float4(vertices[vid].position, 1.0);
    out.color = vertices[vid].color;
    out.normal = vertices[vid].normal;
    return out;
}

fragment float4 surface_fragment(
    SurfaceVertexOut in [[stage_in]],
    constant SurfaceUniforms& uniforms [[buffer(1)]])
{
    float3 N = normalize(in.normal);
    float3 L = uniforms.lightDirectionAndAmbient.xyz;
    float ambient = uniforms.lightDirectionAndAmbient.w;
    float NdotL = max(dot(N, L), 0.0);
    float lighting = ambient + (1.0 - ambient) * NdotL;
    return float4(in.color.rgb * lighting, in.color.a);
}
```

The CPU does all the interesting work — building vertices, computing normals, picking colours, animating heights. The shader is intentionally minimal: transform, light, draw.

## Swift mirror structs (exact byte layout)

```swift
import simd

/// Must match Metal's SurfaceVertexIn (48 bytes: 3·float3-aligned-as-float4 + float4).
struct SurfaceVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var color: SIMD4<Float>
}

/// Must match Metal's SurfaceUniforms (80 bytes).
struct SurfaceUniforms {
    var mvpMatrix: simd_float4x4
    var lightDirectionAndAmbient: SIMD4<Float>  // xyz = normalised dir, w = ambient
}
```

**Alignment rule (the bug everyone hits once):** Use **non-packed** `float3`/`float4` in Metal so the strides match Swift's `SIMD3<Float>` (16-byte aligned) and `SIMD4<Float>` (16-byte aligned). `packed_float3`/`packed_float4` give 4-byte alignment and a different stride — which produces silently garbled rendering, not a crash. If the surface looks scrambled, this is the first thing to check.

## Pipeline & MTKView setup

```swift
mtkView.device = device
mtkView.clearColor = MTLClearColor(red: 0.04, green: 0.04, blue: 0.08, alpha: 1.0)
mtkView.preferredFramesPerSecond = 60
mtkView.depthStencilPixelFormat = .depth32Float
mtkView.colorPixelFormat = .bgra8Unorm

let desc = MTLRenderPipelineDescriptor()
desc.vertexFunction = library.makeFunction(name: "surface_vertex")
desc.fragmentFunction = library.makeFunction(name: "surface_fragment")
desc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat
desc.colorAttachments[0].isBlendingEnabled = true
desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
desc.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
desc.depthAttachmentPixelFormat = .depth32Float

let depthDesc = MTLDepthStencilDescriptor()
depthDesc.depthCompareFunction = .less
depthDesc.isDepthWriteEnabled = true
let depthStencilState = device.makeDepthStencilState(descriptor: depthDesc)!
```

When encoding the draw call:

```swift
encoder.setRenderPipelineState(pipelineState)
encoder.setDepthStencilState(depthStencilState)
encoder.setFrontFacing(.counterClockwise)
encoder.setCullMode(.none)              // surfaces are viewed from above; back faces visible at edges
encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
encoder.setFragmentBuffer(uniformBuffer, offset: 0, index: 1)
encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
```

**`.cullMode(.none)`** is deliberate: the camera looks down at ~30° elevation, so the underside of folded ridges occasionally faces forward. Culling them gives ugly black flickers at peaks. The performance hit at these triangle counts is invisible.

**Depth format on every pipeline.** If your project has more than one pipeline (e.g. a 2D pass plus this 3D one), every pipeline descriptor must declare `depthAttachmentPixelFormat = .depth32Float` to match the MTKView, even if the 2D pipeline doesn't use depth testing. Mismatch is a crash on first draw.

## Camera math (proj * view, no model)

The reference apps use a standard right-handed look-at + perspective matrix and pre-multiply on the CPU each frame:

```swift
private func buildMVPMatrix() -> simd_float4x4 {
    let azRad = azimuth * .pi / 180.0
    let elRad = elevation * .pi / 180.0
    let camX = distance * cos(elRad) * sin(azRad)
    let camY = distance * sin(elRad)
    let camZ = distance * cos(elRad) * cos(azRad)
    let eye = SIMD3<Float>(camX, camY, camZ)
    let target = SIMD3<Float>(0, heightScale * 0.35, 0)  // look slightly above the floor
    let up = SIMD3<Float>(0, 1, 0)
    let view = lookAtMatrix(eye: eye, target: target, up: up)
    let proj = perspectiveMatrix(fovY: 50.0 * .pi / 180.0,
                                  aspect: max(0.2, aspectRatio),
                                  near: 0.1, far: 100.0)
    return proj * view
}

private func lookAtMatrix(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    var m = matrix_identity_float4x4
    m[0][0] = s.x; m[1][0] = s.y; m[2][0] = s.z
    m[0][1] = u.x; m[1][1] = u.y; m[2][1] = u.z
    m[0][2] = -f.x; m[1][2] = -f.y; m[2][2] = -f.z
    m[3][0] = -simd_dot(s, eye)
    m[3][1] = -simd_dot(u, eye)
    m[3][2] = simd_dot(f, eye)
    return m
}

private func perspectiveMatrix(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
    let y = 1.0 / tan(fovY / 2.0)
    let x = y / aspect
    let z = far / (near - far)
    var m = simd_float4x4(0)
    m[0][0] = x
    m[1][1] = y
    m[2][2] = z
    m[2][3] = -1.0
    m[3][2] = z * near
    return m
}
```

### Default camera framing

| Parameter | Value | Why |
|-----------|-------|-----|
| Azimuth | **40°** | Three-quarters view — both grid axes legible, ridges read as ridges. Pure 0° or 90° loses depth cues. |
| Elevation | **30°** (HeartMap) / **34°** (Spectrum) | Low enough to feel the topology; high enough to see all rows without back rows occluding front rows. |
| Distance | **5.2** (HeartMap) / **6.5** (Spectrum) | Tuned per-app so peaks at the corners don't clip the viewport. Push back if you see clipping. |
| FOV (Y) | **50°** | Slightly wider than the classic 45° — gives breathing room around the corners on phone aspect ratios. |
| Target Y | `heightScale * 0.35` | Look slightly above the floor so the surface centres in the frame, not the base plane. |

### Aspect-adaptive camera (Spectrum's twist)

When the surrounding UI animates in/out (a music browser, a slide-up panel) the Metal view's aspect ratio changes mid-animation. A hard threshold causes a jarring camera jump. The fix is to interpolate between two preset camera positions across an aspect-ratio range:

```swift
let t = max(0, min(1, (aspectRatio - 0.55) / (0.75 - 0.55)))
let azimuth = azNormal + t * (azCompact - azNormal)
let elevation = elNormal + t * (elCompact - elNormal)
let distance = dNormal + t * (dCompact - dNormal)
```

Use this *only* when the view actually resizes during the session. For a fixed-layout surface, lock the camera and lock it hard.

### Camera locked vs. orbit

Both apps eventually disabled their camera orbit. A slow ambient orbit looks beautiful in isolation but breaks any SwiftUI overlay that needs to project through the same MVP (axis labels, peak connectors, hover targets). A locked camera lets the SwiftUI side compute screen positions from a stable matrix once per layout pass instead of once per frame. **Default to locked.** If you want movement, animate the data, not the camera.

## Building the mesh

The unit cube is `[-1.05, 1.05]` on X and Z, `[0, heightScale]` on Y. The 1.05 (instead of 1.0) is so axis lines and tick marks at the edges aren't lost to the camera frustum. `heightScale = 1.1` lifts peaks slightly above the cube top so workout/loud-note ridges have presence against perspective foreshortening.

Two triangles per cell, **face normals** (not vertex normals — the surfaces are intentionally faceted; vertex normals smooth out the geometric story you're trying to tell):

```swift
for d in 0..<(rows - 1) {
    let z0 = zFor(d), z1 = zFor(d + 1)
    for b in 0..<(cols - 1) {
        let x0 = xFor(b), x1 = xFor(b + 1)

        let p00 = SIMD3<Float>(x0, h00 * heightScale, z0)
        let p01 = SIMD3<Float>(x1, h01 * heightScale, z0)
        let p10 = SIMD3<Float>(x0, h10 * heightScale, z1)
        let p11 = SIMD3<Float>(x1, h11 * heightScale, z1)

        // Face normal — same for both triangles of the cell so the lighting
        // is per-quad, not per-triangle. Reads as a faceted surface, not a
        // jagged one.
        let edge1 = p01 - p00
        let edge2 = p10 - p00
        var normal = simd_cross(edge2, edge1)
        let len = simd_length(normal)
        if len > 0 { normal /= len } else { normal = SIMD3<Float>(0, 1, 0) }

        // Triangle 1 + Triangle 2 sharing the (p01, p10) edge.
        vertices.append(SurfaceVertex(position: p00, normal: normal, color: c00))
        vertices.append(SurfaceVertex(position: p01, normal: normal, color: c01))
        vertices.append(SurfaceVertex(position: p10, normal: normal, color: c10))
        vertices.append(SurfaceVertex(position: p01, normal: normal, color: c01))
        vertices.append(SurfaceVertex(position: p11, normal: normal, color: c11))
        vertices.append(SurfaceVertex(position: p10, normal: normal, color: c10))
    }
}
```

**Cross-product order matters.** HeartMap uses `simd_cross(edge2, edge1)`; Spectrum uses `simd_cross(edge1, edge2)`. They produce opposite normals — and combined with each app's light direction, they happen to look right. If your surface comes out lit *darker* on top than underneath, swap the cross-product order.

## Animation: target vs. display fields

A surface that snaps to new data looks cheap. A surface that smoothly morphs feels alive. The pattern in both apps:

```swift
private var targetHeights: [[Float]] = []      // what we want to be
private var displayHeights: [[Float]] = []     // what we are right now
private var morphLerp: Float = 0.09            // ~330 ms half-life

// In draw():
for d in 0..<displayHeights.count {
    for b in 0..<displayHeights[d].count {
        let cur = displayHeights[d][b]
        let tgt = targetHeights[d][b]
        displayHeights[d][b] = cur + (tgt - cur) * morphLerp
    }
}
```

When new data arrives, set `targetHeights` only. Each frame interpolates one step. With `lerp = 0.09` at 60fps, ~330ms half-life — slow enough for the eye to track, fast enough not to feel sluggish.

For data sets where dimensions can change (different month lengths, different history depths), **pad to a fixed maximum** so the per-cell lerp always has matching slots. HeartMap pads every month to 31 day-rows; missing days have their data mask cleared but the slot exists.

### Decoupling colour from smoothed height

The single most important "stunning" trick from HeartMap. If you smooth the height field for visual flow *and* derive colour from the same smoothed field, brief peaks lose their colour:

```
A 150 bpm spike flanked by 60 bpm rest, after a [1,2,1]/4 blur,
becomes ~0.28 height — which maps to cyan-green on a fixed scale.
But 150 bpm should be red-orange.
```

Fix: keep two parallel fields. `displayHeights` is smoothed and drives mesh Y. `displayColorHeights` is **raw pre-smooth** and drives vertex colour. Both lerp toward their targets in lock-step so transitions stay coherent. Result: the geometry flows gently, but a 150 bpm bucket renders unmistakably 150-bpm-coloured.

This is a pattern, not a bug. Use it whenever colour carries meaning that smoothing would dilute.

## Smoothing — separable [1,2,1]/4, mask-aware

A two-pass separable blur is the right amount of smoothing — enough to flow, not so much that signal is lost. Two passes (horizontal then vertical) of `[1,2,1]/4` is equivalent to a 3×3 Gaussian-ish kernel for a fraction of the multiplies.

The non-obvious requirement: **mask-aware**. Empty cells must stay at the floor and must not pull populated neighbours down. The data/no-data boundary should remain crisp, not feathered:

```swift
static func smooth(heights: [[Float]], mask: [[Bool]]) -> [[Float]] {
    let rows = heights.count, cols = heights[0].count
    var pass1 = heights
    for d in 0..<rows {
        for b in 1..<(cols - 1) where mask[d][b] {
            let center = heights[d][b]
            let l = mask[d][b - 1] ? heights[d][b - 1] : center
            let r = mask[d][b + 1] ? heights[d][b + 1] : center
            pass1[d][b] = (l + 2 * center + r) * 0.25
        }
    }
    var pass2 = pass1
    for d in 1..<(rows - 1) {
        for b in 0..<cols where mask[d][b] {
            let center = pass1[d][b]
            let up = mask[d - 1][b] ? pass1[d - 1][b] : center
            let dn = mask[d + 1][b] ? pass1[d + 1][b] : center
            pass2[d][b] = (up + 2 * center + dn) * 0.25
        }
    }
    return pass2
}
```

When a neighbour is empty, fall back to the centre value rather than zero — that's what keeps the boundary crisp instead of producing a gentle slope down to nothing.

## Colour and lighting choices

### Lighting

Directional N·L plus an ambient floor — that's the entire fragment shader. Tunable parameters:

| Parameter | HeartMap | Spectrum | Why |
|-----------|----------|----------|-----|
| Light direction | `normalize(-0.4, 1.0, 0.35)` | `normalize(-0.5, 1.0, 0.3)` | Above-left, slightly forward. Casts visible shadow on the right of every ridge — reads as depth. |
| Ambient | **0.55** (HeartMap) / **0.5** (Spectrum) | — | High ambient floor (≥0.5) keeps shadowed faces visible. Below 0.4 and dark valleys become unreadable. |

Both apps use **face normals**, not vertex normals — see the mesh-building section. Vertex normals smooth out the very ridges you're trying to celebrate.

### Colour ramps

Two valid strategies, pick based on what your data means:

**1. Position-based (Spectrum's curve/surface modes).** Colour reflects *where* on the X axis the vertex is — frequency band → blue→cyan→green→yellow→red. Five-stop linear ramp over `t ∈ [0, 1]`. Good when X has its own meaning the user should track (which frequency? which day?).

**2. Height-based with a fixed scale (HeartMap).** Colour reflects *what* the value is, anchored to a domain-meaningful scale (40–190 bpm, 0–4000 steps). Critically: **don't auto-scale per frame**. A 170 bpm peak in January should look the same shade of red as a 170 bpm peak in May. Auto-scaled colour ramps lie — they make every dataset look equally dramatic. A fixed scale makes the slider a real comparison tool.

### The "no-data floor" pattern

If your grid can have empty cells, give them a **distinct colour** — not just "low value". HeartMap uses deep navy `SIMD4(0.04, 0.06, 0.18, 1)`, visually separate from the active gradient's resting blue. Combined with mask-aware smoothing keeping the boundary crisp, the result reads as "no reading" rather than "low reading", which matters for medical/meaningful data.

### Ridgelines (Spectrum's `surfaceLines` mode)

A wireframe-over-solid look that makes individual time slices easier to track. Draw a second set of thin quads along the top edge of each row, offset slightly above the surface (`+0.002` Y), with **1.3× colour boost** so they pop against the lit surface beneath:

```swift
let bc = Self.gradientColor(at: t) * SIMD4(1.3, 1.3, 1.3, 1.0)
// Then draw thin quads at (x, surfaceY + 0.002, z) along each row.
```

The `1.3×` deliberately exceeds 1.0, clamping bright at the GPU. Reads as "lit edges" without needing a separate emissive shader.

## Performance discipline

The whole point of GPU rendering is staying off the main thread's critical path. The two reference apps sustain 60fps with these rules:

- **Pre-allocate one large MTLBuffer at init** sized for the worst case (HeartMap: 200K vertices × 48 bytes ≈ 9.6 MB; Spectrum surface: 70K vertices). Never allocate buffers per-frame.
- **One draw call per frame.** Build all geometry — surface mesh, ridgelines, axis lines, tick marks — into the same buffer and issue one `drawPrimitives`. Multiple draw calls are not free at this scale.
- **Reserve vertex array capacity once.** `vertices.reserveCapacity((rows-1) * (cols-1) * 6 + 64)` — the `+ 64` covers axis decorations.
- **Don't `@Published` data the renderer reads at 60fps.** SwiftUI re-renders the entire view tree on every `@Published` change. The renderer should hold a `weak` reference to its data source and read directly. UI labels that need the same data can refresh from a 0.5s timer.
- **Per-cell work is the budget.** A 31×48 grid is 1488 cells × 6 vertices × 48 bytes = 428 KB to upload per frame. Trivial. A 128×128 grid is 6.3 MB — still fine. Past that, switch to instanced rendering or a vertex shader that reads heights from a texture.

## SwiftUI integration

Wrap the `MTKView` in a `UIViewRepresentable`. Don't try to layer SwiftUI views *inside* the Metal view — instead, overlay them on top and project through the renderer's MVP:

```swift
// In the renderer, expose a project() helper:
func project(_ point: SIMD3<Float>, viewSize: CGSize) -> CGPoint? {
    let mvp = buildMVPMatrix()
    let clip = mvp * SIMD4<Float>(point.x, point.y, point.z, 1)
    guard clip.w > 0.0001 else { return nil }
    let ndcX = clip.x / clip.w, ndcY = clip.y / clip.w
    let x = (CGFloat(ndcX) * 0.5 + 0.5) * viewSize.width
    let y = (1.0 - (CGFloat(ndcY) * 0.5 + 0.5)) * viewSize.height
    return CGPoint(x: x, y: y)
}

// Also expose a height-readback for spline endpoints landing on the surface:
func surfaceYAt(day d: Int, bucket b: Int) -> Float? { ... }
func surfaceTargetYAt(day d: Int, bucket b: Int) -> Float? { ... }  // FINAL value, not lerping
```

Now SwiftUI can place axis labels, tooltips, peak markers, or animated spline connectors at exact 3D points. **Spline tips that need to land on a peak across animations should read `surfaceTargetYAt` (the final value), not `surfaceYAt` (the currently-lerping value)** — otherwise mode/data changes leave the spline tip stuck near the floor while the mesh catches up.

Animated geometry on top of the surface — like HeartMap's peak connectors — works well as custom SwiftUI `Shape`s with `animatableData = AnimatablePair<Double, Double>(day, hour)`. SwiftUI interpolates the fractional cell coordinates; each intermediate `path(in:)` bilinearly samples the height field. The result is a marker that glides smoothly across the mesh instead of teleporting.

## Common gotchas

| Symptom | Cause | Fix |
|---------|-------|-----|
| Garbled/scrambled rendering on first run | Vertex struct stride mismatch | Use non-packed `float3`/`float4` in Metal so stride matches Swift's SIMD alignment |
| Crash on first draw with depth error | Pipeline missing `depthAttachmentPixelFormat` | Set `.depth32Float` on **every** pipeline descriptor that shares the MTKView |
| Bright peaks render as wrong colour | Smoothing-then-colouring | Decouple: smoothed field for geometry, raw field for colour |
| Hard pop on month/mode change | No interpolation | `targetHeights` + `displayHeights` + per-frame lerp at ~0.09 |
| Spline overlay teleports across mesh | Reading `displayHeights` mid-morph | Read `targetHeights` for final-position queries |
| 30fps instead of 60fps when data updates | `@Published` triggering view-tree rebuild | Renderer holds `weak` data ref, reads directly; refresh non-render UI from timer |
| Camera jumps when surrounding UI animates | Hard threshold on aspect ratio | Interpolate camera params across an aspect range |
| Black flickers at peak edges | `.cullMode(.back)` killing forward-facing back faces | Use `.cullMode(.none)` |
| SwiftUI overlay labels jitter | Camera orbiting | Lock camera; project once per layout, not per frame |
| Surface lit darker on top than underneath | Cross-product order vs. light direction | Swap `cross(edge1, edge2)` ↔ `cross(edge2, edge1)` |
| Data/no-data boundary feathers into fog | Naive smoothing crosses the mask | Mask-aware blur — empty neighbours fall back to centre value |
| Test for an unusual peak shape only fails on device | Simulator vs device aspect ratios differ | Always test camera framing on a real device, not just the simulator |

## Stunning vs. just-working — the small handful of decisions that mattered

If a future surface is going to feel *compelling*, not just functional, these are the calls that made the difference in the reference apps:

1. **Fixed colour scales, not auto-scaled.** A 170 BPM peak today should look identical to a 170 BPM peak six months ago. Auto-scale lies.
2. **Decouple smoothing from colour.** Smooth the geometry; colour the raw value. Brief peaks keep their identity.
3. **Distinct "no-data" colour.** Don't conflate "no reading" with "low reading" — give it its own deep, calm shade.
4. **Mask-aware smoothing.** Crisp data/no-data edges read as honest. Feathered edges read as wrong.
5. **Face normals, not vertex normals.** The faceting is the visual story.
6. **Lock the camera by default.** Surface drama comes from the data, not camera moves. Locked cameras let SwiftUI overlays project cleanly.
7. **High ambient floor (≥0.5).** Shadowed faces must remain visible — undertows of dark unreadable geometry kill the look.
8. **Subtle axis lines + tick marks at the front edge.** Architectural ground-plan aesthetic, not a 3D chart with full wire cube.
9. **Animate transitions, never snap.** ~300ms half-life on `displayHeights → targetHeights` lerp — slow enough to track, fast enough to feel responsive.
10. **One draw call per frame, one MTLBuffer pre-allocated.** Stay 60fps rock-solid; everything else compounds from there.

## Reference implementations

Both apps run on iPhone, both deploy via `xcodebuild`, both have unit-tested smoothing/colour logic. When in doubt:

- **HeartMap** (`~/appledev/heartmap/`) — the height-as-meaning case, with mode crossfade, fixed colour scale, and SwiftUI peak-connector overlays projecting through the renderer's MVP.
- **Spectrum** (`~/appledev/spectrum/`) — the time-streaming case, with circular-buffer history, aspect-adaptive camera, and an optional bright-ridgeline pass.

The accompanying `tutorial.html` files in each project describe the conversational journey that produced these patterns — read those for the *why* behind a non-obvious decision before changing it.

---

# HeartMap - Claude Code Developer Reference

## Overview

A 3D landscape of Apple Health activity data, plus a cardiovascular
health score derived from the same data. HeartMap reads up to two
years of history from HealthKit and presents it via two tabs:

- **Map tab** — the 3D surface. A segmented header toggle flips
  between **heart rate** (BPM as height, blue → red palette on a
  fixed 40–190 scale) and **step count** (summed steps per 30-min
  bucket as height, green → gold → amber on a fixed 0–4000 scale).
  Hours of the day run across the front axis, days of the month
  recede into the distance. A drag-scroll slider plus chevron
  buttons let the user walk through 24 months; two overlay panels
  explain what they're looking at; subtle spline connectors link
  each top-peak card to its exact (day, hour, value) point on the
  surface.
- **Health tab** — a month-navigable cardiovascular score. A
  circular gauge shows a 0–100 composite derived from the user's
  resting HR (compared to age-appropriate norms) and daily-step
  average (compared to evidence-based thresholds). Date of birth
  is persisted and editable from a gear-icon settings sheet. Not
  medical advice — a disclaimer footer makes that explicit.

The four skills referenced above carry the shared conventions:
`ios` (Swift / SwiftUI / MVVM, Xcode pbxproj editing, build verification,
simulator launch-arg testing), `healthkit` (actor-based service shape,
authorization, optimised fetching, three-phase load, demo fallback,
disk caching, entitlements + provisioning gotchas), `health` (clinical
interpretation — resting-HR scoring, step thresholds, AHA Life's
Essential 8 zones, age-adjusted scoring, "not medical advice" framing),
and `3dsurface` (the canonical Metal pipeline + mesh + camera + lighting
+ animation patterns extracted from this app and Spectrum).

## Architecture

### Data flow

```
HealthKit (per month)        ┐
  heartRate                  │
  workouts                   ├─► HealthKitService (actor)
  stepCount (30-min buckets) │        │
                             ┘        ▼
Demo generators              ───► HeartMapViewModel (@MainActor)
  DemoDataGenerator                   │  pre-computed grids
  DemoActivityGenerator               │  topPeaks per (month, mode)
  DemoStepGenerator                   │  dailyStepTotals
                                      ▼
                          GridCacheStore (plist cache, seeds warm launches)
                                      │
                                      ▼
                              currentSurface ─────────────────┐
                                      │                       │
                   ┌──────────────────┼────────────┬──────────┤
                   ▼                  ▼            ▼          ▼
             HeartMapMetalView  ScaleOverlay  ActivityOverlay  PeakConnectors
                   │                 (mode-     (mode-         (spline shapes
                   ▼                  aware      aware peak     animatable on
             HeartMapRenderer         scale)     cards)         peak change)
               │
               ├── smoothed heights → mesh vertex positions
               ├── RAW heights      → mesh vertex COLOURS
               └── per-frame mode crossfade (~400ms)
```

### Health tab scoring

The Health tab consumes the same per-month grid caches the Map tab
renders and turns them into a 0–100 cardiovascular score.

```
┌──────────────────┐      ┌──────────────────┐      ┌─────────────────┐
│  HeartRateGrid   │      │    StepGrid      │      │  DOB (AppStorage) │
│  (month N)       │      │  (month N)       │      │  "1965-10-30"   │
└────────┬─────────┘      └────────┬─────────┘      └────────┬────────┘
         │                         │                          │
         └──────────┬──────────────┴───────┬──────────────────┘
                    ▼                      ▼
         ┌──────────────────────────────────────────────┐
         │   HealthAnalyzer.analyze (pure function)     │
         │   ─ restingHeartRate: daily-min-bucket avg   │
         │   ─ averageDailySteps: populated-days mean   │
         │   ─ age at mid-month                         │
         │   ─ restingHeartRateScore(rhr, age) → 0–100  │
         │   ─ stepsScore(daily avg)          → 0–100   │
         └─────────────────────┬────────────────────────┘
                               ▼
                       MonthHealthScore
                       composite = 0.5 · rhr + 0.5 · steps
                       (falls back to steps-only if no HR)
                               ▼
                         HealthView gauge
```

Component scores use piecewise-linear ramps anchored to published
evidence (not to sample-specific percentiles — consistent across
months so the gauge answers "is this a healthy month?" not "is this
better than last?"):

- **Resting HR** (30% of composite) — Health eHeart age norms +
  Paris/Whitehall/Framingham 2024 mortality dose-response:
  - ≤60 bpm → 100 (elite)
  - 75 → 70 (fit / average shoulder)
  - 85 → 30 (elevated)
  - ≥95 → 0 (concerning, esp over 60)
  - ±2 bpm age shift: under-40s are more lenient, over-60s stricter.
- **Steps** (30%) — Lee 2019 (Lancet Public Health) + Mass General 2024:
  - ≤2,000 → 0–10 (sedentary)
  - 4,000 → 40 (mortality-reduction floor)
  - 7,500 → 100 (plateau — no extra benefit past here in meta-analysis)
- **Active minutes** (40%) — the AHA Life's Essential 8
  physical-activity component. Counts 30-min HR buckets whose average
  falls in Tanaka max-HR zones (moderate 50–70%, vigorous 70%+), sums
  across the month, converts to weekly average, then weekly-equivalent
  = moderate + 2 × vigorous per AHA's 75-vigorous-equals-150-moderate
  equivalence. Scored linearly 0 → 150 min/week (target = 100), caps
  past 150. Uses Tanaka formula `208 − 0.7 × age` for max HR (mean
  absolute error ~7 bpm, more accurate than `220 − age` across the
  adult range). Defaults to age 60 when DOB is unset.

### Three-phase data load

Per-month HK queries + disk cache give instant warm launches and
interactive response before all 24 months have fetched.

```
t=0ms   Phase 1 — CACHE SEED (sync)
          GridCacheStore reads per-month plists. If current month has
          a cached grid, publish currentSurface and set isLoading=false.
          User sees surface on frame 1.

t<500ms Phase 2 — CURRENT MONTH REFRESH
          Fetch workouts for full range (small query).
          Parallel fetch HR + bucketed steps for CURRENT month only.
          Build both grids off-main. Publish. Persist to cache.

        Phase 3 — OLDER MONTHS STREAM IN (background)
          Utility-priority detached task walks i=1..23.
          Each month: parallel HR + steps fetch, aggregate, publish
          to main actor, persist. Progress gauge ticks per mode.
```

### Key design decisions

- **DisplayMode is the surface's parameterisation**: an enum (`.heart`,
  `.steps`) that owns each mode's fixed scale endpoints AND its colour ramp
  function. The renderer's generic entry point is
  `setGrid(cells:daysInMonth:bucketsPerDay:scaleMin:scaleMax:mode:animated:)`.
  Convenience overloads `setGrid(_ grid: HeartRateGrid)` and
  `setGrid(_ grid: StepGrid)` just fill in the right constants. No data
  in the renderer knows "heart vs steps".
- **Fixed scales, not auto-stretch**: every month uses the same BPM (or
  steps) → colour mapping. A 170 bpm peak in January looks identical to
  a 170 bpm peak in May. Makes the slider a direct visual comparison
  across 24 months. Endpoints: 40–190 bpm for heart (red zone starts at
  150, pure red by 180); 0–4000 steps/30-min for steps (green walking at
  1000, gold at 3000, amber at 4000+).
- **Heart ramp breakpoints for a 60-year-old**: 150 bpm is orange-red
  (red zone starts), 140 is yellow. Tuned so the AHA's 85% max-HR
  threshold for the owner (~144) lands right at the yellow→red
  transition. Critical — with the original breakpoints 150 was yellow,
  which misrepresented actual workout intensity.
- **Raw height drives colour, smoothed height drives geometry**: the
  renderer keeps two parallel height fields. `displayHeights` is the
  smoothed `[1,2,1]/4` two-pass blur — used for mesh Y positions so the
  surface flows. `displayColorHeights` is the raw pre-smooth normalised
  value — used for per-vertex colour. Without this decoupling, an
  isolated 150 bpm spike (flanked by 60 bpm rest) gets blurred to
  ~height 0.28 and renders as cyan-green; with it, the colour stays
  orange-red even as the visible geometry gently humps. Both fields
  lerp toward targets in lock-step so month/mode transitions are smooth.
- **Peak connectors project to TARGET heights, not display heights**:
  `PeakConnectorShape` asks the renderer for `surfaceTargetYAt(day:,bucket:)`
  (the FINAL smoothed height) rather than `surfaceYAt(day:,bucket:)`
  (the currently-lerping display height). Otherwise a mode flip whose
  new rank-0 peak was a LOW cell in the old mode leaves the spline
  stuck at the base for ~1s while the mesh morphs upward. With target
  heights, the spline tip lands on the final peak position from frame
  one, and the surface rises to meet it.
- **Spline animation via Shape.animatableData**: the splines are custom
  SwiftUI `Shape`s (`PeakConnectorShape`, `PeakEndDotShape`) whose
  `animatableData` is `AnimatablePair(day, hour)`. When peaks change
  identity (new month or mode re-ranks days), SwiftUI interpolates
  `(day, hour)` continuously and each intermediate `path(in:)` call
  bilinearly samples the surface target-height field, so the dot
  glides smoothly across the mesh instead of teleporting.
- **Anchors keyed by rank, not dayOfMonth**: the `PeakAnchorsKey`
  PreferenceKey reports each row's icon-centre position keyed by
  `rank` (0 = top card, 1 = middle, 2 = bottom). Rank slots are stable
  across month/mode flips, so the spline's *start* point doesn't jump
  when peaks change — only the end point moves, and that motion is
  the thing we actually want to animate.
- **Mode crossfade separate from height morph**: on toggle flip the
  renderer captures `previousMode`, resets `modeTransition = 0`, and
  ticks it toward 1 over ~400ms. Per-vertex colour becomes
  `lerp(color(previousMode, h), color(activeMode, h), modeTransition)`.
  Height morph runs on its own 0.09/frame exponential lerp. Together
  they make the flip read as one smooth transition.
- **Fixed 31-row grid**: every month's target heights are stored in a
  31×48 array. Shorter months (Feb, April, etc.) pad the unused rows
  with the data mask cleared. Stable mesh dimensions mean the per-cell
  lerp `displayHeights → targetHeights` has matching slots to
  interpolate between across month changes.
- **Mask-aware smoothing**: the `[1,2,1]/4` blur only pulls from
  populated neighbours. Empty cells stay at the floor so the
  data/no-data boundary remains crisp instead of feathering.
- **Distinct "no data" colour**: empty cells render in a deep navy
  `#0a0f2e`, distinct from any legitimate low-value colour in either
  palette. Visually reads as "no reading" rather than "low reading".
- **Disk cache keyed by monthsBack + mode**: plist-encoded per-month
  grids in `~/Library/Caches/HeartMap/v1/{heart,steps}-N.json`. The
  schema version (`v1`) is part of the directory path, so bumping it
  invalidates all old files. JSONEncoder with
  `nonConformingFloatEncodingStrategy` handles the `±∞` sentinels that
  empty grids use (`minBpm > maxBpm` == empty).
- **Single draw call per frame**: all vertices — surface + axis lines
  + tick marks — are written into one pre-allocated 200k-slot
  MTLBuffer and drawn with one `drawPrimitives` call. No per-frame
  allocation in the hot path.
- **Camera locked (no orbit)**: `azimuth 40°, elevation 30°, distance
  5.2, fovY 50°`. Fixed so the SwiftUI `AxisLabels` and
  `PeakConnectors` overlays can project through the renderer's static
  MVP without jitter.
- **CLI args for scripted validation**: `-export heart-grid N`,
  `-export steps-grid N`, `-export peaks heart|steps N`, `-export all
  N` run synchronously in `HeartMapApp.init()`, emit a single JSON
  document bracketed by `<<<HEARTMAP-EXPORT-BEGIN`/`HEARTMAP-EXPORT-END>>>`
  markers, then `exit(0)` before the UI appears.
- **Health score pipeline is pure**: `HealthAnalyzer` takes grids +
  DOB + monthAnchor, emits a `MonthHealthScore`. No HealthKit, no
  SwiftUI, no globals — cheap to recompute on every month-slider tick
  from the already-cached grids (no separate cache layer needed for
  the scores themselves).
- **30/30/40 composite with steps-only fallback**: when a month has no
  HR data (Apple Watch in a drawer), both the RHR component and the
  active-minutes component collapse to zero, so the composite
  downgrades to the step score alone. Otherwise users would see
  spurious low-score months dragging down their trend. Active minutes
  gets the 40% share because it's the AHA Life's Essential 8
  physical-activity component — the single most evidence-backed
  driver of cardiovascular health we can measure here.
- **RHR proxy via daily minimum bucket**: for each day we take the
  lowest populated 30-min bucket as that day's resting heart rate,
  then average across populated days. Good enough for a monthly
  aggregate given the 30-min granularity; matches Apple Health's own
  RHR calculation closely enough that the numbers feel familiar.
- **Age calculated at mid-month**: uses `monthAnchor + 14 days` so a
  birthday falling mid-month doesn't flip the age mid-way. Small
  detail that prevents weird RHR-score discontinuities.
- **Gauge arc = band colour, rail = full spectrum**: the arc itself is
  a SOLID colour matching the score's qualitative band (red/orange/
  yellow/green/teal), so the arc colour directly answers "what kind
  of score is this?". The rail behind shows the full 0→100 spectrum
  at low opacity so the scale is always visible. Tip labels "0" and
  "100" anchor the meaning. Empirically SwiftUI's AngularGradient
  paints stop-0.0 at the "100" tip when the circle is rotated 126°,
  so the rail stops are reversed (teal at 0.0, red at 1.0) to land
  the right colours at the right tips.

## Project structure

```
HeartMap/
├── HeartMap.xcodeproj/
├── CLAUDE.md                       ← this file
├── README.md
├── architecture.html
├── tutorial.html
├── deploy.sh                       # ./deploy.sh | ./deploy.sh sim
├── generate_icons.py
├── heartmap-bpm.png                # Heart-rate surface screenshot
├── heartmap-steps.png              # Step-count surface screenshot
├── heartmap-score.png              # Health tab screenshot
├── HeartMap/
│   ├── App/
│   │   ├── HeartMapApp.swift       # @main + ExportRunner (CLI JSON export)
│   │   └── ContentView.swift       # Header (title + splines toggle + mode toggle)
│   │                               # + Metal + connectors + overlays + slider row
│   │                               # + footer. Parses launch args.
│   ├── Models/
│   │   ├── DisplayMode.swift       # .heart/.steps enum: scaleMin, scaleMax,
│   │   │                           # heartColor(), stepsColor(), userDefaultsKey
│   │   ├── HeartRateData.swift     # HeartRateSample, HeartRateGrid (Codable),
│   │   │                           # WorkoutSession, DayActivity (generic
│   │   │                           # across modes via .peakValue + .mode),
│   │   │                           # HeartRateAggregator, ActivityCorrelator
│   │   ├── StepData.swift          # StepSample, StepGrid (Codable),
│   │   │                           # StepAggregator (SUMMING not averaging),
│   │   │                           # StepActivityCorrelator
│   │   └── HealthScore.swift       # MonthHealthScore + HealthAnalyzer
│   │                               # pure functions; piecewise-linear
│   │                               # RHR and step score mappings;
│   │                               # ScoreBand enum for gauge colouring
│   ├── Services/
│   │   ├── HealthKitService.swift  # Actor. fetchSamples, fetchWorkouts,
│   │   │                           # fetchDailySteps, fetchBucketedSteps
│   │   │                           # (30-min intervals via HKStatisticsCollectionQuery)
│   │   ├── DemoDataGenerator.swift # DemoDataGenerator (HR), DemoActivityGenerator
│   │   │                           # (workouts), DemoStepGenerator (step buckets
│   │   │                           # correlated with workouts)
│   │   └── GridCacheStore.swift    # JSON plist cache in caches/HeartMap/v1/
│   ├── ViewModels/
│   │   └── HeartMapViewModel.swift # Dual 24-month grid caches + persisted
│   │                               # display mode + three-phase reload
│   ├── Views/
│   │   ├── HeartMapMetalView.swift # UIViewRepresentable bridge
│   │   ├── MonthSlider.swift       # Drag-scroll with haptics
│   │   ├── ModeToggle.swift        # Heart / Steps segmented pill
│   │   ├── ScaleOverlay.swift      # Top-left: mode-aware scale + gauge
│   │   ├── ActivityOverlay.swift   # Top-right: icon-left peak rows, reports
│   │   │                           # rank-keyed anchors via PeakAnchorsKey
│   │   ├── AxisLabels.swift        # Hour/day labels projected via renderer
│   │   ├── SharedUI.swift          # Shared view atoms: panelBackground(),
│   │   │                           # NavChevronButton, triggerLightHaptic(),
│   │   │                           # DisplayMode.accentGradient* — hoisted
│   │   │                           # from duplication across 4+ call sites.
│   │   ├── PeakConnectors.swift    # Animatable splines + end dots. Lands
│   │   │                           # on target heights; AnimatablePair(day, hour)
│   │   │                           # for month/mode transitions.
│   │   ├── HealthView.swift        # Health tab: gauge + header + component
│   │   │                           # cards (or expanded efficiency scatter)
│   │   │                           # + month slider + disclaimer.
│   │   ├── HREfficiencyScatter.swift # Tap-to-expand detail: HR vs
│   │   │                           # steps/30min scatter + best-fit line,
│   │   │                           # shows "BPM per 1,000 steps" slope.
│   │   ├── HealthGauge.swift       # Circular 0–100 score gauge. Solid
│   │   │                           # band-colour arc over a full-spectrum rail,
│   │   │                           # tip labels "0" / "100".
│   │   ├── AppTabBar.swift         # Map / Health bottom tab bar.
│   │   └── DOBSettingsSheet.swift  # DatePicker sheet, persisted via
│   │                               # @AppStorage("heartmap.dob") ISO string.
│   ├── Rendering/
│   │   ├── HeartMapRenderer.swift  # Mesh build (positions from smoothed,
│   │   │                           # colour from raw), mask-aware smoothing,
│   │   │                           # mode-aware ramp with crossfade,
│   │   │                           # camera, project() helper,
│   │   │                           # surfaceYAt, surfaceTargetYAt
│   │   └── Shaders.metal           # surface_vertex + surface_fragment
│   ├── Assets.xcassets/            # Three icon variants (light/dark/tinted)
│   ├── Info.plist                  # NSHealthShareUsageDescription
│   └── HeartMap.entitlements       # com.apple.developer.healthkit
└── HeartMapTests/
    └── HeartMapTests.swift         # 73 pure-logic tests
```

## UI chrome

- **App-level tabs**: Map / Health bottom tab bar (`AppTabBar`)
  replaces the old plain footer. Tabs swap the main content but share
  the same `HeartMapViewModel` — including `monthIndex` — so scrolling
  a month in one tab selects the same month in the other.
- **Map tab header**: title + range text on the left (three-letter
  month abbreviation `MMM yyyy` so the title is a constant width
  across the calendar — no shrink-to-fit, no adjacent controls
  sliding), then the splines-toggle circular button, then the
  Heart/Steps segmented pill. `.fixedSize()` on the two controls so
  the title gets maxWidth infinity.
- **Health tab header**: month abbreviation, age subtitle ("Age 60 ·
  cardiovascular snapshot" once DOB is set, "Set your date of birth
  to personalise" if not), then a circular gear button that opens
  the DOB settings sheet.
- **Health tab content**: `HealthGauge` (circular 0–100 gauge with a
  band-coloured foreground arc + faint full-spectrum rail + "0"/"100"
  tip labels), three component cards (RESTING HR · DAILY STEPS ·
  ACTIVE MIN — the last tap-to-expands into `HREfficiencyScatter`),
  the shared month slider flanked by chevron buttons, and a
  disclaimer footnote.
- **Shared visual atoms in `SharedUI.swift`**: one
  `panelBackground(cornerRadius:)` function (used by ActivityOverlay,
  ScaleOverlay, HealthView component cards, HREfficiencyScatter); one
  `NavChevronButton` (used on the Map and Health slider rows); one
  `triggerLightHaptic()` helper (replaces five `UIImpactFeedbackGenerator`
  instantiations); three `DisplayMode.accentGradient*` extensions
  consumed by ModeToggle, ActivityOverlay icons, ScaleOverlay progress
  bar, and PeakConnectors. Changing a panel corner radius or mode tint
  now lives in one place instead of four.
- **Named magic numbers**: `HeartMapRenderer.meshRows` (31 — the fixed
  month grid height) replaces three hard-coded `31`s. `HealthGauge`
  hoists `arcTrimFraction` / `arcStartRotationDegrees` / `arcLineWidth`
  to class-level properties. `HREfficiencyScatter`'s chart paddings are
  named fields. Each named constant comes with a comment explaining
  WHY the value was chosen (not just what it is).

- **Efficiency scatter detail**: tapping the Active Min card replaces
  the cards row with a scatter plot of every active 30-min bucket in
  the current month: X = steps/bucket, Y = BPM. Least-squares best-fit
  line shows the slope as "BPM per 1,000 steps" — a direct proxy for
  cardiovascular fitness (lower is fitter). Dots are coloured by the
  heart ramp. Close button (X) collapses back to the cards. Launch
  arg `-efficiency` seeds it open for screenshot automation.
- **DOB sheet**: `NavigationStack` with a wheel `DatePicker`
  (1905–2016 range), a "Profile" title, Cancel / Save toolbar. Loaded
  with 30 Oct 1965 as a sensible default on first open. Disclaimer
  card in the sheet reiterates that this is informational.
- **Splines toggle**: circular icon button, `point.topleft.down.to.point.bottomright.curvepath`
  SF symbol. Tap toggles `@AppStorage("heartmap.showConnectors")` with
  `.easeInOut(duration: 0.2)` fade on the connectors. Dimmed (opacity 0.3
  icon, 0.05 fill) when off.
- **Mode toggle**: two segments, each with SF symbol + short title.
  Active segment uses a mode-coloured gradient (pink→orange for heart,
  green→gold for steps). Light haptic on switch. Persisted via
  `UserDefaults.standard` under `DisplayMode.userDefaultsKey`.
- **Month nav**: chevron left (older) and chevron right (newer)
  circular buttons flanking the `MonthSlider`. Disabled at extremes.
- **Two overlays**: top-left `ScaleOverlay` shows the mode's range + fixed-scale
  colour bar + time-of-day + a `LOADING N/24` progress gauge (only when
  loading). Top-right `ActivityOverlay` shows the top-3 peak cards:
  icon on the left, value+unit+workout+daily-step-total text on the right.

## Rendering details

### Mesh layout

- Cube: X ∈ [-1.05, 1.05] across hour buckets (48 for 30-min slots),
  Z ∈ [-1.05, 1.05] across days (oldest at zMin, newest at zMax).
- Y = height × `heightScale` (1.1).
- Two triangles per (day, bucket) cell. Normal = cross product of the
  two edges of triangle 1 for per-triangle shading.
- Axis lines along the front edge (zMax) for hours and right edge (xMax)
  for days. Tick marks project outward so SwiftUI labels sit beside them.

### Smoothing

Separable `[1, 2, 1] / 4` blur, two passes (horizontal then vertical).
Mask-aware: only pulls from populated neighbours; falls back to the
centre value at the data/no-data boundary.

### Colour ramps (see DisplayMode.swift for exact breakpoints)

Heart (40–190 bpm normalised):
- 40 → deep blue
- 70 → cyan-blue
- 100 → cyan
- 120 → green
- 140 → yellow
- 150 → orange-red (red zone starts)
- 180 → deep red
- 190 → pure red

Steps (0–4000 per 30-min bucket):
- 0 → deep forest
- 250 → teal-green
- 1000 → walking green
- 2000 → lime
- 3000 → gold
- 4000+ → amber

No-data colour (both modes): deep navy `#0a0f2e`.

## Launch arguments

| Flag | Purpose |
|------|---------|
| `-mode demo` | Force demo data generators (keep persisted view mode) |
| `-mode heart` | Override persisted mode to heart |
| `-mode steps` | Override persisted mode to steps |
| `-mode demo-heart` | Demo data + heart view |
| `-mode demo-steps` | Demo data + steps view |
| `-tab health` | Start on the Health tab (default: `map`) |
| `-tab map` | Start on the Map tab (explicit default) |
| `-month N` | Open at month N back (0 = current, max 23) |
| `-efficiency` | Seed the Health tab with the scatter expanded (for snapshots) |
| `-export heart-grid N` | Dump heart grid for month N as JSON to stdout |
| `-export steps-grid N` | Dump step grid for month N |
| `-export peaks heart N` / `-export peaks steps N` | Top-3 peaks as JSON |
| `-export all N` | Grids + peaks for both modes, month N |

Export runs synchronously in `HeartMapApp.init()`, emits bracketed JSON
(`<<<HEARTMAP-EXPORT-BEGIN` / `HEARTMAP-EXPORT-END>>>`), then `exit(0)`.
Demo data only — simulator doesn't have HealthKit data.

## Testing

91 pure-logic Swift Testing tests, ~1 s total:

- **HR aggregator** — minute-of-day bucketing, multi-sample averaging,
  range filtering, custom bucket counts, empty grids
- **Step aggregator** — 30-min bucket SUMMING, month filtering, custom
  bucket counts, empty input, daily-total derivation
- **Demo generators** — determinism for fixed seeds, plausible ranges,
  workout-driven bucket spikes
- **Activity correlators** (both) — workout-to-peak matching by midpoint
  distance, daily-total attachment, ignoring out-of-day workouts,
  top-N ordering, empty inputs, days-with-no-data filtering,
  grid-sum fallback
- **Colour ramps** — fixed-scale endpoints for both modes, orange at
  150 bpm, yellow at 140 bpm, green at 1000 steps, lime at 2000, gold
  at 3000, clamping, no-data distinct from either floor
- **DisplayMode** — scale endpoints are fixed; round-trips through rawValue
- **Renderer smoothing** — spike flattening, empty rows untouched,
  data/no-data boundary preservation
- **GridCacheStore** — heart + step grid plist round-trip, missing
  entries return nil, `clear()` removes files, empty grids tolerate
  the JSON `±∞` sentinel strategy
- **ViewModel** — mode flip persists through UserDefaults, `initialMode`
  overrides persisted value, end-to-end demo load populates both modes
- **Health scoring** — RHR score piecewise-linear boundaries (60/75/85/95),
  monotonically decreasing in RHR, age shift makes under-40s lenient and
  over-60s stricter, missing-input handling; steps score boundaries
  (2000/4000/7500), monotonically increasing, negative input clamps to 0;
  RHR extraction picks daily minimum and skips empty days; average daily
  steps counts only days with data; end-to-end analyze produces expected
  composite from known inputs; falls back to steps-only when HR missing;
  returns nil only when BOTH grids missing; handles missing DOB gracefully;
  age calculated at mid-month anchor; score band mapping to labels;
  Tanaka max-HR formula correctness + nil-age default; zone boundaries
  for different ages; moderate/vigorous minute counting from grid; per-week
  conversion handles month-length (30 vs 28 days); weekly equivalent
  doubles vigorous per AHA; active-minutes score reaches 100 at target +
  caps + clamps negative; monotonic in weekly minutes;
  `efficiencyPoints` extraction requires both streams + active threshold +
  same-shape grids; `linearRegression` recovers known slopes + returns nil
  for too few points or vertical-line data + realistic-scatter slope lands
  in plausible range

Run: `xcodebuild -project HeartMap.xcodeproj -scheme HeartMap -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test CODE_SIGNING_ALLOWED=NO`

## Deployment

- **Device** (preferred): `./run_phone.sh` — matches the convention used
  across every appledev project. Forwards trailing args to the app's
  launch-arg parser (e.g. `./run_phone.sh -mode demo`).
- **Device** (legacy alias): `./deploy.sh` — same device flow as
  `run_phone.sh`. Kept because the README and earlier docs reference it.
- **Simulator**: `./deploy.sh sim` — unsigned build, auto-forces `-mode demo`
  so HealthKit absence doesn't matter. Trailing args after `sim` are
  appended to the launch command (e.g. `./deploy.sh sim -mode heart`).
- Both scripts use `id=$IPHONE_BUILD_ID` + `-allowProvisioningUpdates` +
  `DEVELOPMENT_TEAM=$APPLE_TEAM_ID` for device builds — the bare
  `name="…iPhone…"` destination form silently produces an unsigned .app
  that fails to install. HealthKit-bearing bundles can't use wildcard
  provisioning profiles, so the explicit App ID + capability registration
  via `-allowProvisioningUpdates` is required at least on first run.

## Publishing to GitHub + the dev pages

`./update-for-web.sh` is a thin wrapper around the shared core at
`~/appledev/tools/update-for-web-core.sh`. It does:

1. rsync to `~/dev/git/heartmap` (the local clone of the GitHub repo)
2. copy `architecture.html`, `tutorial.html`, and the three hero
   screenshots to `~/${DEPLOY_HOST}-azure/wwwroot/dev/heartmap/`
3. assemble the published `CLAUDE.md` from the four skill `@`-refs at
   the top of this file plus the project-specific content below them
4. rewrite README image / HTML links to the dev-pages URL.

Improvements to the shared core land once and benefit every project.

## Local / service gotchas

- **HealthKit read permission is write-only-visible**: the API's
  `authorizationStatus(for:)` only reports sharing (write) status. Read
  permission can't be directly queried — you have to fetch and check
  emptiness. `HeartMapViewModel.reload()` falls back to demo if *and only
  if* both the current month's HR and steps fetches return empty, so a
  user with real data but a denied read permission sees demo instead of
  a hard-failed blank.
- **`HKStatisticsCollectionQuery` with 30-min intervals over 24 months
  is ~35k buckets** — still server-side aggregation, but slow on first
  run. The disk cache in `GridCacheStore` avoids paying this on every
  launch.
- **PropertyListEncoder doesn't round-trip `[[Double?]]`** — hence the
  cache uses JSONEncoder with the `nonConformingFloatEncodingStrategy`
  strategy to handle the `±∞` sentinel that `HeartRateGrid.isEmpty` uses
  (`minBpm > maxBpm`).
- **Deploy.sh uses UTF-8 ellipses next to bare `$VAR`** — in some locales
  bash treats the ellipsis bytes as part of the variable name. All
  references are braced `${VAR}...` to be safe.
- **Wildcard provisioning profiles never include HealthKit** — first
  device deploy needs Xcode signed in + `-allowProvisioningUpdates`.

## Future directions

Things we've considered but not (yet) built:
- Tap-to-inspect a specific cell (day, hour, BPM, source app)
- Ridgeline overlay tracing the daily peak across the depth axis
- Configurable bucket resolution (24 / 48 / 96)
- Lock Screen complication with today's resting / peak
- Cross-month trends panel
