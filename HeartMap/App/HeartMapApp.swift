import SwiftUI
import Foundation

/// HeartMap app entry point. Single-window SwiftUI app — all state lives in
/// `ContentView` and the `HeartMapViewModel` it owns.
///
/// The `init` runs before the UI is constructed, so any `-export` CLI request
/// is handled synchronously (demo data only — fast and deterministic) and
/// exits before the scene ever appears. This lets shell scripts snapshot the
/// processed data for validation without bringing up a UI:
///
///   ./build-and-run -export heart-grid 0
///   ./build-and-run -export steps-grid 3
///   ./build-and-run -export peaks steps 0
///   ./build-and-run -export all 0
@main
struct HeartMapApp: App {
    init() {
        ExportRunner.runIfRequested()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .statusBar(hidden: true)
        }
    }
}

/// Handles the `-export` launch argument. Runs synchronously using the demo
/// data generators (since the simulator has no HealthKit data anyway), emits
/// a single JSON document to stdout, and exits.
///
/// Keeps the surface area small — one entry point, one argument parser, one
/// per-kind emitter. The JSON shape is intentionally flat and easy to diff:
/// every grid export has the same top-level keys (mode, monthIndex,
/// monthStart, daysInMonth, bucketsPerDay, scaleMin, scaleMax, cells).
enum ExportRunner {
    static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-export"), idx + 1 < args.count else { return }
        let kind = args[idx + 1]
        let tail = Array(args[(idx + 2)...])

