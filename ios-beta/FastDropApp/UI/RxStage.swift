import SwiftUI
import UIKit
import MetalKit

/// Файл, принимаемый (или уже принятый) в текущей серии.
struct RxFile: Equatable {
    let id: String
    var name: String
    var bytes: Int
    var received: Int
    var path: String?
    var done: Bool
}

private func rxClamp(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    return min(b, max(a, v))
}

private func rxBack(_ x: CGFloat) -> CGFloat {
    let c: CGFloat = 1.70158
    let u = x - 1
    return 1 + (c + 1) * u * u * u + c * u * u
}

private let rxMint = UIColor(red: 0.36, green: 0.78, blue: 0.50, alpha: 0.95)
private let rxRed = UIColor(red: 1.0, green: 0.38, blue: 0.34, alpha: 0.95)
private let rxSlotOrder: [Int] = [0, 5, 2, 7, 1, 6, 3, 8, 4, 9]
private let rxMaxDrops = 10

@MainActor
private final class RxDrop {
    let id = UUID().uuidString
    var fileIDs: [String]
    var needsSeriesEnd: Bool
    let r: CGFloat
    let ph: CGFloat
    let jitterA: CGFloat
    let jitterR: CGFloat
    var slot: Int
    let t0: CGFloat
    let origin: CGPoint
    var target: CGFloat = 0
    var shown: CGFloat = 0
    var done = false
    var pos = CGPoint.zero
    var px: CGFloat = 0
    var py: CGFloat = 0
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var hasPrev = false
    let view: BubbleView
    let track = CAShapeLayer()
    let arc = CAShapeLayer()
    let check = UILabel()

    init(bytes: Int, fileIDs: [String], slot: Int, origin: CGPoint, t0: CGFloat, needsSeriesEnd: Bool) {
        let lg = CGFloat(log10(Double(max(bytes, 1))))
        let radius = 31 + 16 * rxClamp((lg - 3) / 6, 0, 1)
        self.fileIDs = fileIDs
        self.needsSeriesEnd = needsSeriesEnd
        self.slot = slot
        self.origin = origin
        self.t0 = t0
        self.r = radius
        self.ph = CGFloat.random(in: 0..<6.28)
        self.jitterA = CGFloat.random(in: -0.14..<0.14)
        self.jitterR = CGFloat.random(in: 0.86..<1.0)
        self.view = BubbleView(radius: radius, text: "📄")

        view.rippleBox.isHidden = true
        view.setMore(fileIDs.count > 1)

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
        arc.strokeColor = rxMint.cgColor
        arc.lineWidth = 3
        arc.lineCap = .round
        arc.strokeEnd = 0
        view.layer.addSublayer(arc)

        // Галочка «принято» в правом верхнем углу капли.
        let size = radius * 0.4
        check.text = "✓"
        check.font = UIFont.systemFont(ofSize: radius * 0.3, weight: .heavy)
        check.textColor = .white
        check.textAlignment = .center
        check.backgroundColor = UIColor(red: 0.20, green: 0.62, blue: 0.34, alpha: 0.95)
        check.layer.cornerRadius = size / 2
        check.layer.masksToBounds = true
        check.frame = CGRect(x: 0, y: 0, width: size, height: size)
        check.center = CGPoint(x: radius + radius * 0.5, y: radius - radius * 0.5)
        check.isHidden = true
        check.isUserInteractionEnabled = false
        view.addSubview(check)
    }
}

@MainActor
private final class RxLinkProxy: NSObject {
    weak var target: RxStageView?

    init(_ target: RxStageView) {
        self.target = target
    }

    @objc func fire() {
        target?.tick()
    }
}

/// Окно приёма: каждый файл рождается каплей из «дыры» в центре и остаётся на экране.
/// Тап по капле открывает файл, удержание — папку, тап по капле с «+» делит её на 2–3 капли.
@MainActor
final class RxStageView: UIView {
    var onOpenFile: ((String) -> Void)?
    var onOpenFolder: ((String) -> Void)?
    var onToast: ((String) -> Void)?
    var seriesEnded = false
    var failed = false {
        didSet {
            if failed != oldValue { recolor() }
        }
    }
    var finished = false

