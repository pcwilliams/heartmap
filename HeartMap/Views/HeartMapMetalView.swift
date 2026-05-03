import SwiftUI
import MetalKit

/// Bridges the Metal renderer into SwiftUI. The VM hands us a `CurrentSurface`
/// package with the cells, dimensions, fixed scale endpoints, and active
/// mode; we forward that to the renderer which handles normalisation, smoothing,
/// the height morph, and the colour palette crossfade internally.
///
/// The Coordinator is injected from ContentView (rather than created via
/// `makeCoordinator`) so the SwiftUI axis-label overlay can share the same
/// renderer instance and call its `project()` method to position labels.
struct HeartMapMetalView: UIViewRepresentable {
    let surface: HeartMapViewModel.CurrentSurface?
    let coordinator: Coordinator

    func makeCoordinator() -> Coordinator { coordinator }

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.backgroundColor = UIColor(red: 0.04, green: 0.04, blue: 0.08, alpha: 1.0)
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.colorPixelFormat = .bgra8Unorm

        if let renderer = HeartMapRenderer(mtkView: mtkView) {
            context.coordinator.renderer = renderer
            mtkView.delegate = renderer
            if let s = surface {
                renderer.setGrid(cells: s.cells,
                                 daysInMonth: s.daysInMonth,
                                 bucketsPerDay: s.bucketsPerDay,
                                 scaleMin: s.scaleMin,
                                 scaleMax: s.scaleMax,
                                 mode: s.mode,
                                 animated: false)
            }
        }
        return mtkView
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }
        if let s = surface {
            renderer.setGrid(cells: s.cells,
                             daysInMonth: s.daysInMonth,
                             bucketsPerDay: s.bucketsPerDay,
                             scaleMin: s.scaleMin,
                             scaleMax: s.scaleMax,
                             mode: s.mode,
                             animated: true)
        } else {
            // Background aggregator hasn't reached this month (or mode) yet —
            // show a flat surface rather than the previous month's data.
            renderer.setEmpty(animated: true)
        }
    }

    final class Coordinator {
        var renderer: HeartMapRenderer?
    }
}
