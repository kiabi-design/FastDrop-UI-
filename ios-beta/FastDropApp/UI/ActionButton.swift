import UIKit
import MetalKit

/// Состояния кнопки (как у Action Button в Liquid Glass):
/// idle — стрелка плавает отдельной каплей; merged — капля втянулась в тело;
/// pending — вместо стрелки спиннер; success — галочка рисуется, стекло «набухает» и вспыхивает.
enum ActionButtonState {
    case idle
    case merged
    case pending
    case success
}

@MainActor
private final class ActionLinkProxy: NSObject {
    weak var target: ActionButtonView?

    init(_ target: ActionButtonView) {
        self.target = target
    }

    @objc func fire() {
        target?.tick()
    }
}

/// Тело кнопки и капля со стрелкой рисуются одной «жидкой» формой (Metal), поэтому между ними
/// тянется перемычка; значки (стрелка, спиннер, галочка) — обычные слои поверх.
@MainActor
final class ActionButtonView: UIView {
    private(set) var state: ActionButtonState = .idle

    private let bodyR: CGFloat = 42
    private let margin: CGFloat = 70
    private let gooView = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    private let renderer = GooRenderer()
    private let plane = UIImageView()
    private let spinner = CAShapeLayer()
    private let check = CAShapeLayer()

    private var stateStart: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0
    private var melt: CGFloat = 0
    private var meltVelocity: CGFloat = 0
    private var prevDrop = CGPoint.zero
    private var hasPrev = false
    private var dropVX: CGFloat = 0
    private var dropVY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        renderer.color = SIMD4<Float>(0.20, 0.46, 0.88, 1)
        renderer.bodyAlpha = 0.80
        renderer.color2 = SIMD4<Float>(0.09, 0.28, 0.64, 0.55)
        renderer.rimAlpha = 0.9
        renderer.glowAlpha = 0
        renderer.smoothing = 26
        renderer.attach(to: gooView, manual: true, fragment: "buttonGooFragment")
        gooView.frame = CGRect(
            x: -margin,
            y: -margin,
            width: frame.width + 2 * margin,
            height: frame.height + 2 * margin
        )
        addSubview(gooView)

        let config = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        plane.image = UIImage(systemName: "paperplane", withConfiguration: config)
        plane.tintColor = .white
        plane.contentMode = .center
        plane.bounds = CGRect(x: 0, y: 0, width: 44, height: 44)
        plane.center = CGPoint(x: bodyR, y: bodyR)
        addSubview(plane)

        let center = CGPoint(x: bodyR, y: bodyR)

        spinner.path = UIBezierPath(
            arcCenter: .zero,
            radius: 14,
            startAngle: 0,
            endAngle: CGFloat.pi * 1.5,
            clockwise: true
        ).cgPath
        spinner.position = center
        spinner.fillColor = UIColor.clear.cgColor
        spinner.strokeColor = UIColor.white.cgColor
        spinner.lineWidth = 3.2
        spinner.lineCap = .round
        spinner.isHidden = true
        layer.addSublayer(spinner)

