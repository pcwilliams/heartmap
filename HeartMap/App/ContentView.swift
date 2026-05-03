import SwiftUI

/// Root view. Hosts two tabs — the 3D surface (Map) and the cardiovascular
/// score (Health) — plus the modal DOB settings sheet and shared per-app
/// state (display mode, show-connectors toggle, DOB).
///
/// Launch arguments:
///   -mode demo           : force the synthetic data generator
///   -mode heart          : start in heart-rate view (overrides persisted state)
///   -mode steps          : start in step-count view (overrides persisted state)
///   -mode demo-heart     : demo data + heart view
///   -mode demo-steps     : demo data + step view
///   -tab health          : start on the Health tab
///   -month N             : open at month N back from today (0..23)
///   -export <kind>       : print JSON and exit (handled in HeartMapApp.init)
struct ContentView: View {
    @StateObject private var vm: HeartMapViewModel
    /// Owned at the ContentView level so the Metal view and the SwiftUI axis
    /// label overlay can share the same renderer instance.
    private let coordinator = HeartMapMetalView.Coordinator()
    /// Per-peak leading-edge anchor points reported by the ActivityOverlay,
    /// keyed by rank. Used by PeakConnectors to draw splines from each
    /// peak card to its moment on the 3D surface.
    @State private var peakAnchors: [Int: CGPoint] = [:]
    /// User preference for the peak-to-surface spline connectors.
    @AppStorage("heartmap.showConnectors") private var showConnectors: Bool = true

    // MARK: App tabs + DOB
    @State private var tab: AppTab
    /// DOB persisted as an ISO 8601 date string (YYYY-MM-DD). Empty = unset.
    /// Wrapping in a String rather than a Date because @AppStorage doesn't
    /// support Optional<Date> natively.
    @AppStorage("heartmap.dob") private var dobISO: String = ""
    @State private var showDOBSheet = false

    /// Metal view's horizontal padding in the ZStack. Shared constant — also
    /// used by PeakConnectors when offsetting projected 3D points from the
    /// Metal view's local coords back to the ZStack's coordinate space.
    private let metalPadding: CGFloat = 12

    init() {
        let args = ProcessInfo.processInfo.arguments

        var demo = false
        var initialMode: DisplayMode?
        if let idx = args.firstIndex(of: "-mode"), idx + 1 < args.count {
            switch args[idx + 1] {
            case "demo":        demo = true
            case "demo-steps":  demo = true; initialMode = .steps
            case "demo-heart":  demo = true; initialMode = .heart
            case "heart":       initialMode = .heart
            case "steps":       initialMode = .steps
            default: break
            }
        }

        let vm = HeartMapViewModel(monthsBack: 24, useDemoData: demo, initialMode: initialMode)

        if let idx = args.firstIndex(of: "-month"), idx + 1 < args.count,
           let n = Int(args[idx + 1]) {
            vm.monthIndex = max(0, min(23, n))
        }
        _vm = StateObject(wrappedValue: vm)

        // -tab health|map for screenshot automation. Defaults to map.
        var initialTab: AppTab = .map
        if let idx = args.firstIndex(of: "-tab"), idx + 1 < args.count,
           let t = AppTab(rawValue: args[idx + 1]) {
            initialTab = t
        }
        _tab = State(initialValue: initialTab)
    }

    /// Parsed Date-of-birth (nil = unset).
    private var dob: Date? {
        get { Self.isoFormatter.date(from: dobISO) }
    }

    /// Binding that lets DOBSettingsSheet set/clear the stored DOB.
    private var dobBinding: Binding<Date?> {
        Binding(
            get: { Self.isoFormatter.date(from: dobISO) },
            set: { newValue in
                dobISO = newValue.map { Self.isoFormatter.string(from: $0) } ?? ""
            }
        )
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.06, blue: 0.12),
                         Color(red: 0.02, green: 0.02, blue: 0.05)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Main pane — flips between Map and Health on tab change.
                Group {
                    switch tab {
                    case .map:    mapPane
                    case .health: HealthView(vm: vm,
                                             dob: dob,
                                             onOpenSettings: { showDOBSheet = true })
                    }
                }
                .frame(maxHeight: .infinity)

