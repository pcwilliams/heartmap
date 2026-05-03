import Metal
import MetalKit
import simd
import QuartzCore

/// 3D vertex for the heart-rate surface. Layout must match Metal's
/// SurfaceVertexIn (48 bytes: float3 + float3 + float4).
struct SurfaceVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var color: SIMD4<Float>
}

/// Uniform buffer matching Metal's SurfaceUniforms (80 bytes).
struct SurfaceUniforms {
    var mvpMatrix: simd_float4x4
    var lightDirectionAndAmbient: SIMD4<Float>
}

/// Renders a HeartRateGrid as a 3D landscape: X = hour-of-day, Z = day-of-month,
/// Y = BPM, colour by height.
///
/// The renderer keeps a *display grid* that is smoothly interpolated each frame
/// toward the target grid set by the view model. When the slider drops a new
/// month, this gives a buttery 0.6s morph instead of a hard pop. A slow camera
/// orbit (~0.06 rad/s) adds life to a static landscape without stealing focus.
final class HeartMapRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let depthStencilState: MTLDepthStencilState
    private let vertexBuffer: MTLBuffer
    private let uniformBuffer: MTLBuffer

    private let maxVertices = 200_000
    private var aspectRatio: Float = 0.5

    /// Fixed BPM range used to convert heart rate into height + colour.
    /// Constant across all months so the user can compare them at a glance —
    /// a 170 bpm peak in January looks the same shade of red as a 170 bpm
    /// peak in May. The endpoints are chosen for adult heart rates: 40 bpm
    /// (deep resting / sleep) at the floor, 190 bpm (max effort) at the top.
    static let minBpm: Float = 40
    static let maxBpm: Float = 190

    /// Vertical exaggeration of the surface. 1.0 = unit cube fills [0,1].
    /// 1.1 = peaks stick up slightly above the cube top, giving
    /// workout-spike ridges just enough presence against the camera's
    /// perspective foreshortening. Referenced from `PeakConnectors` via
    /// `surfaceYAt` + `surfaceTargetYAt`.
    var heightScale: Float = 1.1

    /// Fixed number of day-rows in every month's mesh. Shorter months
    /// (28/29/30 days) pad the unused back rows with the data mask
    /// cleared. Padding keeps mesh dimensions stable so the per-cell
    /// lerp `displayHeights → targetHeights` has matching slots to
    /// interpolate between when crossing month boundaries.
    static let meshRows: Int = 31

    // Animation state — display grid lerped toward target every frame.
    //
    // We keep two parallel height fields:
    //   * `displayHeights` / `targetHeights` — SMOOTHED (via the [1, 2, 1]/4
    //     two-pass blur). Used for the Y coordinate of the mesh, so the
    //     surface flows continuously instead of stair-stepping between
    //     buckets.
    //   * `displayColorHeights` / `targetColorHeights` — RAW pre-smooth.
    //     Used to pick the vertex colour. Decoupling keeps peak colours
    //     faithful to the real BPM: a brief 150-bpm spike gets smoothed
    //     down to ~0.3 in height, but its colour is still the 150-bpm
    //     orange-red — which is the *point* of having a fixed colour scale.
    private var targetHeights: [[Float]] = []
    private var displayHeights: [[Float]] = []
    private var targetColorHeights: [[Float]] = []
    private var displayColorHeights: [[Float]] = []
    /// Per-vertex flag: true = real data, false = no reading. Drives both
    /// the special "no data" colour (deep navy) and the smoothing kernel,
    /// which refuses to bleed across the data/no-data boundary.
    private var dataMask: [[Bool]] = []
    private var rows: Int = 0    // days
    private var cols: Int = 0    // buckets
    private var morphLerp: Float = 0.09  // ~330 ms half-life — slow enough to see the morph

    // Mode crossfade. When the user flips the toggle we keep rendering the
    // *previous* mode's ramp for ~400ms while fading to the new one. Height
    // morphing happens naturally via targetHeights being recomputed against
    // the new scale; here we just blend colours to prevent a hard palette
    // pop while the surface is still moving.
    private(set) var activeMode: DisplayMode = .heart
    private var previousMode: DisplayMode?
    private var modeTransition: Float = 1.0   // 0 = just switched, 1 = fully in activeMode
    private let modeTransitionDuration: Float = 0.4  // seconds

    // Camera orbit is disabled — keeping the camera locked lets the axis
    // labels sit at fixed screen-space positions calculated from the same
    // projection. With orbit on, the labels would jitter every frame.
    private var orbitPhase: Float = 0
    private let orbitSpeed: Float = 0
    private let orbitAmplitude: Float = 0
    private var lastFrameTime: CFTimeInterval = CACurrentMediaTime()

    // Camera (matches Spectrum surface look but slightly higher elevation so
    // peaks read clearly even when the user has a quiet month). Distance is
    // pulled back to leave breathing room around the edges of the surface so
    // peaks at the corners never clip the viewport.
    private let baseAzimuth: Float = 40.0
    private let baseElevation: Float = 30.0
    private let cameraDistance: Float = 5.2

    // MARK: Init

    init?(mtkView: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }

        self.device = device
        self.commandQueue = commandQueue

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

        guard let ps = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        pipelineState = ps

        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .less
        depthDesc.isDepthWriteEnabled = true
        guard let dss = device.makeDepthStencilState(descriptor: depthDesc) else { return nil }
        depthStencilState = dss

        guard let vb = device.makeBuffer(length: maxVertices * MemoryLayout<SurfaceVertex>.stride,
                                          options: .storageModeShared) else { return nil }
        vertexBuffer = vb

        guard let ub = device.makeBuffer(length: MemoryLayout<SurfaceUniforms>.stride,
                                          options: .storageModeShared) else { return nil }
        uniformBuffer = ub

        super.init()
    }

    // MARK: Public API

    /// Replace the target grid. Heights animate toward the new values point
    /// by point rather than snapping, so switching months (or flipping
    /// display mode) produces a smooth morph instead of a hard pop.
    ///
    /// Generic over mode: callers pass in the raw cell values plus the
    /// mode-specific fixed scale (`scaleMin`/`scaleMax`). The renderer
    /// normalises each cell into [0, 1] for the shader, picks the right
    /// colour ramp from `mode`, and — on a mode switch — starts a short
    /// palette crossfade from the previous mode so colours don't pop while
    /// heights are still morphing.
    ///
    /// To make per-point interpolation work across months of different
    /// lengths, the renderer always uses a fixed grid size (31 × N). Shorter
    /// months pad the back rows with the floor value (= empty / "no data").
    func setGrid(
        cells: [[Double?]],
        daysInMonth: Int,
        bucketsPerDay: Int,
        scaleMin: Double,
        scaleMax: Double,
        mode: DisplayMode,
        animated: Bool = true
    ) {
        guard daysInMonth > 0, bucketsPerDay > 0 else { return }
        let newCols = bucketsPerDay
        let newRows = Self.meshRows

        let lo = Float(scaleMin)
        let hi = Float(scaleMax)
        let span = max(Float(1), hi - lo)

        var heights = Array(repeating: Array(repeating: Float(0), count: newCols), count: newRows)
        var mask = Array(repeating: Array(repeating: false, count: newCols), count: newRows)
        for d in 0..<newRows {
            guard d < daysInMonth else { continue }
            // Row mean as fallback for *internal* gaps inside a populated day
            // — preserves the surface continuity inside the day even when a
            // few buckets happen to be empty. Days with no readings at all
            // stay flagged as no-data.
            var rowSum: Double = 0
            var rowCount = 0
            for b in 0..<newCols {
                if let v = cells[d][b] { rowSum += v; rowCount += 1 }
            }
            guard rowCount > 0 else { continue }
            let rowMean = rowSum / Double(rowCount)
            for b in 0..<newCols {
                let raw = Float(cells[d][b] ?? rowMean)
                heights[d][b] = max(0, min(1, (raw - lo) / span))
                mask[d][b] = true
            }
        }

        // Keep a copy of the raw normalised heights BEFORE smoothing.
        // These drive the vertex colour so peak BPMs render at their real
        // colour (e.g. a 150 bpm bucket stays orange-red even though the
        // smoothing blur would drag its rendered height down toward blue).
        let colorHeights = heights

        // Smooth across populated cells so the surface flows; empty cells
        // stay at the floor so the data/no-data boundary remains crisp.
        heights = Self.smooth(heights: heights, mask: mask)

        // Mode switch — kick off the colour crossfade. Height morph handles
        // itself via targetHeights lerp.
        if mode != activeMode {
            previousMode = activeMode
            activeMode = mode
            modeTransition = 0
        }

        if newRows != rows || newCols != cols {
            rows = newRows
            cols = newCols
            displayHeights = heights
            displayColorHeights = colorHeights
            dataMask = mask
        } else if !animated {
            displayHeights = heights
            displayColorHeights = colorHeights
            dataMask = mask
        } else if displayHeights.isEmpty {
            displayHeights = heights
            displayColorHeights = colorHeights
            dataMask = mask
        } else {
            // Mask jumps instantly so the no-data colour appears immediately
            // when scrolling to a not-yet-loaded month. Heights still morph.
            dataMask = mask
        }
        targetHeights = heights
        targetColorHeights = colorHeights
    }

    /// Convenience wrapper for heart mode — same shape as the old API, kept
    /// so existing callers don't need to know about the generic entry point.
    func setGrid(_ grid: HeartRateGrid, animated: Bool = true) {
        setGrid(
            cells: grid.cells,
            daysInMonth: grid.daysInMonth,
            bucketsPerDay: grid.bucketsPerDay,
            scaleMin: Double(Self.minBpm),
            scaleMax: Double(Self.maxBpm),
            mode: .heart,
            animated: animated
        )
    }

    /// Convenience wrapper for step mode.
    func setGrid(_ grid: StepGrid, animated: Bool = true) {
        setGrid(
            cells: grid.cells,
            daysInMonth: grid.daysInMonth,
            bucketsPerDay: grid.bucketsPerDay,
            scaleMin: DisplayMode.steps.scaleMin,
            scaleMax: DisplayMode.steps.scaleMax,
            mode: .steps,
            animated: animated
        )
    }

    /// Two-pass separable [1, 2, 1] / 4 blur. Operates per-cell using the
    /// data mask: cells without data stay at the floor and never get pulled
    /// up by neighbours, so the boundary between the surface and the floor
    /// stays crisp. The blur falls back to the centre value when a horizontal
    /// or vertical neighbour is empty.
    static func smooth(heights: [[Float]], mask: [[Bool]]) -> [[Float]] {
        let rows = heights.count
        guard rows > 0 else { return heights }
        let cols = heights[0].count
        guard cols > 2 else { return heights }

        // Horizontal pass — only smooth cells that have data; only pull from
        // populated horizontal neighbours.
        var pass1 = heights
        for d in 0..<rows {
            for b in 1..<(cols - 1) where mask[d][b] {
                let center = heights[d][b]
                let l = mask[d][b - 1] ? heights[d][b - 1] : center
                let r = mask[d][b + 1] ? heights[d][b + 1] : center
                pass1[d][b] = (l + 2 * center + r) * 0.25
            }
        }

        // Vertical pass — same, across the day axis.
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

    /// Switch to a flat surface (all heights at the floor). Used while the
    /// background aggregator is still computing the requested month — much
    /// nicer than leaving a different month's data on screen. Animates so
    /// the previous mesh morphs gracefully down to the floor.
    func setEmpty(animated: Bool = true) {
        let newCols = cols == 0 ? 48 : cols
        let newRows = Self.meshRows
        let zero = Array(repeating: Array(repeating: Float(0), count: newCols), count: newRows)
        let zeroMask = Array(repeating: Array(repeating: false, count: newCols), count: newRows)
        if newRows != rows || newCols != cols {
            rows = newRows
            cols = newCols
            displayHeights = zero
            displayColorHeights = zero
            dataMask = zeroMask
        } else if !animated {
            displayHeights = zero
            displayColorHeights = zero
            dataMask = zeroMask
        } else {
            dataMask = zeroMask
        }
        targetHeights = zero
        targetColorHeights = zero
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        aspectRatio = Float(size.width / max(size.height, 1))
    }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, now - lastFrameTime))
        lastFrameTime = now
        orbitPhase += dt * orbitSpeed

        // Advance mode crossfade. When transition reaches 1, clear the
        // previousMode so per-vertex colour stops paying for the blend.
        if modeTransition < 1 {
            modeTransition = min(1, modeTransition + dt / modeTransitionDuration)
            if modeTransition >= 1 { previousMode = nil }
        }

        // Lerp both height fields toward their targets in step. `displayHeights`
        // is smoothed (drives Y position); `displayColorHeights` is raw
        // (drives colour). Keeping them in lock-step means a mode or month
        // change morphs the surface shape AND the colour field together.
        if !displayHeights.isEmpty, !targetHeights.isEmpty,
           displayHeights.count == targetHeights.count,
           displayHeights[0].count == targetHeights[0].count {
            for d in 0..<displayHeights.count {
                for b in 0..<displayHeights[d].count {
                    let cur = displayHeights[d][b]
                    let tgt = targetHeights[d][b]
                    displayHeights[d][b] = cur + (tgt - cur) * morphLerp
                }
            }
        }
        if !displayColorHeights.isEmpty, !targetColorHeights.isEmpty,
           displayColorHeights.count == targetColorHeights.count,
           displayColorHeights[0].count == targetColorHeights[0].count {
            for d in 0..<displayColorHeights.count {
                for b in 0..<displayColorHeights[d].count {
                    let cur = displayColorHeights[d][b]
                    let tgt = targetColorHeights[d][b]
                    displayColorHeights[d][b] = cur + (tgt - cur) * morphLerp
                }
            }
        }

        guard rows > 0, cols > 0 else {
            // Still need to clear the screen otherwise the view stays black/blank.
            renderEmpty(in: view)
            return
        }

        let vertices = buildVertices()
        guard !vertices.isEmpty else { renderEmpty(in: view); return }

        let dataSize = vertices.count * MemoryLayout<SurfaceVertex>.stride
        guard dataSize <= vertexBuffer.length else { renderEmpty(in: view); return }
        vertices.withUnsafeBytes { ptr in
            vertexBuffer.contents().copyMemory(from: ptr.baseAddress!, byteCount: ptr.count)
        }

        let lightDir = simd_normalize(SIMD3<Float>(-0.4, 1.0, 0.35))
        var uniforms = SurfaceUniforms(
            mvpMatrix: buildMVPMatrix(),
            lightDirectionAndAmbient: SIMD4<Float>(lightDir.x, lightDir.y, lightDir.z, 0.55)
        )
        uniformBuffer.contents().copyMemory(from: &uniforms, byteCount: MemoryLayout<SurfaceUniforms>.stride)

        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setDepthStencilState(depthStencilState)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.setFragmentBuffer(uniformBuffer, offset: 0, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        encoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func renderEmpty(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: Vertex building

    private func buildVertices() -> [SurfaceVertex] {
        var vertices: [SurfaceVertex] = []
        vertices.reserveCapacity((rows - 1) * (cols - 1) * 6 + 64)

        // World-space layout: X across [-1.05, 1.05] for hours,
        // Z across [-1.05, 1.05] for days (oldest at back, newest at front),
        // Y in [0, heightScale].
        let xMin: Float = -1.05
        let xMax: Float = 1.05
        let zMin: Float = -1.05
        let zMax: Float = 1.05

        // Pre-compute normalised positions.
        @inline(__always) func xFor(_ b: Int) -> Float {
            let t = Float(b) / Float(max(1, cols - 1))
            return xMin + (xMax - xMin) * t
        }
        @inline(__always) func zFor(_ d: Int) -> Float {
            let t = Float(d) / Float(max(1, rows - 1))
            return zMin + (zMax - zMin) * t
        }

        for d in 0..<(rows - 1) {
            let z0 = zFor(d)
            let z1 = zFor(d + 1)
            for b in 0..<(cols - 1) {
                let x0 = xFor(b)
                let x1 = xFor(b + 1)

                let m00 = dataMask.isEmpty ? false : dataMask[d][b]
                let m01 = dataMask.isEmpty ? false : dataMask[d][b + 1]
                let m10 = dataMask.isEmpty ? false : dataMask[d + 1][b]
                let m11 = dataMask.isEmpty ? false : dataMask[d + 1][b + 1]

                // Y position comes from the smoothed height field so the
                // mesh flows continuously between buckets.
                let h00 = m00 ? displayHeights[d][b]     : 0
                let h01 = m01 ? displayHeights[d][b + 1] : 0
                let h10 = m10 ? displayHeights[d + 1][b] : 0
                let h11 = m11 ? displayHeights[d + 1][b + 1] : 0

                let y00 = h00 * heightScale
                let y01 = h01 * heightScale
                let y10 = h10 * heightScale
                let y11 = h11 * heightScale

                let p00 = SIMD3<Float>(x0, y00, z0)
                let p01 = SIMD3<Float>(x1, y01, z0)
                let p10 = SIMD3<Float>(x0, y10, z1)
                let p11 = SIMD3<Float>(x1, y11, z1)

                let edge1 = p01 - p00
                let edge2 = p10 - p00
                var normal = simd_cross(edge2, edge1)
                let len = simd_length(normal)
                if len > 0 { normal /= len } else { normal = SIMD3<Float>(0, 1, 0) }

                // Colour comes from the RAW pre-smooth height field so a
                // 150 bpm bucket renders with 150 bpm colour even if the
                // smoothing blur would have dragged it down to a paler
                // cyan-green shade. This decoupling is what makes brief
                // workout peaks register as red-zone without rescaling.
                let rh00 = m00 ? displayColorHeights[d][b]     : 0
                let rh01 = m01 ? displayColorHeights[d][b + 1] : 0
                let rh10 = m10 ? displayColorHeights[d + 1][b] : 0
                let rh11 = m11 ? displayColorHeights[d + 1][b + 1] : 0

                // No-data cells render as a deep navy floor; populated cells
                // use the mode's fixed colour ramp, optionally blended with
                // the previous mode's ramp during a mode-change crossfade.
                let c00 = m00 ? vertexColor(rh00) : Self.noDataColor
                let c01 = m01 ? vertexColor(rh01) : Self.noDataColor
                let c10 = m10 ? vertexColor(rh10) : Self.noDataColor
                let c11 = m11 ? vertexColor(rh11) : Self.noDataColor

                vertices.append(SurfaceVertex(position: p00, normal: normal, color: c00))
                vertices.append(SurfaceVertex(position: p01, normal: normal, color: c01))
                vertices.append(SurfaceVertex(position: p10, normal: normal, color: c10))

                vertices.append(SurfaceVertex(position: p01, normal: normal, color: c01))
                vertices.append(SurfaceVertex(position: p11, normal: normal, color: c11))
                vertices.append(SurfaceVertex(position: p10, normal: normal, color: c10))
            }
        }

        // Subtle 3D axis lines anchored at the back-left-bottom corner of the
        // surface. The lines themselves rotate with the camera so the axes
        // always read correctly relative to the surface, even during the
        // ambient orbit.
        appendAxes(into: &vertices, xMin: xMin, xMax: xMax, zMin: zMin, zMax: zMax)
        return vertices
    }

    /// Append the two front-edge axis lines (hours along the front, days
    /// along the right) plus tick marks. Drawn as thin floor-flat quads in
    /// subtle white so they read like an architectural ground plan rather
    /// than competing with the surface itself.
    ///
    /// Anchored to the corner of the cube closest to the camera — that's
    /// the (xMax, 0, zMax) corner with our 40°/30° viewing angle, which is
    /// also where the user's eye lands first.
    private func appendAxes(into vertices: inout [SurfaceVertex],
                             xMin: Float, xMax: Float, zMin: Float, zMax: Float) {
        let upN = SIMD3<Float>(0, 1, 0)
        let axisColor = SIMD4<Float>(1, 1, 1, 0.45)
        let tickColor = SIMD4<Float>(1, 1, 1, 0.65)
        let lt: Float = 0.006

        // Hour axis: along the front edge (zMax), running xMin → xMax.
        addLineQuad(into: &vertices,
                    a: SIMD3<Float>(xMin, 0, zMax),
                    b: SIMD3<Float>(xMax, 0, zMax),
                    thicknessAxis: SIMD3<Float>(0, 0, lt),
                    normal: upN, color: axisColor)
        // Day axis: along the right edge (xMax), running zMin → zMax.
        addLineQuad(into: &vertices,
                    a: SIMD3<Float>(xMax, 0, zMin),
                    b: SIMD3<Float>(xMax, 0, zMax),
                    thicknessAxis: SIMD3<Float>(lt, 0, 0),
                    normal: upN, color: axisColor)

        // Tick marks. Hours every 6 (so 0, 6, 12, 18, 24); days every 5
        // (1, 6, 11, 16, 21, 26, 31). Each tick projects forward of the axis
        // line so labels can sit just outside the cube.
        let tickLen: Float = 0.05

        for hour in stride(from: 0, through: 24, by: 6) {
            let t = Float(hour) / 24.0
            let x = xMin + (xMax - xMin) * t
            addLineQuad(into: &vertices,
                        a: SIMD3<Float>(x, 0, zMax),
                        b: SIMD3<Float>(x, 0, zMax + tickLen),
                        thicknessAxis: SIMD3<Float>(lt * 0.8, 0, 0),
                        normal: upN, color: tickColor)
        }

        // Day ticks at every 5th day boundary. Use the renderer's `rows`
        // count so the tick marks line up with the actual grid.
        let dayTicks: [Int] = [1, 6, 11, 16, 21, 26, 31]
        for day in dayTicks {
            let dayIndex = day - 1
            let t = Float(dayIndex) / Float(max(1, rows - 1))
            let z = zMin + (zMax - zMin) * t
            addLineQuad(into: &vertices,
                        a: SIMD3<Float>(xMax, 0, z),
                        b: SIMD3<Float>(xMax + tickLen, 0, z),
                        thicknessAxis: SIMD3<Float>(0, 0, lt * 0.8),
                        normal: upN, color: tickColor)
        }
    }

    /// Build a thin rectangular quad between two points, expanded by
    /// `thicknessAxis` so the line has visible width on screen. Two triangles,
    /// six vertices.
    private func addLineQuad(into vertices: inout [SurfaceVertex],
                              a: SIMD3<Float>, b: SIMD3<Float>,
                              thicknessAxis t: SIMD3<Float>,
                              normal: SIMD3<Float>, color: SIMD4<Float>) {
        let p0 = a - t
        let p1 = a + t
        let p2 = b - t
        let p3 = b + t
        vertices.append(SurfaceVertex(position: p0, normal: normal, color: color))
        vertices.append(SurfaceVertex(position: p2, normal: normal, color: color))
        vertices.append(SurfaceVertex(position: p1, normal: normal, color: color))
        vertices.append(SurfaceVertex(position: p1, normal: normal, color: color))
        vertices.append(SurfaceVertex(position: p2, normal: normal, color: color))
        vertices.append(SurfaceVertex(position: p3, normal: normal, color: color))
    }

    /// Colour reserved for cells with no heart-rate reading at all (future
    /// days within the current month, gaps in the history). Deep navy so it
    /// reads as visually distinct from a real "low BPM" blue, which sits a
    /// shade brighter at the bottom of the active gradient.
    static let noDataColor = SIMD4<Float>(0.04, 0.06, 0.18, 1)

    /// Heart-rate colour ramp. Thin alias over `DisplayMode.heartColor` so
    /// existing tests and callers that predate the dual-mode refactor don't
    /// need to change.
    static func heightColor(_ t: Float) -> SIMD4<Float> {
        DisplayMode.heartColor(t)
    }

    /// Per-vertex colour for the current active mode. Handles the short
    /// palette crossfade at mode-switch time by lerping between the old and
    /// new ramps for `modeTransitionDuration` seconds.
    private func vertexColor(_ t: Float) -> SIMD4<Float> {
        let active = DisplayMode.color(t, mode: activeMode)
        guard let prev = previousMode, modeTransition < 1 else { return active }
        let before = DisplayMode.color(t, mode: prev)
        let u = modeTransition
        return before * (1 - u) + active * u
    }

    // MARK: Camera matrices

    private func buildMVPMatrix() -> simd_float4x4 {
        let azimuth = baseAzimuth + sin(orbitPhase) * orbitAmplitude
        let elevation = baseElevation
        let distance = cameraDistance

        let azRad = azimuth * .pi / 180.0
        let elRad = elevation * .pi / 180.0

        let camX = distance * cos(elRad) * sin(azRad)
        let camY = distance * sin(elRad)
        let camZ = distance * cos(elRad) * cos(azRad)

        let eye = SIMD3<Float>(camX, camY, camZ)
        let target = SIMD3<Float>(0, heightScale * 0.35, 0)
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

    /// Current smoothed height at (day, bucket), already multiplied by
    /// `heightScale`. Returns nil if the indices are out of range or the
    /// display grid hasn't been populated yet. Reads from the DISPLAY
    /// field (the one that's lerping), so the returned Y follows the mesh
    /// as it morphs.
    func surfaceYAt(day d: Int, bucket b: Int) -> Float? {
        guard !displayHeights.isEmpty,
              d >= 0, d < displayHeights.count,
              b >= 0, b < displayHeights[d].count else { return nil }
        return displayHeights[d][b] * heightScale
    }

    /// Final smoothed height at (day, bucket) — i.e. what `displayHeights`
    /// is lerping toward. Used by `PeakConnectors` so the spline always
    /// lands on the real peak even mid-morph. Without this, flipping mode
    /// to a month whose new top peak sat at a LOW cell in the previous
    /// mode leaves the spline end stuck near the base for ~1s while the
    /// mesh catches up.
    func surfaceTargetYAt(day d: Int, bucket b: Int) -> Float? {
        guard !targetHeights.isEmpty,
              d >= 0, d < targetHeights.count,
              b >= 0, b < targetHeights[d].count else { return nil }
        return targetHeights[d][b] * heightScale
    }

    /// Project a 3D world point into 2D view coordinates (origin top-left).
    /// Returns nil if the point is behind the camera. Used by the SwiftUI
    /// axis label overlay so labels stay glued to the corners of the cube.
    func project(_ point: SIMD3<Float>, viewSize: CGSize) -> CGPoint? {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        // Use the same MVP the renderer is currently using to draw the
        // surface. With orbit disabled this is stable and only depends on
        // the aspect ratio (which we already track via mtkView callbacks).
        let mvp = buildMVPMatrix()
        let clip = mvp * SIMD4<Float>(point.x, point.y, point.z, 1)
        guard clip.w > 0.0001 else { return nil }
        let ndcX = clip.x / clip.w
        let ndcY = clip.y / clip.w
        // NDC (-1..1) → view coords (0..size). Y is flipped.
        let x = (CGFloat(ndcX) * 0.5 + 0.5) * viewSize.width
        let y = (1.0 - (CGFloat(ndcY) * 0.5 + 0.5)) * viewSize.height
        return CGPoint(x: x, y: y)
    }

    /// World-space corner positions for the axis labels. Match the layout
    /// used in `appendAxes`. Exposed so the SwiftUI overlay can iterate
    /// without duplicating the layout constants.
    static let axisCubeXMin: Float = -1.05
    static let axisCubeXMax: Float =  1.05
    static let axisCubeZMin: Float = -1.05
    static let axisCubeZMax: Float =  1.05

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
}
