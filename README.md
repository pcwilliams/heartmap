# HeartMap

A 3D landscape of your Apple Health activity, plus a cardiovascular
health score derived from the same data. Two tabs:

- **Map** — HeartMap reads up to two years of HealthKit history and
  renders it as a Metal-shaded surface. A segmented header toggle
  flips between **heart rate** (BPM as height, blue → red on a fixed
  40–190 scale) and **step count** (summed steps per 30-min bucket as
  height, green → gold → amber on a fixed 0–4000 scale). Hours of
  the day run across the front axis, days of the month recede into
  the distance. Drag-scroll slider plus chevron buttons for 24
  months of history; subtle spline connectors link each top-peak
  card in the activity overlay to its exact (day, hour, value)
  point on the surface.
- **Health** — a month-navigable cardiovascular snapshot. A
  circular gauge shows a 0–100 composite **Heart Score**
  computed from your resting heart rate (compared to age-appropriate
  norms) and your daily-step average (compared to evidence-based
  thresholds). Gear icon opens a DOB settings sheet; the same month
  slider scrubs back through history. Informational, not medical
  advice — disclaimer in-app.

<p align="center">
  <img src="heartmap-bpm.png" alt="Heart rate surface" width="30%">
  <img src="heartmap-steps.png" alt="Step count surface" width="30%">
  <img src="heartmap-score.png" alt="Heart Score with efficiency scatter" width="30%">
</p>
<p align="center"><em>Left: heart rate surface, April 2025 (peaks 158 / 155 / 150 bpm). Centre: step count surface, June 2025 (peaks 3,643 / 3,154 / 3,003 steps per 30-min). Right: Heart Score pane with the cardiovascular-efficiency scatter expanded — 9 bpm per 1,000 steps, composite score 91.</em></p>

## Features

### Health tab (the Heart Score)

- **0–100 composite** computed monthly from three components:
  - **Resting HR** (30%) — average of each day's lowest 30-min
    bucket, scored against age-appropriate norms from the Health eHeart
    study and the Paris/Whitehall/Framingham mortality meta-analyses.
    ≤60 bpm → 100 (elite); 75 → 70; 85 → 30; ≥95 → 0. Under-40 and
    over-60 get a ±2 bpm age shift.
  - **Daily steps** (30%) — average across populated days (empty days
    don't dilute), scored against Lee 2019 (7,500/day plateau) and
    Mass General 2024 (4,000/day floor). ≤2,000 → 0–10; 4,000 → 40;
    7,500+ → 100.
  - **Active minutes** (40%) — the AHA Life's Essential 8
    physical-activity component. Counts 30-min HR buckets whose
    average falls in Tanaka max-HR zones (moderate 50–70%, vigorous
    70%+), sums across the month, converts to weekly average, takes
    weekly-equivalent = moderate + 2×vigorous, and scores linearly
    against the 150 min/week AHA target. Tanaka formula
    `208 − 0.7 × age` (mean absolute error ~7 bpm, more accurate than
    `220 − age` across the adult range).
  - **Fallback**: when a month has no HR data, both the RHR and
    active-minutes components collapse and the composite falls back
    to the steps score alone.
- **Circular gauge** — faint 0–100 spectrum rail + solid band-coloured
  arc (red → orange → yellow → green → teal) + "0" and "100" tip
  labels. The arc's colour and the band label underneath ("Good",
  "Excellent", etc.) both answer "what kind of score is this?".
- **DOB settings sheet** — tap the gear. Wheel `DatePicker`, persisted
  via `@AppStorage("heartmap.dob")`. Editable any time.
- **Month slider + chevrons** — same navigation as the Map tab, so
  history scrubbing is consistent across both tabs and the monthIndex
  stays in sync.
- **Three component cards** — "RESTING HR · 54 bpm · Athletic range",
  "DAILY STEPS · 11,458 avg · Meeting plateau", and
  "ACTIVE MIN · 142 min/wk · Meeting AHA target", each with a mini
  linear scorebar that shows its contribution to the composite.
- **Cardiovascular efficiency detail** — tap the ACTIVE MIN card
  to expand a scatter plot of every active 30-min bucket in the
  month: X = steps, Y = BPM, dots coloured by the heart ramp, with
  a least-squares best-fit line cutting through. Headline number is
  the slope expressed as "BPM per 1,000 steps" — the cardiovascular
  "cost" of exertion. Lower slope = fitter heart. Scroll the month
  slider and watch the number trend; a sustained decline over months
  is what improving fitness looks like.
