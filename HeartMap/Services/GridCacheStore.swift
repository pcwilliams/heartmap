import Foundation

/// Persists per-month aggregated grids to the app's caches directory so
/// subsequent launches can show last session's data instantly while fresh
/// HealthKit queries run in the background.
///
/// Layout:
///   ~/Library/Caches/HeartMap/v1/heart-<monthsBack>.json
///   ~/Library/Caches/HeartMap/v1/steps-<monthsBack>.json
///
/// JSON format — easy to debug by `cat`-ing a file, and unlike
/// `PropertyListEncoder` it round-trips nested `[[Double?]]` reliably.
/// The iOS caches directory can be evicted by the OS under memory
/// pressure; that's fine — if a file is missing we just fetch fresh.
///
/// Versioning: the `v1` folder prefix doubles as a schema version. Bump it
/// if the grid structure changes, and the old cache files become invisible
/// to the app (iOS will reclaim them eventually).
struct GridCacheStore {
    private let root: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.root = caches.appendingPathComponent("HeartMap/v1", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: - Heart

    func loadHeart(monthsBack index: Int) -> HeartRateGrid? {
        load(HeartRateGrid.self, filename: "heart-\(index).json")
    }

    func saveHeart(_ grid: HeartRateGrid, monthsBack index: Int) {
        save(grid, filename: "heart-\(index).json")
    }

    // MARK: - Steps

    func loadSteps(monthsBack index: Int) -> StepGrid? {
        load(StepGrid.self, filename: "steps-\(index).json")
    }

    func saveSteps(_ grid: StepGrid, monthsBack index: Int) {
        save(grid, filename: "steps-\(index).json")
    }

    // MARK: - Generic I/O

    private func load<T: Decodable>(_ type: T.Type, filename: String) -> T? {
        let url = root.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? Self.makeDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ value: T, filename: String) {
        let url = root.appendingPathComponent(filename)
        guard let data = try? Self.makeEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// JSONEncoder configured to survive the sentinel `.infinity` / `-.infinity`
    /// values that empty grids use (their `minBpm > maxBpm` check). Maps them
    /// to large magic-number sentinel strings on encode; converts them back on
    /// decode. Empty grids cache just like populated ones so a launch with no
    /// HK data still has something to seed the renderer with.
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

    /// Remove all cached grids. Useful for tests and for a hypothetical
    /// "Reset cache" maintenance action (not currently wired to UI).
    func clear() {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
}
