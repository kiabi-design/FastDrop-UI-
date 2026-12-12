import SwiftUI
import MetalKit

struct GooCircle {
    var x: Float
    var y: Float
    var r: Float
    var amp: Float
    var cosA: Float
    var sinA: Float
    var cosB: Float
    var sinB: Float
    var ux: Float
    var uy: Float
    var stretch: Float

    /// amp — амплитуда «дыхания» формы (в пунктах), a и b — фазы двух гармоник,
    /// vx/vy — скорость (пт/с): капля вытягивается вдоль движения.
    init(x: CGFloat, y: CGFloat, r: CGFloat, amp: CGFloat = 0, a: CGFloat = 0, b: CGFloat = 0,
         vx: CGFloat = 0, vy: CGFloat = 0) {
        self.x = Float(x)
        self.y = Float(y)
        self.r = Float(r)
        self.amp = Float(amp)
        self.cosA = Float(cos(a))
        self.sinA = Float(sin(a))
        self.cosB = Float(cos(b))
        self.sinB = Float(sin(b))

        let speed = (vx * vx + vy * vy).squareRoot()
        var s = min(0.5, speed / 900)
        if s < 0.03 { s = 0 }
        self.stretch = Float(s)
        if speed > 0.5 {
            self.ux = Float(vx / speed)
            self.uy = Float(vy / speed)
        } else {
            self.ux = 1
            self.uy = 0
        }
    }
}

struct GooUniforms {
    var color: SIMD4<Float>
    var width: Float
    var height: Float
    var count: Float
    var k: Float
    var glowAlpha: Float
    var glowBlur: Float
    var glowShift: Float
    var rim: Float
    var color2: SIMD4<Float>
    var extra: SIMD4<Float>
}

/// Рисует «жидкие» круги в прозрачный MTKView.
/// manual = true: кадр рисуется по `setNeedsDisplay()` (кадрами управляет владелец).
/// manual = false: MTKView сам рисует 60 к/с, круги берутся из `provider`.
final class GooRenderer: NSObject, MTKViewDelegate {
    var circles: [GooCircle] = []
    var provider: ((CFTimeInterval, CGSize) -> [GooCircle])?
    var color = SIMD4<Float>(0.22, 0.48, 0.92, 1)
    var bodyAlpha: Float = 0.36
    var rimAlpha: Float = 0.62
    var glowAlpha: Float = 0.2
    var smoothing: Float = 34
    /// Для кнопки: цвет внизу справа (rgb + прозрачность); без него тело одноцветное.
    var color2: SIMD4<Float>? = nil
    /// Вспышка света (0…1) при успехе.
    var flash: Float = 0

    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?

    func attach(to view: MTKView, manual: Bool, fragment: String = "gooFragment") {
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.contentScaleFactor = 2.0
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.isPaused = manual
        view.enableSetNeedsDisplay = manual
        view.delegate = self

        guard let device = view.device,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "gooVertex"),
              let fragmentFunction = library.makeFunction(name: fragment) else { return }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragmentFunction
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        self.pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        self.queue = queue
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline, let queue,
              view.bounds.width > 1, view.bounds.height > 1,
              let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        var list: [GooCircle] = circles
        if let provider {
            list = provider(CACurrentMediaTime(), view.bounds.size)
        }

        var packed: [SIMD4<Float>] = []
        for c in list.prefix(48) {
            packed.append(SIMD4<Float>(c.x, c.y, c.r, c.amp))
            packed.append(SIMD4<Float>(c.cosA, c.sinA, c.cosB, c.sinB))
            packed.append(SIMD4<Float>(c.ux, c.uy, c.stretch, 0))
        }
        if packed.isEmpty {
            packed.append(SIMD4<Float>(0, 0, 0, 0))
            packed.append(SIMD4<Float>(0, 0, 0, 0))
            packed.append(SIMD4<Float>(0, 0, 0, 0))
        }

        let bodyColor = SIMD4<Float>(color.x, color.y, color.z, bodyAlpha)
        var uniforms = GooUniforms(
            color: bodyColor,
            width: Float(view.bounds.width),
            height: Float(view.bounds.height),
            count: Float(list.prefix(48).count),
            k: smoothing,
            glowAlpha: glowAlpha,
            glowBlur: 16,
            glowShift: 6,
            rim: rimAlpha,
            color2: color2 ?? bodyColor,
            extra: SIMD4<Float>(flash, 0, 0, 0)
        )

        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<GooUniforms>.stride, index: 0)
        packed.withUnsafeBytes { raw in
            enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 1)
        }
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

/// SwiftUI-обёртка: сама анимируется, круги приходят из `provider(время, размер)`.
struct GooView: UIViewRepresentable {
    let provider: (CFTimeInterval, CGSize) -> [GooCircle]
    var glowAlpha: Float = 0.22
    var active: Bool = true

    func makeCoordinator() -> GooRenderer { GooRenderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        context.coordinator.attach(to: view, manual: false)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let renderer = context.coordinator
        renderer.provider = provider
        renderer.glowAlpha = glowAlpha
        view.isPaused = !active
    }
}