- **Disclaimer** — the score is informational, not medical advice.

### Map tab features

- **Two modes, one surface.** Segmented toggle in the header flips
  between Heart (BPM) and Steps (30-min step totals). Each mode has
  its own fixed colour scale and palette; heights and colours
  crossfade smoothly between them (~400 ms). Selected mode persists
  across launches via `UserDefaults`.
- **3D Metal surface, single draw call, 60 fps.** All geometry —
  surface mesh, axis lines, tick marks — is batched into one
  pre-allocated vertex buffer and drawn in a single `drawPrimitives`
  call per frame. No per-frame allocation in the hot path.
- **Fixed colour scales.** Every month uses the same value → colour
  mapping, so a 170 bpm peak in January looks identical to a 170 bpm
  peak in May. Makes the slider a direct visual comparison across
  24 months of history.
- **Heart ramp tuned for a 60-year-old.** 150 bpm is orange-red (red
  zone starts), 140 is yellow, 180+ is pure red. The AHA's 85%
  max-HR threshold for the owner (~144) lands right at the
  yellow→red transition.
- **Decoupled colour and shape.** A brief 150 bpm spike gets
  smoothed visually into a gentle hump (so the surface flows), but
  its colour comes from the *raw* pre-smooth height field — so the
  ridge stays orange-red even where the geometry is rounded off.
  Without this, isolated peaks would render as cyan-green because
  the `[1, 2, 1]/4` two-pass blur halves their height.
- **Spline connectors** link each top-3 peak card in the activity
  overlay to its exact point on the 3D surface. Custom SwiftUI
  `Shape`s with `AnimatablePair(day, hour)` as animatable data, so
  when peaks change (new month or mode re-ranking) the tip glides
  smoothly across the mesh rather than teleporting. The spline
  lands on the *target* smoothed height so it always sits on the
  final peak — the mesh rises to meet it during morphs.
- **Persisted splines toggle.** A small circular button in the header
  flips `@AppStorage("heartmap.showConnectors")` with a light haptic.
  Dimmed icon + low-opacity fill when off. Opinions on whether they
  help or clutter differ, so the choice is yours to persist.
- **Three-phase data load.** (1) Disk cache seeds instantly from
  last session's plists; warm launches show the surface on frame
  one. (2) A fresh HK query runs for the *current month only* and
  republishes both grids (~few hundred ms). (3) Older months stream
  in sequentially on a background task — each month a short parallel
  HR + bucketed-steps fetch, aggregate, publish, cache. The progress
  gauge in the overlay tracks the active mode.
- **Month nav chevrons** flanking the slider step one month at a
  time with haptic feedback. Auto-disabled at the ends of the
  24-month window.
- **Constant-width header title.** Three-letter month abbreviation
  (`Dec 2025`, `Apr 2026`) so adjacent controls never slide as the
  user scrolls through the calendar.
- **Distinct "no data" floor.** Empty cells render in a deep navy
  `#0a0f2e`, visually separate from any legitimate low-value colour
  in either palette. The smoothing kernel is mask-aware and refuses
  to bleed populated heights into empty cells.
- **Front-edge axis labels** along the front (hours 0, 6, 12, 18,
  24) and right (days 1, 6, 11, 16, 21, 26, 31) edges, pinned to
  the cube corners via the renderer's own `project()` function.
  Capped at the real month length.
- **Activity correlation overlay.** Top-right panel shows the
  month's top-3 peaks, each with the workout whose midpoint is
  closest to the peak hour, plus the day's total step count for
  context. Icon on the left (spline anchor), text on the right.
- **Demo mode.** When HealthKit returns nothing (simulator, denied
  permission, fresh device) HeartMap auto-falls back to deterministic
  demo generators that produce HR samples, workouts, and 30-min step
  buckets — all mutually consistent so the two views tell the same
  story.

## Tech stack

- Swift 5, SwiftUI, iOS 17+, MVVM
- HealthKit (heart rate, workouts, step count — read-only, all in a
  single combined authorization prompt)
- Metal + MetalKit for the 3D surface
- Swift Testing for 55 pure-logic unit tests
- Zero external dependencies

## Project layout

