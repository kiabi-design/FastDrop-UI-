import SwiftUI
import MetalKit

// MARK: - Данные волн (точки взяты из Flutter-версии, liquid_glass.dart)

struct BGUniforms {
    var width: Float
    var height: Float
    var time: Float
    var energy: Float
    var white: Float
    var p0: Float = 0
    var p1: Float = 0
    var p2: Float = 0
}

struct WaveInfo {
    var xmin: Float
    var xmax: Float
    var a0: Float
    var a1: Float
    var a2: Float
    var scale: Float
    var phase: Float
    var pad: Float = 0
}

enum WaveData {
    static let sampleCount = 129

    private static let waveA: [SIMD2<Float>] = [
        [1.0068, 0.1893], [0.9155, 0.1934], [0.8216, 0.2086], [0.7512, 0.2302], [0.6925, 0.2546],
        [0.6338, 0.2817], [0.5751, 0.3169], [0.5164, 0.3467], [0.4460, 0.3765], [0.3873, 0.4009],
        [0.2934, 0.4252], [0.1761, 0.4523], [0.0704, 0.4794], [-0.0056, 0.5011],
    ]
    private static let waveB: [SIMD2<Float>] = [
        [-0.0094, 0.3677], [0.1174, 0.3548], [0.3169, 0.3413], [0.4695, 0.3304], [0.5516, 0.3142], [0.6338, 0.2844],
    ]
    private static let waveC: [SIMD2<Float>] = [
        [1.0058, 0.4078], [0.9272, 0.4605], [0.8333, 0.5038], [0.7394, 0.5336],
    ]
    private static let waveD: [SIMD2<Float>] = [
        [-0.0113, 0.9761], [0.1408, 0.9263], [0.2347, 0.9144], [0.3521, 0.9209], [0.4695, 0.9399],
        [0.5634, 0.9491], [0.6338, 0.9480], [0.7277, 0.9290], [0.8216, 0.9155], [0.9272, 0.9101], [1.0058, 0.9148],
    ]
    private static let waveE: [SIMD2<Float>] = [
        [0.4577, 1.0076], [0.5282, 0.9832], [0.5869, 0.9642], [0.6338, 0.9491],
    ]

    /// (точки, альфы градиента, масштаб ширины)
    private static let waves: [([SIMD2<Float>], [Float], Float)] = [
        (waveA, [0.10, 0.45, 1.00], 1.0),
        (waveB, [0.10, 0.25, 0.45], 0.8),
        (waveC, [0.00, 0.03, 0.08], 0.7),
        (waveD, [0.20, 0.80, 1.00], 1.0),
        (waveE, [0.15, 0.55, 0.95], 0.85),
    ]

    /// Кривая Catmull-Rom → кубический Безье (как _WavesPainter._path), пересэмплированная по x.
    private static func resample(_ pts: [SIMD2<Float>]) -> (xmin: Float, xmax: Float, ys: [Float]) {
        let n = pts.count
        func pt(_ i: Int) -> SIMD2<Float> { pts[max(0, min(n - 1, i))] }

        var dense: [SIMD2<Float>] = []
        for i in 0..<(n - 1) {
            let p0 = pt(i - 1), p1 = pt(i), p2 = pt(i + 1), p3 = pt(i + 2)
            let c1 = p1 + (p2 - p0) / 6
            let c2 = p2 - (p3 - p1) / 6
            let steps = 32
            for s in 0..<steps {
                let t = Float(s) / Float(steps)
                let m = 1 - t
                let a = p1 * (m * m * m)
                let b = c1 * (3 * m * m * t)
                let c = c2 * (3 * m * t * t)
                let d = p2 * (t * t * t)
                dense.append(a + b + c + d)
            }
        }
        dense.append(pts[n - 1])
        if let f = dense.first, let l = dense.last, f.x > l.x { dense.reverse() }

        let xmin = dense.first?.x ?? 0
        let xmax = dense.last?.x ?? 1
        var ys = [Float](repeating: 0, count: sampleCount)
        var j = 0
        for k in 0..<sampleCount {
            let x = xmin + (xmax - xmin) * Float(k) / Float(sampleCount - 1)
            while j < dense.count - 2 && dense[j + 1].x < x { j += 1 }
            let a = dense[j], b = dense[j + 1]
            let span = b.x - a.x
            let f: Float = span > 1e-6 ? min(max((x - a.x) / span, 0), 1) : 0
            ys[k] = a.y + (b.y - a.y) * f
        }
        return (xmin, xmax, ys)
    }

    static func build() -> (infos: [WaveInfo], flat: [Float]) {
        var infos: [WaveInfo] = []
        var flat: [Float] = []
        for (index, w) in waves.enumerated() {
            let s = resample(w.0)
            infos.append(WaveInfo(xmin: s.xmin, xmax: s.xmax, a0: w.1[0], a1: w.1[1], a2: w.1[2],
                                  scale: w.2, phase: Float(index) * 1.3))
            flat.append(contentsOf: s.ys)
        }
        return (infos, flat)
    }
}

// MARK: - Рендерер

final class WaveRenderer: NSObject, MTKViewDelegate {
    var isWhite = false
    var targetEnergy: Float = 0

    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var waveBuffer: MTLBuffer?
    private var curveBuffer: MTLBuffer?

    private var energy: Float = 0
    private var flow: Float = 0
    private var lastTime = CACurrentMediaTime()

    func attach(to view: MTKView) {
        guard let device = view.device,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "bgVertex"),
              let fragment = library.makeFunction(name: "bgFragment") else { return }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragment
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        self.queue = queue

        let data = WaveData.build()
        waveBuffer = data.infos.withUnsafeBytes {
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
        curveBuffer = data.flat.withUnsafeBytes {
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue, let waveBuffer, let curveBuffer,
              view.bounds.width > 1, view.bounds.height > 1,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastTime, 0.1))
        lastTime = now
        energy += (targetEnergy - energy) * min(1, dt * 3.0)
        flow += dt * (0.35 + 1.6 * energy)

        var uniforms = BGUniforms(
            width: Float(view.bounds.width),
            height: Float(view.bounds.height),
            time: flow,
            energy: energy,
            white: isWhite ? 1 : 0
        )

        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<BGUniforms>.stride, index: 0)
        enc.setFragmentBuffer(waveBuffer, offset: 0, index: 1)
        enc.setFragmentBuffer(curveBuffer, offset: 0, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

// MARK: - SwiftUI-обёртка

struct MetalBackgroundView: UIViewRepresentable {
    var isWhite: Bool
    var energy: Double
    var active: Bool

    func makeCoordinator() -> WaveRenderer { WaveRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isOpaque = true
        view.contentScaleFactor = 2.0
        view.preferredFramesPerSecond = 30
        view.enableSetNeedsDisplay = false
        view.isPaused = !active
        view.isUserInteractionEnabled = false
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let renderer = context.coordinator
        renderer.isWhite = isWhite
        renderer.targetEnergy = Float(energy)
        view.isPaused = !active
        view.preferredFramesPerSecond = energy > 0.02 ? 60 : 30
    }
}