        switch kind {
        case "heart-grid":
            let month = tail.first.flatMap(Int.init) ?? 0
            emit(heartGrid(monthIndex: month))
        case "steps-grid":
            let month = tail.first.flatMap(Int.init) ?? 0
            emit(stepGrid(monthIndex: month))
        case "peaks":
            let modeArg = tail.first ?? "heart"
            let month = (tail.count > 1 ? Int(tail[1]) : nil) ?? 0
            let mode = DisplayMode(rawValue: modeArg) ?? .heart
            emit(peaks(mode: mode, monthIndex: month))
        case "all":
            let month = tail.first.flatMap(Int.init) ?? 0
            emit(allExport(monthIndex: month))
        default:
            FileHandle.standardError.write(Data("Unknown -export kind: \(kind)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    // MARK: - Individual emitters

    private static func heartGrid(monthIndex: Int) -> [String: Any] {
        let cal = Calendar.current
        let samples = DemoDataGenerator.generate(monthsBack: 24, calendar: cal)
        let anchor = cal.date(byAdding: .month, value: -monthIndex, to: Date()) ?? Date()
        let grid = HeartRateAggregator.buildGrid(samples: samples, monthAnchor: anchor,
                                                  bucketsPerDay: 48, calendar: cal)
        return gridJSON(
            mode: .heart,
            monthIndex: monthIndex,
            monthStart: grid.monthStart,
            daysInMonth: grid.daysInMonth,
            bucketsPerDay: grid.bucketsPerDay,
            cells: grid.cells,
            observedMin: grid.isEmpty ? nil : grid.minBpm,
            observedMax: grid.isEmpty ? nil : grid.maxBpm)
    }

    private static func stepGrid(monthIndex: Int) -> [String: Any] {
        let cal = Calendar.current
        let workouts = DemoActivityGenerator.generate(monthsBack: 24, calendar: cal)
        let stepSamples = DemoStepGenerator.generate(monthsBack: 24, workouts: workouts, calendar: cal)
        let anchor = cal.date(byAdding: .month, value: -monthIndex, to: Date()) ?? Date()
        let grid = StepAggregator.buildGrid(samples: stepSamples, monthAnchor: anchor,
                                             bucketsPerDay: 48, calendar: cal)
        return gridJSON(
            mode: .steps,
            monthIndex: monthIndex,
            monthStart: grid.monthStart,
            daysInMonth: grid.daysInMonth,
            bucketsPerDay: grid.bucketsPerDay,
            cells: grid.cells,
            observedMin: grid.isEmpty ? nil : grid.minSteps,
            observedMax: grid.isEmpty ? nil : grid.maxSteps)
    }

    private static func peaks(mode: DisplayMode, monthIndex: Int) -> [String: Any] {
        let cal = Calendar.current
        let workouts = DemoActivityGenerator.generate(monthsBack: 24, calendar: cal)
        let anchor = cal.date(byAdding: .month, value: -monthIndex, to: Date()) ?? Date()
        let peaks: [DayActivity]
        switch mode {
        case .heart:
            let samples = DemoDataGenerator.generate(monthsBack: 24, calendar: cal)
            let stepSamples = DemoStepGenerator.generate(monthsBack: 24, workouts: workouts, calendar: cal)
            let dailyTotals = DemoStepGenerator.dailyTotals(from: stepSamples, calendar: cal)
            let grid = HeartRateAggregator.buildGrid(samples: samples, monthAnchor: anchor,
                                                      bucketsPerDay: 48, calendar: cal)
            let activities = ActivityCorrelator.dayActivities(
                grid: grid, workouts: workouts, steps: dailyTotals, calendar: cal)
            peaks = ActivityCorrelator.topPeaks(activities, limit: 3)
        case .steps:
            let stepSamples = DemoStepGenerator.generate(monthsBack: 24, workouts: workouts, calendar: cal)
            let dailyTotals = DemoStepGenerator.dailyTotals(from: stepSamples, calendar: cal)
            let grid = StepAggregator.buildGrid(samples: stepSamples, monthAnchor: anchor,
                                                 bucketsPerDay: 48, calendar: cal)
            let activities = StepActivityCorrelator.dayActivities(
                grid: grid, workouts: workouts, dailyTotals: dailyTotals, calendar: cal)
            peaks = StepActivityCorrelator.topPeaks(activities, limit: 3)
        }
        return [
            "mode": mode.rawValue,
            "monthIndex": monthIndex,
            "peaks": peaks.map(peakJSON)
        ]
    }

    private static func allExport(monthIndex: Int) -> [String: Any] {
        return [
            "heart": heartGrid(monthIndex: monthIndex),
            "steps": stepGrid(monthIndex: monthIndex),
            "heartPeaks": peaks(mode: .heart, monthIndex: monthIndex),
            "stepsPeaks": peaks(mode: .steps, monthIndex: monthIndex)
        ]
    }

    // MARK: - Helpers

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func gridJSON(
        mode: DisplayMode,
        monthIndex: Int,
        monthStart: Date,
        daysInMonth: Int,
        bucketsPerDay: Int,
        cells: [[Double?]],
        observedMin: Double?,
        observedMax: Double?
    ) -> [String: Any] {
        let cellsJSON: [[Any]] = cells.map { row in
            row.map { $0.map { $0 as Any } ?? NSNull() as Any }
        }
        return [
            "mode": mode.rawValue,
            "monthIndex": monthIndex,
            "monthStart": iso.string(from: monthStart),
            "daysInMonth": daysInMonth,
            "bucketsPerDay": bucketsPerDay,
            "scaleMin": mode.scaleMin,
            "scaleMax": mode.scaleMax,
            "observedMin": observedMin.map { $0 as Any } ?? NSNull(),
            "observedMax": observedMax.map { $0 as Any } ?? NSNull(),
            "cells": cellsJSON
        ]
    }

    private static func peakJSON(_ p: DayActivity) -> [String: Any] {
        [
            "dayOfMonth": p.dayOfMonth,
            "peakValue": p.peakValue,
            "peakHour": p.peakHour,
            "workout": p.workout.map { w -> [String: Any] in
                [
                    "activity": w.activity,
                    "symbol": w.symbol,
                    "start": iso.string(from: w.start),
                    "end": iso.string(from: w.end)
                ]
            } ?? NSNull(),
            "stepCount": p.stepCount.map { $0 as Any } ?? NSNull(),
            "mode": p.mode.rawValue
        ]
    }

    private static func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.sortedKeys, .prettyPrinted]),
              let str = String(data: data, encoding: .utf8) else { return }
        // Bracket the JSON with unambiguous markers so shell callers can
        // cleanly extract the payload even if system logging prepends
        // timestamps or other chatter. `simctl launch --console` captures
        // Swift's `print` (which routes to stderr on iOS).
        print("<<<HEARTMAP-EXPORT-BEGIN")
        print(str)
        print("HEARTMAP-EXPORT-END>>>")
    }
}
