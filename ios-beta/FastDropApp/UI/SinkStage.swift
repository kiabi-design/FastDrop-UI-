import SwiftUI
import UIKit
import MetalKit

/// Один пузырь окна отправки: выбор (файл, папка, текст) и доля, уже переданная получателю.
struct SinkItem: Equatable {
    var key: String
    var emoji: String
    var bytes: Int
    var fraction: Double
    /// В капле больше одного файла — внутри показывается маленький «+».
    var multi: Bool = false
}

private func skClamp(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    return min(b, max(a, v))
}

private func skBack(_ x: CGFloat) -> CGFloat {
    let c: CGFloat = 1.70158
    let u = x - 1
    return 1 + (c + 1) * u * u * u + c * u * u
}

private let skMint = UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0.95)
private let skRed = UIColor(red: 1.0, green: 0.38, blue: 0.34, alpha: 0.95)

@MainActor
private final class SinkBubble {
    let key: String
    let r: CGFloat
    let ph: CGFloat
    let jitterA: CGFloat
    let jitterR: CGFloat
    let order: Int
    let t0: CGFloat
    var target: CGFloat = 0
    var shown: CGFloat = 0
    var absorbAt: CGFloat? = nil
    var gone = false
    var px: CGFloat = 0
    var py: CGFloat = 0
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var hasPrev = false
    let view: BubbleView
    let track = CAShapeLayer()
    let arc = CAShapeLayer()

    init(item: SinkItem, order: Int, t0: CGFloat) {
        let lg = CGFloat(log10(Double(max(item.bytes, 1))))
        let radius = 31 + 16 * skClamp((lg - 3) / 6, 0, 1)
        self.key = item.key
        self.order = order
        self.t0 = t0
        self.r = radius
        self.ph = CGFloat.random(in: 0..<6.28)
        self.jitterA = CGFloat.random(in: -0.18..<0.18)
        self.jitterR = CGFloat.random(in: 0.82..<1.0)
        self.view = BubbleView(radius: radius, text: item.emoji)

        view.rippleBox.isHidden = true
        view.isUserInteractionEnabled = false
        view.setMore(item.multi)

        let path = UIBezierPath(
            arcCenter: CGPoint(x: radius, y: radius),
            radius: radius + 7,
            startAngle: -CGFloat.pi / 2,
            endAngle: CGFloat.pi * 1.5,
            clockwise: true
        ).cgPath

        track.path = path
        track.fillColor = UIColor.clear.cgColor
        track.strokeColor = UIColor(red: 0.20, green: 0.66, blue: 0.34, alpha: 0.22).cgColor
        track.lineWidth = 3
        view.layer.addSublayer(track)

        arc.path = path
        arc.fillColor = UIColor.clear.cgColor
        arc.strokeColor = skMint.cgColor
        arc.lineWidth = 3
        arc.lineCap = .round
        arc.strokeEnd = 0
        view.layer.addSublayer(arc)
    }

    func setFailed(_ failed: Bool) {
        arc.strokeColor = (failed ? skRed : skMint).cgColor
    }
}

@MainActor
private final class SinkLinkProxy: NSObject {
    weak var target: SinkStageView?

    init(_ target: SinkStageView) {
        self.target = target
    }

    @objc func fire() {
        target?.tick()
    }
}

/// Окно отправки: пузырьки разлетаются по экрану, у каждого своё кольцо прогресса,
/// заполненный пузырь втягивается в «дыру» в центре.
@MainActor
final class SinkStageView: UIView {
    var finished = false
    var failed = false {
        didSet {
            if failed != oldValue { recolor() }
        }
    }

    private let holeR: CGFloat = 50
    private let gooView = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    private let gooRenderer = GooRenderer()
    private let hole = UIView()
    private let holeFill = CAGradientLayer()
    private let swirlHost = UIView()
    private let swirl = CAGradientLayer()
    private let fxLayer = UIView()