```
HeartMap/
├── App/
│   ├── HeartMapApp.swift          # @main + ExportRunner (CLI JSON export)
│   └── ContentView.swift          # Root view + launch-arg parsing
├── Models/
│   ├── DisplayMode.swift          # .heart/.steps enum: fixed scale + ramp
│   ├── HeartRateData.swift        # HeartRateSample, HeartRateGrid (Codable),
│   │                              # WorkoutSession, DayActivity (mode-aware),
│   │                              # Aggregator, ActivityCorrelator
│   ├── StepData.swift             # StepSample, StepGrid (Codable),
│   │                              # StepAggregator (summing),
│   │                              # StepActivityCorrelator
│   └── HealthScore.swift          # MonthHealthScore struct + HealthAnalyzer
│                                  # pure functions: RHR/steps score mappings,
│                                  # ScoreBand enum for gauge colouring
├── Services/
│   ├── HealthKitService.swift     # Actor — HR + workouts + daily steps
│   │                              # + fetchBucketedSteps (30-min intervals)
│   ├── DemoDataGenerator.swift    # Deterministic synthetic HR + workouts
│   │                              # + DemoStepGenerator (30-min buckets
│   │                              # driven by the workout schedule)
│   └── GridCacheStore.swift       # JSON plist cache per-(mode, monthsBack)
│                                  # with ±∞-sentinel strategy for empty grids
├── ViewModels/
│   └── HeartMapViewModel.swift    # Dual 24-month grid caches,
│                                  # persisted display mode, three-phase load
├── Views/
│   ├── HeartMapMetalView.swift    # SwiftUI ↔ MTKView bridge
│   ├── MonthSlider.swift          # Drag-scroll slider with haptics
│   ├── ModeToggle.swift           # Heart / Steps segmented pill
│   ├── ScaleOverlay.swift         # Top-left: mode-aware colour scale + gauge
│   ├── ActivityOverlay.swift      # Top-right: icon-left peak rows
│   ├── AxisLabels.swift           # Numeric labels projected to cube edges
│   ├── PeakConnectors.swift       # Animatable spline shapes + end dots
│   ├── HealthView.swift           # Health tab pane
│   ├── HealthGauge.swift          # Circular 0–100 score gauge
│   ├── HREfficiencyScatter.swift  # HR-vs-steps scatter detail view
│   ├── AppTabBar.swift            # Map / Health bottom tab bar
│   └── DOBSettingsSheet.swift     # DatePicker settings sheet
├── Rendering/
│   ├── HeartMapRenderer.swift     # Mesh (smoothed Y + raw colour),
│   │                              # mask-aware smoothing, mode crossfade,
│   │                              # camera, project/surfaceYAt/surfaceTargetYAt
│   └── Shaders.metal              # surface_vertex / surface_fragment
├── Assets.xcassets/               # Three icon variants (light/dark/tinted)
├── Info.plist                     # NSHealthShareUsageDescription
└── HeartMap.entitlements          # com.apple.developer.healthkit
HeartMapTests/
└── HeartMapTests.swift            # 91 pure-logic tests
```

## Running

### Simulator

The simulator has no real HealthKit data, so HeartMap auto-detects an
empty fetch and falls back to demo data. You can also force demo mode
explicitly:

```bash
xcodebuild -project HeartMap.xcodeproj -scheme HeartMap \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build \
  CODE_SIGNING_ALLOWED=NO

APP=$(find ~/Library/Developer/Xcode/DerivedData/HeartMap-*/Build/Products/Debug-iphonesimulator -name HeartMap.app | head -1)
xcrun simctl boot 'iPhone 16 Pro' 2>/dev/null || true
xcrun simctl install booted "$APP"
xcrun simctl launch booted com.pwilliams.HeartMap -mode demo
```

Or use the helper:

```bash
./deploy.sh sim
```

### Device

```bash
./run_phone.sh                  # plain launch (real HealthKit data)
./run_phone.sh -mode demo       # force demo data on device
./run_phone.sh -mode steps      # override persisted view mode

# Equivalent via the legacy alias:
./deploy.sh
```

`run_phone.sh` reads `APPLE_TEAM_ID`, `IPHONE_UDID`, and `IPHONE_BUILD_ID`
from `~/appledev/setupenv.sh` to handle code-signing automatically.
First device deploy of a new bundle ID with HealthKit needs Xcode
signed in (`Settings → Accounts`) so `xcodebuild -allowProvisioningUpdates`
can register an explicit App ID with the HealthKit capability.
Wildcard provisioning profiles never include HealthKit.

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
| `-month N` | Open at month N back from today (0 = current, max 23) |
| `-efficiency` | Seed the Health tab with the scatter expanded (for snapshots) |
| `-export heart-grid N` | Print heart grid for month N as JSON to stdout |
| `-export steps-grid N` | Print step grid for month N |
| `-export peaks heart N` / `-export peaks steps N` | Top-3 peaks as JSON |
| `-export all N` | Grids + peaks for both modes, month N |