    private let holeR: CGFloat = 50
    private let gooView = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    private let gooRenderer = GooRenderer()
    private let hole = UIView()
    private let holeFill = CAGradientLayer()
    private let swirlHost = UIView()
    private let swirl = CAGradientLayer()
    private let fxLayer = UIView()

    private var drops: [RxDrop] = []
    private var files: [RxFile] = []
    private var fileMap: [String: String] = [:]
    private var folderMap: [String: String] = [:]
    private var rr = 0
    private var birth: CGFloat = 0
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
                let proxy = RxLinkProxy(self)
                let l = CADisplayLink(target: proxy, selector: #selector(RxLinkProxy.fire))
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
        for d in drops where !d.done {
            d.arc.strokeColor = (failed ? rxRed : rxMint).cgColor
        }
    }

    // MARK: Данные из SwiftUI

    func apply(files newFiles: [RxFile]) {
        files = newFiles
        let t = CGFloat(CACurrentMediaTime())

        var present = Set<String>()
        for f in newFiles { present.insert(f.id) }

        // Убираем исчезнувшие файлы и опустевшие капли (новая серия).
        var kept: [RxDrop] = []
        for d in drops {
            d.fileIDs = d.fileIDs.filter { present.contains($0) }
            if d.fileIDs.isEmpty {
                d.view.removeFromSuperview()
            } else {
                kept.append(d)
            }
        }
        drops = kept
        fileMap = fileMap.filter { present.contains($0.key) }
        var alive = Set<String>()
        for d in drops { alive.insert(d.id) }
        folderMap = folderMap.filter { alive.contains($0.value) }

        for f in newFiles where fileMap[f.id] == nil {
            assign(f, t)
        }
        refresh()
        link?.isPaused = false
    }

    private func dropByID(_ id: String) -> RxDrop? {
        for d in drops where d.id == id { return d }
        return nil
    }

    private func fileByID(_ id: String) -> RxFile? {
        for f in files where f.id == id { return f }
        return nil
    }

    private func freeSlot() -> Int {
        var used = Set<Int>()
        for d in drops { used.insert(d.slot) }
        for s in rxSlotOrder where !used.contains(s) { return s }
        return 0
    }

    private func holeCenter() -> CGPoint {
        return CGPoint(x: bounds.midX, y: bounds.midY)
    }

    private func makeDrop(bytes: Int, fileIDs: [String], origin: CGPoint, t: CGFloat, needsSeriesEnd: Bool) -> RxDrop {
        let d = RxDrop(bytes: bytes, fileIDs: fileIDs, slot: freeSlot(), origin: origin, t0: t, needsSeriesEnd: needsSeriesEnd)
        d.view.onTap = { [weak self, weak d] in
            guard let self, let d else { return }
            self.tapped(d)
        }
        d.view.onLong = { [weak self, weak d] in
            guard let self, let d else { return }
            self.longPressed(d)
        }
        d.view.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
        d.view.center = origin
        fxLayer.addSubview(d.view)
        drops.append(d)
        return d
    }

    private func assign(_ f: RxFile, _ t: CGFloat) {
        var folderKey: String? = nil
        if let slash = f.name.firstIndex(of: "/") {
            folderKey = String(f.name[f.name.startIndex..<slash])
        }

        // Файлы одной папки собираются в одну каплю.
        if let key = folderKey, let did = folderMap[key], let d = dropByID(did) {
            d.fileIDs.append(f.id)
            d.needsSeriesEnd = true
            fileMap[f.id] = d.id
            return
        }

        if drops.count < rxMaxDrops {
            let d = makeDrop(bytes: f.bytes, fileIDs: [f.id], origin: holeCenter(), t: t, needsSeriesEnd: folderKey != nil)
            fileMap[f.id] = d.id
            if let key = folderKey { folderMap[key] = d.id }
            birth = 1
            return
        }

        // Лимит капель: файл вливается в уже существующую (по кругу).
        let target = drops[rr % drops.count]
        rr += 1
        target.fileIDs.append(f.id)
        target.needsSeriesEnd = true
        fileMap[f.id] = target.id
        if let key = folderKey { folderMap[key] = target.id }
    }