        let tick = UIBezierPath()
        tick.move(to: CGPoint(x: -10, y: 1))
        tick.addLine(to: CGPoint(x: -3, y: 8))
        tick.addLine(to: CGPoint(x: 11, y: -8))
        check.path = tick.cgPath
        check.position = center
        check.fillColor = UIColor.clear.cgColor
        check.strokeColor = UIColor.white.cgColor
        check.lineWidth = 3.8
        check.lineCap = .round
        check.lineJoin = .round
        check.strokeEnd = 0
        check.isHidden = true
        layer.addSublayer(check)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            if link == nil {
                let proxy = ActionLinkProxy(self)
                let l = CADisplayLink(target: proxy, selector: #selector(ActionLinkProxy.fire))
                l.add(to: .main, forMode: .common)
                link = l
            }
            lastTime = 0
            link?.isPaused = false
        } else {
            link?.invalidate()
            link = nil
        }
    }

    // MARK: Состояния

    func setState(_ newState: ActionButtonState) {
        if newState == state { return }
        state = newState
        stateStart = CACurrentMediaTime()

        switch newState {
        case .idle, .merged:
            spinner.removeAllAnimations()
            spinner.isHidden = true
            check.isHidden = true
            UIView.animate(withDuration: 0.2) { self.plane.alpha = 1 }

        case .pending:
            check.isHidden = true
            UIView.animate(withDuration: 0.15) { self.plane.alpha = 0 }
            spinner.isHidden = false
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = 2 * CGFloat.pi
            spin.duration = 0.9
            spin.repeatCount = .infinity
            spinner.add(spin, forKey: "spin")

        case .success:
            spinner.removeAllAnimations()
            spinner.isHidden = true
            plane.alpha = 0
            check.isHidden = false
            check.strokeEnd = 1
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.duration = 0.42
            draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
            check.add(draw, forKey: "draw")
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

        // Пружина: 0 — капля отдельно, 1 — слилась с телом (при выходе слегка «выпрыгивает»).
        let target: CGFloat = state == .idle ? 0 : 1
        meltVelocity += (130 * (target - melt) - 15 * meltVelocity) * d
        melt += meltVelocity * d
        let m = min(max(melt, 0), 1)

        // Положение капли: плавает вверх-вправо от тела.
        let theta: CGFloat = -0.62 + 0.18 * sin(t * 1.1)
        let sep: CGFloat = 76 + 5 * sin(t * 1.7)
        let dist = sep * (1 - melt)
        let dx = cos(theta) * dist
        let dy = sin(theta) * dist

        // Успех: стекло «набухает» и загорается.
        var swell: CGFloat = 1
        var flash: Float = 0
        if state == .success {
            let q = min(max(CGFloat(now - stateStart) / 0.55, 0), 1)
            swell = 1 + 0.14 * sin(q * CGFloat.pi)
            flash = Float(max(0, 1 - (now - stateStart) / 0.9))
        }

        let cx = bodyR + margin
        let cy = bodyR + margin
        let dropX = cx + dx
        let dropY = cy + dy

        // Скорость капли: при втягивании она вытягивается вдоль движения.
        if hasPrev {
            let nvx = (dropX - prevDrop.x) / d
            let nvy = (dropY - prevDrop.y) / d
            let mix = min(1, d * 10)
            dropVX += (nvx - dropVX) * mix
            dropVY += (nvy - dropVY) * mix
        }
        prevDrop = CGPoint(x: dropX, y: dropY)
        hasPrev = true

        let breathe: CGFloat = 1 + 0.06 * sin(t * 2.3)
        let dropR: CGFloat = 20 * breathe * (1 - 0.3 * m)

        var circles: [GooCircle] = []
        circles.append(GooCircle(x: cx, y: cy, r: bodyR * swell, amp: 1.2, a: t * 1.3, b: t * 0.9))
        circles.append(GooCircle(x: dropX, y: dropY, r: dropR, amp: 1.0, a: t * 1.7, b: t * 1.1, vx: dropVX, vy: dropVY))
        renderer.circles = circles
        renderer.flash = flash
        gooView.setNeedsDisplay()

        // Стрелка едет вместе с каплей и растёт, когда та втягивается в тело.
        plane.center = CGPoint(x: bodyR + dx, y: bodyR + dy)
        let scale: CGFloat = 0.62 + 0.38 * m
        let tilt = CGAffineTransform(rotationAngle: -8 * CGFloat.pi / 180)
        plane.transform = tilt.scaledBy(x: scale, y: scale)

        let settled = abs(target - melt) < 0.002 && abs(meltVelocity) < 0.01
        let busyAnimating = state == .success || !settled
        link?.preferredFramesPerSecond = busyAnimating ? 60 : 30
    }
}