`-export` output is bracketed with `<<<HEARTMAP-EXPORT-BEGIN` and
`HEARTMAP-EXPORT-END>>>` so shell callers can extract JSON cleanly from
the simulator console stream. Runs synchronously in `HeartMapApp.init()`
against the demo generators, then calls `exit(0)` before the UI
appears — suitable for scripted validation pipelines. Capture with:

```bash
xcrun simctl launch --console-pty booted com.pwilliams.HeartMap -export peaks heart 0
```

## Tests

```bash
xcodebuild -project HeartMap.xcodeproj -scheme HeartMap \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test \
  CODE_SIGNING_ALLOWED=NO
```

91 Swift Testing tests cover:

- **HR aggregator** — minute-of-day bucketing, multi-sample averaging,
  range filtering, custom bucket counts, empty grids
- **Step aggregator** — 30-min bucket summing, month filtering, custom
  bucket counts, empty input, daily-total derivation
- **Demo HR generator** — determinism for a fixed seed, plausible BPM
  range, density of samples once aggregated
- **Demo step generator** — determinism, plausible daily totals
  (4k–18k avg), workouts produce expected bucket-level spikes
- **Heart activity correlator** — workout-to-peak matching by midpoint
  distance, step-count attachment, ignoring out-of-day workouts, top-N
  ordering, empty inputs, days-with-no-data filtering
- **Step activity correlator** — finds peak 30-min bucket per day,
  matches workout by midpoint, prefers supplied daily totals, falls back
  to grid sum
- **Heart colour ramp** — fixed-scale endpoints, red plateau at 180+,
  orange-red at 150, yellow at 140, clamping, no-data distinct
- **Step colour ramp** — fixed-scale endpoints, deep forest at 0, green
  at 1000, lime at 2000, gold at 3000, amber at 4000+, clamping
- **DisplayMode** — scale endpoints are fixed; round-trips through rawValue
- **Renderer smoothing** — spike flattening, empty rows untouched,
  data/no-data boundary preservation
- **Grid cache store** — heart + step grid plist round-trip, missing
  entries return nil, `clear()` removes files, empty grids round-trip
  thanks to the `±∞` sentinel strategy
- **ViewModel** — mode flip persists through UserDefaults, `initialMode`
  overrides persisted value, end-to-end demo load populates both modes
- **Health analyzer** — RHR score piecewise-linear boundaries and
  monotonicity; age shift under-40/over-60; missing inputs; steps
  score boundaries and monotonicity; negative input clamps; RHR
  extraction from populated-days-only; average daily steps ignores
  empty days; end-to-end analyze produces expected composite; steps-only
  fallback when HR absent; nil only when both grids absent; missing
  DOB handled; age calculated at mid-month; band→label mapping;
  Tanaka max-HR formula + nil-age default; zone boundaries by age;
  moderate/vigorous minute counting per bucket; per-week conversion
  accounts for month length; weekly-equivalent doubles vigorous per
  AHA; active-minutes score boundaries + cap + monotonicity;
  `efficiencyPoints` extracts paired HR+step buckets above the activity
  threshold + rejects mismatched grids; `linearRegression` recovers
  known slopes + returns nil for too few points or vertical-line data

All tests are pure logic and run in ~1 s.

## Permissions

On first device launch the app prompts for read access to **Heart Rate,
Workouts, and Step Count** in a single combined dialog. Decline and
HeartMap silently shows demo data — no crash, no blank screen.

## Documentation

- [CLAUDE.md](CLAUDE.md) — developer reference, architecture, and the
  four skill `@`-refs that bundle in shared iOS / HealthKit / clinical-
  health / 3D-surface conventions when published
- [architecture.html](https://pcwilliams.design/dev/heartmap/architecture.html) — interactive Mermaid.js
  diagrams of the data flow, scene graph, and Metal pipeline
- [tutorial.html](https://pcwilliams.design/dev/heartmap/tutorial.html) — build narrative tracing how
  HeartMap evolved through iterative Claude Code conversation

## Credits

Built through iterative conversation with Claude Code, drawing on the
*Spectrum* project's Metal surface pipeline. Icons generated with
`generate_icons.py`.