    /// Пересчёт прогресса и состояния каждой капли.
    private func refresh() {
        var byID: [String: RxFile] = [:]
        for f in files { byID[f.id] = f }

        for d in drops {
            var bytes = 0
            var received = 0
            var doneFiles = 0
            var firstName = ""
            for id in d.fileIDs {
                guard let f = byID[id] else { continue }
                if firstName.isEmpty { firstName = f.name }
                bytes += f.bytes
                received += f.done ? f.bytes : f.received
                if f.done { doneFiles += 1 }
            }
            d.target = bytes > 0 ? CGFloat(received) / CGFloat(bytes) : 0
            let allDone = doneFiles == d.fileIDs.count
            d.done = allDone && (!d.needsSeriesEnd || seriesEnded)
            d.view.setMore(d.fileIDs.count > 1)
            if d.fileIDs.count > 1 {
                d.view.setText("📦")
            } else if let first = d.fileIDs.first, let f = byID[first] {
                d.view.setText(BubbleGrouping.emojiFor(f.name))
            }
        }
    }

    // MARK: Жесты

    private func tapped(_ d: RxDrop) {
        Haptic.light()
        if d.fileIDs.count > 1 {
            split(d)
            return
        }
        guard let id = d.fileIDs.first, let f = fileByID(id) else { return }
        if f.done, let path = f.path {
            onOpenFile?(path)
        } else {
            onToast?("Файл ещё принимается")
        }
    }

    private func longPressed(_ d: RxDrop) {
        Haptic.medium()
        for id in d.fileIDs {
            if let f = fileByID(id), f.done, let path = f.path {
                onOpenFolder?(path)
                return
            }
        }
        onToast?("Папка появится, когда файл будет принят")
    }

    /// Тап по капле с несколькими файлами делит её на 2–3 капли.
    private func split(_ d: RxDrop) {
        let n = d.fileIDs.count
        var parts = min(3, n)
        let room = rxMaxDrops - drops.count + 1
        parts = min(parts, room)
        if parts < 2 {
            onToast?(namesText(d))
            return
        }

        let ids = d.fileIDs
        var chunks: [[String]] = []
        var start = 0
        for i in 0..<parts {
            let extra = i < (n % parts) ? 1 : 0
            let size = n / parts + extra
            chunks.append(Array(ids[start..<(start + size)]))
            start += size
        }

        d.fileIDs = chunks[0]
        let t = CGFloat(CACurrentMediaTime())
        for i in 1..<parts {
            var bytes = 0
            for id in chunks[i] {
                if let f = fileByID(id) { bytes += f.bytes }
            }
            let nd = makeDrop(bytes: bytes, fileIDs: chunks[i], origin: d.pos, t: t, needsSeriesEnd: d.needsSeriesEnd)
            for id in chunks[i] { fileMap[id] = nd.id }
        }
        birth = 1
        refresh()
        link?.isPaused = false
    }