                AppTabBar(tab: Binding(
                    get: { tab },
                    set: { tab = $0 }
                ))
                dataSourceBadge
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
            }
        }
        .task { await vm.loadIfNeeded() }
        .sheet(isPresented: $showDOBSheet) {
            DOBSettingsSheet(dob: dobBinding)
        }
    }

    // MARK: - Map pane (the original surface view, extracted)

    @ViewBuilder
    private var mapPane: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)

            ZStack {
                HeartMapMetalView(surface: vm.currentSurface, coordinator: coordinator)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .padding(.horizontal, metalPadding)
                    .shadow(color: .black.opacity(0.5), radius: 18, y: 8)

                AxisLabels(coordinator: coordinator,
                           daysInMonth: vm.daysInCurrentMonth)
                    .padding(.horizontal, metalPadding)
                    .allowsHitTesting(false)

                PeakConnectors(peaks: vm.topPeaks,
                                anchors: peakAnchors,
                                coordinator: coordinator,
                                daysInMonth: vm.daysInCurrentMonth,
                                bucketsPerDay: vm.currentSurface?.bucketsPerDay ?? 48,
                                mode: vm.displayMode,
                                metalInset: metalPadding)
                    .opacity(showConnectors ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: showConnectors)

                VStack {
                    HStack(alignment: .top) {
                        ScaleOverlay(mode: vm.displayMode,
                                     rangeMin: vm.currentRange.min,
                                     rangeMax: vm.currentRange.max,
                                     monthsLoaded: vm.monthsLoaded,
                                     monthsTotal: vm.monthsBack)
                        Spacer()
                        ActivityOverlay(peaks: vm.topPeaks, mode: vm.displayMode)
                    }
                    Spacer()
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)

                if vm.isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .coordinateSpace(name: "surface")
            .onPreferenceChange(PeakAnchorsKey.self) { peakAnchors = $0 }

            axisLegend
                .padding(.horizontal, 24)
                .padding(.top, 4)

            HStack(spacing: 8) {
                // Older (←): goes BACK in time → HIGHER month index.
                NavChevronButton(symbol: "chevron.left",
                                  enabled: vm.monthIndex < vm.monthsBack - 1,
                                  accessibilityLabel: "Older month") {
                    vm.setMonthIndex(vm.monthIndex + 1)
                }

                MonthSlider(monthIndex: Binding(
                    get: { vm.monthIndex },
                    set: { vm.setMonthIndex($0) }
                ), monthsBack: vm.monthsBack)

                // Newer (→): goes FORWARD in time → LOWER month index.
                NavChevronButton(symbol: "chevron.right",
                                  enabled: vm.monthIndex > 0,
                                  accessibilityLabel: "Newer month") {
                    vm.setMonthIndex(vm.monthIndex - 1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    // MARK: - Header + sub-views (Map tab)

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.currentMonthTitle)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(vm.currentRangeText)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            splineToggle.fixedSize()

            ModeToggle(mode: Binding(
                get: { vm.displayMode },
                set: { vm.displayMode = $0 }
            ))
            .fixedSize()
        }
    }

    private var splineToggle: some View {
        Button {
            triggerLightHaptic()
            withAnimation(.easeInOut(duration: 0.2)) { showConnectors.toggle() }
        } label: {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(showConnectors ? .white.opacity(0.85) : .white.opacity(0.30))
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.white.opacity(showConnectors ? 0.10 : 0.05))
                        .overlay(Circle().stroke(Color.white.opacity(showConnectors ? 0.15 : 0.08),
                                                  lineWidth: 0.5))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showConnectors ? "Hide peak connectors" : "Show peak connectors")
    }

    private var axisLegend: some View {
        let days = vm.daysInCurrentMonth
        return HStack(spacing: 18) {
            axisChip(letter: "X", label: "0 – 24 h")
            axisChip(letter: "Z", label: days > 0 ? "day 1 – \(days)" : "day")
        }
        .font(.system(size: 10, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.55))
    }

    private func axisChip(letter: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(letter)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                )
            Text(label)
                .monospacedDigit()
        }
    }

    /// Small data-source badge under the tab bar — replaces the old footer.
    /// Kept because it's useful to know at a glance whether you're looking
    /// at real or demo data without inspecting the content.
    private var dataSourceBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(vm.dataSource == .healthKit ? Color.green : Color.orange)
                .frame(width: 5, height: 5)
            Text(vm.dataSource.rawValue)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.4))
            Spacer()
            Text("HeartMap")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.25))
        }
    }
}