    private var bubbles: [SinkBubble] = []
    private var lastItems: [SinkItem] = []
    private var itemCount = 0
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        gooRenderer.attach(to: gooView, manual: true)
        gooRenderer.glowAlpha = 0.16
        addSubview(gooView)
        buildHole()
        addSubview(fxLayer)
        fxLayer.isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildHole() {
        let d = holeR * 2 - 4
        hole.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        hole.isUserInteractionEnabled = false
        hole.layer.cornerRadius = d / 2
        hole.layer.masksToBounds = true
        holeFill.frame = hole.bounds
        holeFill.type = .radial
        holeFill.colors = [
            UIColor.black.cgColor,
            UIColor(red: 0.01, green: 0.07, blue: 0.03, alpha: 1).cgColor,
        ]
        holeFill.startPoint = CGPoint(x: 0.5, y: 0.5)
        holeFill.endPoint = CGPoint(x: 1.0, y: 1.0)
        hole.layer.addSublayer(holeFill)
        addSubview(hole)

        let side = holeR * 2 + 22
        swirlHost.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        swirlHost.isUserInteractionEnabled = false
        swirl.frame = swirlHost.bounds
        swirl.type = .conic
        swirl.colors = [
            UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0).cgColor,
            UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0.6).cgColor,
            UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0).cgColor,
            UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0).cgColor,
        ]
        swirl.locations = [0, 0.35, 0.7, 1]
        swirl.startPoint = CGPoint(x: 0.5, y: 0.5)
        swirl.endPoint = CGPoint(x: 0.5, y: 0.0)

        let ringMask = CAShapeLayer()
        ringMask.frame = swirl.bounds
        ringMask.path = UIBezierPath(ovalIn: swirl.bounds.insetBy(dx: 5, dy: 5)).cgPath
        ringMask.fillColor = UIColor.clear.cgColor
        ringMask.strokeColor = UIColor.black.cgColor
        ringMask.lineWidth = 8
        swirl.mask = ringMask
        swirlHost.layer.addSublayer(swirl)
        addSubview(swirlHost)

        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * CGFloat.pi
        spin.duration = 4
        spin.repeatCount = .infinity
        swirlHost.layer.add(spin, forKey: "spin")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gooView.frame = bounds
        fxLayer.frame = bounds
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        hole.center = c
        swirlHost.center = c
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            if link == nil {
                let proxy = SinkLinkProxy(self)
                let l = CADisplayLink(target: proxy, selector: #selector(SinkLinkProxy.fire))
                l.add(to: .main, forMode: .common)
                link = l
            }
            lastTime = 0
            link?.isPaused = false
            setNeedsLayout()
        } else {
            link?.invalidate()
            link = nil
        }
    }

    private func recolor() {
        for b in bubbles { b.setFailed(failed) }
    }

    // MARK: Данные из SwiftUI

    func apply(_ items: [SinkItem]) {
        if items == lastItems { return }
        lastItems = items
        itemCount = items.count

        let t = CGFloat(CACurrentMediaTime())
        var keep = Set<String>()
        for it in items { keep.insert(it.key) }

        var survivors: [SinkBubble] = []
        for b in bubbles {
            if keep.contains(b.key) {
                survivors.append(b)
            } else {
                b.view.removeFromSuperview()
            }
        }
        bubbles = survivors

        for (i, it) in items.enumerated() {
            var existing: SinkBubble? = nil
            for b in bubbles where b.key == it.key { existing = b }
            if let b = existing {
                b.target = CGFloat(it.fraction)
            } else {
                let nb = SinkBubble(item: it, order: i, t0: t)
                nb.target = CGFloat(it.fraction)
                nb.setFailed(failed)
                nb.view.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
                fxLayer.addSubview(nb.view)
                bubbles.append(nb)
            }
        }
        link?.isPaused = false
    }

    // MARK: Кадр

    fileprivate func tick() {
        let now = CACurrentMediaTime()
        var dt = now - lastTime
        if lastTime == 0 { dt = 0.016 }
        if dt > 0.033 { dt = 0.033 }
        lastTime = now

        let t = CGFloat(now)
        let d = CGFloat(dt)
        let w = bounds.width
        let h = bounds.height
        if w < 1 || h < 1 { return }
        let cx = w / 2
        let cy = h / 2
        let total = max(itemCount, 1)

        var circles: [GooCircle] = []
        var bump: CGFloat = 0

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for b in bubbles {
            if b.gone {
                b.view.isHidden = true
                continue
            }

            // Разлёт: пузырьки вылетают из центра и расходятся по экрану.
            let delay = CGFloat(b.order) * 0.05
            let raw = skClamp((t - b.t0 - delay) / 0.95, 0, 1)
            let intro = skBack(raw)

            let slot: CGFloat = (CGFloat(b.order) + 0.5) / CGFloat(total)
            let angle: CGFloat = 2 * CGFloat.pi * slot + b.jitterA + t * 0.05
            let radiusX: CGFloat = max(w / 2 - b.r - 16, 40)
            let radiusY: CGFloat = max(h / 2 - b.r - 16, 40)
            let driftX: CGFloat = sin(t * 0.8 + b.ph) * 7
            let driftY: CGFloat = cos(t * 0.65 + b.ph * 1.2) * 7
            let homeX: CGFloat = cx + cos(angle) * radiusX * b.jitterR + driftX
            let homeY: CGFloat = cy + sin(angle) * radiusY * b.jitterR + driftY

            var x: CGFloat = cx + (homeX - cx) * intro
            var y: CGFloat = cy + (homeY - cy) * intro
            let grow: CGFloat = 0.35 + 0.65 * skClamp(raw * 1.4, 0, 1)
            let breathe: CGFloat = 1 + 0.06 * sin(t * 3 + b.ph)
            var k: CGFloat = grow * breathe

            // Кольцо плавно догоняет реальный прогресс.
            b.shown += (b.target - b.shown) * min(1, d * 8)
            if b.absorbAt == nil && b.target >= 0.999 && b.shown >= 0.985 {
                b.absorbAt = t
            }

            var ringAlpha: CGFloat = 1
            var labelAlpha: CGFloat = 1
            if let a = b.absorbAt {
                // Заполнился — втягивается в дыру.
                let q = skClamp((t - a) / 0.8, 0, 1)
                let pull = q * q * q
                x += (cx - x) * pull
                y += (cy - y) * pull
                k *= 1 - q * q
                ringAlpha = 1 - skClamp(q * 1.6, 0, 1)
                labelAlpha = 1 - skClamp(q * 2, 0, 1)
                bump = max(bump, q * q * (1 - q) * 4)
                if q >= 1 { b.gone = true }
            }

            let kk = max(k, 0.0001)

            // Скорость → капля вытягивается по движению (разлёт, втягивание в дыру).
            if b.hasPrev {
                let nvx = (x - b.px) / d
                let nvy = (y - b.py) / d
                let m = min(1, d * 10)
                b.vx += (nvx - b.vx) * m
                b.vy += (nvy - b.vy) * m
            }
            b.px = x
            b.py = y
            b.hasPrev = true
            let speed = (b.vx * b.vx + b.vy * b.vy).squareRoot()
            var stretch = min(0.5, speed / 900)
            if stretch < 0.03 { stretch = 0 }
            let jelly: CGFloat = 0.04 + 0.10 * min(1, speed / 450)
            if speed > 1 {
                b.view.setStretch(ux: b.vx / speed, uy: b.vy / speed, s: stretch)
            } else {
                b.view.setStretch(ux: 1, uy: 0, s: 0)
            }

            b.view.center = CGPoint(x: x, y: y)
            b.view.transform = CGAffineTransform(scaleX: kk, y: kk)
            b.view.setContentAlpha(labelAlpha)
            b.arc.strokeEnd = b.shown
            b.arc.opacity = Float(ringAlpha)
            b.track.opacity = Float(ringAlpha)

            let phaseA = t * 1.4 + b.ph * 1.7
            let phaseB = t * 0.95 + b.ph * 2.3
            circles.append(GooCircle(x: x, y: y, r: b.r * kk, amp: jelly * b.r * kk, a: phaseA, b: phaseB, vx: b.vx, vy: b.vy))
        }

        // Сама дыра — тоже «капля»: к ней тянутся перемычки от втягиваемых пузырьков.
        let finishBoost: CGFloat = finished ? 0.04 : 0
        let pulse = 1 + 0.03 * sin(t * 2) + 0.1 * bump + finishBoost
        circles.append(GooCircle(x: cx, y: cy, r: holeR * pulse, amp: 2.5, a: t * 1.1, b: t * 0.7))
        gooRenderer.circles = circles
        gooView.setNeedsDisplay()

        hole.transform = CGAffineTransform(scaleX: pulse, y: pulse)
        swirlHost.alpha = failed ? 0.25 : (finished ? 0.95 : 0.65)

        CATransaction.commit()
    }
}

struct SinkStage: UIViewRepresentable {
    let items: [SinkItem]
    let finished: Bool
    let failed: Bool

    func makeUIView(context: Context) -> SinkStageView {
        return SinkStageView(frame: .zero)
    }

    func updateUIView(_ view: SinkStageView, context: Context) {
        view.failed = failed
        view.finished = finished
        view.apply(items)
    }
}