    private func namesText(_ d: RxDrop) -> String {
        var names: [String] = []
        for id in d.fileIDs.prefix(2) {
            if let f = fileByID(id) { names.append((f.name as NSString).lastPathComponent) }
        }
        let rest = d.fileIDs.count - names.count
        var text = names.joined(separator: ", ")
        if rest > 0 { text += " и ещё \(rest)" }
        return text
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

        var circles: [GooCircle] = []

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for drop in drops {
            let raw = rxClamp((t - drop.t0) / 0.95, 0, 1)
            let intro = rxBack(raw)

            let slot: CGFloat = (CGFloat(drop.slot) + 0.5) / 10
            let angle: CGFloat = 2 * CGFloat.pi * slot + drop.jitterA + t * 0.05
            let radiusX: CGFloat = max(w / 2 - drop.r - 16, 40)
            let radiusY: CGFloat = max(h / 2 - drop.r - 16, 40)
            let driftX: CGFloat = sin(t * 0.8 + drop.ph) * 7
            let driftY: CGFloat = cos(t * 0.65 + drop.ph * 1.2) * 7
            let homeX: CGFloat = cx + cos(angle) * radiusX * drop.jitterR + driftX
            let homeY: CGFloat = cy + sin(angle) * radiusY * drop.jitterR + driftY

            let x: CGFloat = drop.origin.x + (homeX - drop.origin.x) * intro
            let y: CGFloat = drop.origin.y + (homeY - drop.origin.y) * intro
            let grow: CGFloat = 0.35 + 0.65 * rxClamp(raw * 1.4, 0, 1)
            let breathe: CGFloat = 1 + 0.06 * sin(t * 3 + drop.ph)
            let kk = max(grow * breathe, 0.0001)
            drop.pos = CGPoint(x: x, y: y)

            drop.shown += (drop.target - drop.shown) * min(1, d * 8)

            if drop.hasPrev {
                let nvx = (x - drop.px) / d
                let nvy = (y - drop.py) / d
                let m = min(1, d * 10)
                drop.vx += (nvx - drop.vx) * m
                drop.vy += (nvy - drop.vy) * m
            }
            drop.px = x
            drop.py = y
            drop.hasPrev = true
            let speed = (drop.vx * drop.vx + drop.vy * drop.vy).squareRoot()
            var stretch = min(0.5, speed / 900)
            if stretch < 0.03 { stretch = 0 }
            let jelly: CGFloat = 0.04 + 0.10 * min(1, speed / 450)

            drop.view.center = CGPoint(x: x, y: y)
            drop.view.transform = CGAffineTransform(scaleX: kk, y: kk)
            if speed > 1 {
                drop.view.setStretch(ux: drop.vx / speed, uy: drop.vy / speed, s: stretch)
            } else {
                drop.view.setStretch(ux: 1, uy: 0, s: 0)
            }

            drop.arc.strokeEnd = drop.shown
            if drop.done {
                drop.arc.strokeColor = rxMint.cgColor
            } else if failed {
                drop.arc.strokeColor = rxRed.cgColor
            }
            drop.check.isHidden = !drop.done

            let phaseA = t * 1.4 + drop.ph * 1.7
            let phaseB = t * 0.95 + drop.ph * 2.3
            circles.append(GooCircle(x: x, y: y, r: drop.r * kk, amp: jelly * drop.r * kk, a: phaseA, b: phaseB, vx: drop.vx, vy: drop.vy))
        }

        birth = max(0, birth - d * 1.8)
        let finishBoost: CGFloat = finished ? 0.04 : 0
        let pulse = 1 + 0.03 * sin(t * 2) + 0.12 * birth + finishBoost
        circles.append(GooCircle(x: cx, y: cy, r: holeR * pulse, amp: 2.5, a: t * 1.1, b: t * 0.7))
        gooRenderer.circles = circles
        gooView.setNeedsDisplay()

        hole.transform = CGAffineTransform(scaleX: pulse, y: pulse)
        swirlHost.alpha = failed ? 0.25 : (finished ? 0.95 : 0.65)

        CATransaction.commit()
    }
}

struct RxStage: UIViewRepresentable {
    let files: [RxFile]
    let seriesEnded: Bool
    let failed: Bool
    let onOpenFile: (String) -> Void
    let onOpenFolder: (String) -> Void
    let onToast: (String) -> Void

    func makeUIView(context: Context) -> RxStageView {
        return RxStageView(frame: .zero)
    }

    func updateUIView(_ view: RxStageView, context: Context) {
        view.onOpenFile = onOpenFile
        view.onOpenFolder = onOpenFolder
        view.onToast = onToast
        view.failed = failed
        view.finished = seriesEnded
        view.seriesEnded = seriesEnded
        view.apply(files: files)
    }
}
