import SwiftUI
import UIKit
import MetalKit

// MARK: - Группы: один пузырь = один выбор (файл, папка или текст)

struct BubbleGroup: Equatable {
    var key: String
    var keys: [String]
    var name: String
    var bytes: Int
    var count: Int
    var emoji: String
}

enum BubbleGrouping {
    static let maxBubbles = 10

    static func key(for item: OutgoingItem) -> String {
        if let slash = item.relativeName.firstIndex(of: "/") {
            return "dir:" + String(item.relativeName[item.relativeName.startIndex..<slash])
        }
        return "item:" + item.id.uuidString
    }

    static func groups(from queue: [OutgoingItem]) -> [BubbleGroup] {
        var order: [String] = []
        var map: [String: BubbleGroup] = [:]
        for item in queue {
            let k = key(for: item)
            if var g = map[k] {
                g.bytes += item.sizeBytes
                g.count += 1
                map[k] = g
            } else {
                order.append(k)
                let isDir = k.hasPrefix("dir:")
                let name = isDir ? String(k.dropFirst(4)) : item.displayName
                var emoji = "📄"
                if isDir {
                    emoji = "📁"
                } else if item.isText {
                    emoji = "📝"
                } else {
                    emoji = emojiFor(name)
                }
                map[k] = BubbleGroup(key: k, keys: [k], name: name, bytes: item.sizeBytes, count: 1, emoji: emoji)
            }
        }

        var list: [BubbleGroup] = []
        for k in order {
            if let g = map[k] { list.append(g) }
        }
        if list.count <= maxBubbles { return list }

        // Больше капель не появляется: лишние выборы вливаются в уже существующие (по кругу).
        var result = Array(list.prefix(maxBubbles))
        let extra = Array(list.dropFirst(maxBubbles))
        for (offset, g) in extra.enumerated() {
            let target = offset % maxBubbles
            result[target].keys.append(contentsOf: g.keys)
            result[target].bytes += g.bytes
            result[target].count += g.count
        }
        return result
    }

    static func emojiFor(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "heic", "jpg", "jpeg", "png", "gif", "webp", "tiff", "bmp": return "🖼"
        case "mov", "mp4", "mkv", "avi", "m4v", "webm": return "🎬"
        case "flac", "mp3", "wav", "m4a", "aac", "ogg": return "🎵"
        case "zip", "rar", "7z", "tar", "gz", "dmg", "ipa": return "📦"
        case "txt", "md", "rtf": return "📝"
        case "key", "ppt", "pptx", "xls", "xlsx", "numbers", "csv": return "📊"
        default: return "📄"
        }
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10
        let m100 = n % 100
        if m10 == 1 && m100 != 11 { return one }
        if m10 >= 2 && m10 <= 4 && !(m100 >= 12 && m100 <= 14) { return few }
        return many
    }
}

enum IPCheck {
    static func isValidIPv4(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count != 4 { return false }
        for part in parts {
            if part.isEmpty || part.count > 3 { return false }
            for ch in part {
                if ch < "0" || ch > "9" { return false }
            }
            guard let n = Int(part), n <= 255 else { return false }
        }
        return true
    }
}

/// Прозрачность основного интерфейса меняется по мере протягивания кнопки отправки.
final class StageBridge: ObservableObject {
    @Published var fade: CGFloat = 0
    /// Невидимое UIView-«якорь» на месте сцены: из него сцена берёт актуальные границы.
    weak var anchor: UIView?
}

/// Ставится фоном под область сцены в SwiftUI и сообщает её положение пузырькам.
struct StageAnchor: UIViewRepresentable {
    let bridge: StageBridge

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        bridge.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        bridge.anchor = view
    }
}

// MARK: - Математика (как в JS-концепте)

private func stClamp(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
    return min(b, max(a, v))
}

private func stSmooth(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = stClamp((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
}

private func stBack(_ x: CGFloat) -> CGFloat {
    let c: CGFloat = 1.70158
    let u = x - 1
    return 1 + (c + 1) * u * u * u + c * u * u
}

private let stageAccent = UIColor(red: 0.24, green: 0.50, blue: 0.88, alpha: 1)

// MARK: - Пузырь

@MainActor
final class BubbleView: UIView {
    let rippleBox = UIView()
    let label = UILabel()
    var onTap: (() -> Void)?
    var onLong: (() -> Void)?
    private let radius: CGFloat
    private let ring = UIView()
    private let glow = CAGradientLayer()
    private let shade = CAGradientLayer()
    private let spec = CALayer()
    private let badge = UILabel()

    init(radius: CGFloat, text: String) {
        self.radius = radius
        super.init(frame: CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2))
        backgroundColor = .clear

        rippleBox.frame = bounds
        rippleBox.isUserInteractionEnabled = false
        addSubview(rippleBox)

        ring.frame = bounds
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = radius
        ring.layer.borderWidth = 2
        ring.layer.borderColor = stageAccent.cgColor
        rippleBox.addSubview(ring)

        // Объём капли: тёмный край снизу-справа, мягкий блик и маленький «глинт».
        shade.frame = bounds
        shade.type = .radial
        shade.colors = [UIColor(white: 0, alpha: 0).cgColor, UIColor(white: 0, alpha: 0.22).cgColor]
        shade.startPoint = CGPoint(x: 0.4, y: 0.35)
        shade.endPoint = CGPoint(x: 1.02, y: 0.97)
        shade.cornerRadius = radius
        layer.addSublayer(shade)

        glow.frame = bounds
        glow.type = .radial
        glow.colors = [UIColor(white: 1, alpha: 0.55).cgColor, UIColor(white: 1, alpha: 0).cgColor]
        glow.startPoint = CGPoint(x: 0.35, y: 0.30)
        glow.endPoint = CGPoint(x: 0.942, y: 0.892)
        glow.cornerRadius = radius
        layer.addSublayer(glow)

        spec.frame = CGRect(x: radius * 0.42, y: radius * 0.26, width: radius * 0.38, height: radius * 0.2)
        spec.cornerRadius = radius * 0.1
        spec.backgroundColor = UIColor(white: 1, alpha: 0.5).cgColor
        spec.transform = CATransform3DMakeRotation(-0.55, 0, 0, 1)
        layer.addSublayer(spec)

        label.frame = bounds
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
        setText(text)

        // Маленький «+» внутри капли: в ней больше одного файла.
        let badgeSize = radius * 0.4
        badge.text = "+"
        badge.font = UIFont.systemFont(ofSize: radius * 0.36, weight: .heavy)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.backgroundColor = UIColor(white: 0, alpha: 0.38)
        badge.layer.cornerRadius = badgeSize / 2
        badge.layer.masksToBounds = true
        badge.frame = CGRect(x: 0, y: 0, width: badgeSize, height: badgeSize)
        badge.center = CGPoint(x: radius + radius * 0.5, y: radius + radius * 0.5)
        badge.isHidden = true
        badge.isUserInteractionEnabled = false
        addSubview(badge)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
        let long = UILongPressGestureRecognizer(target: self, action: #selector(handleLong(_:)))
        long.minimumPressDuration = 0.6
        addGestureRecognizer(long)

        startRipple(on: ring.layer, duration: 1.8)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Блик и тень вытягиваются вместе с каплей (направление движения + степень).
    func setStretch(ux: CGFloat, uy: CGFloat, s: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if s < 0.01 {
            glow.setAffineTransform(.identity)
            shade.setAffineTransform(.identity)
        } else {
            let angle = atan2(uy, ux)
            let toAxis = CGAffineTransform(rotationAngle: -angle)
            let scale = CGAffineTransform(scaleX: 1 + s, y: 1 / (1 + s).squareRoot())
            let back = CGAffineTransform(rotationAngle: angle)
            let t = toAxis.concatenating(scale).concatenating(back)
            glow.setAffineTransform(t)
            shade.setAffineTransform(t)
        }
        CATransaction.commit()
    }

    func setMore(_ more: Bool) {
        badge.isHidden = !more
    }

    func setContentAlpha(_ a: CGFloat) {
        label.alpha = a
        badge.alpha = a
    }

    func setText(_ text: String) {
        if text.hasPrefix("+") {
            label.font = UIFont.systemFont(ofSize: radius * 0.62, weight: .bold)
            label.textColor = .white
        } else {
            label.font = UIFont.systemFont(ofSize: radius * 0.9)
        }
        label.text = text
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = point.x - bounds.midX
        let dy = point.y - bounds.midY
        return (dx * dx + dy * dy).squareRoot() <= radius
    }

    @objc private func handleTap() {
        onTap?()
    }

    @objc private func handleLong(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { onLong?() }
    }
}

@MainActor
private func startRipple(on layer: CALayer, duration: CFTimeInterval) {
    let scale = CABasicAnimation(keyPath: "transform.scale")
    scale.fromValue = 1.05
    scale.toValue = 1.75
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0.4
    fade.toValue = 0.0
    let group = CAAnimationGroup()
    group.animations = [scale, fade]
    group.duration = duration
    group.repeatCount = .infinity
    group.timingFunction = CAMediaTimingFunction(name: .easeOut)
    group.timeOffset = Double.random(in: 0..<duration)
    layer.add(group, forKey: "ripple")
}

@MainActor
private final class Bubble {
    let key: String
    var keys: [String]
    var name: String
    var bytes: Int
    var count: Int
    let r: CGFloat
    let hx: CGFloat
    let hy: CGFloat
    let ph: CGFloat
    let t0: CGFloat
    var removedAt: CGFloat? = nil
    var px: CGFloat = 0
    var py: CGFloat = 0
    var vx: CGFloat = 0
    var vy: CGFloat = 0
    var hasPrev = false
    let view: BubbleView

    init(group: BubbleGroup, r: CGFloat, hx: CGFloat, hy: CGFloat, t0: CGFloat) {
        self.key = group.key
        self.keys = group.keys
        self.name = group.name
        self.bytes = group.bytes
        self.count = group.count
        self.r = r
        self.hx = hx
        self.hy = hy
        self.ph = CGFloat.random(in: 0..<6.28)
        self.t0 = t0
        self.view = BubbleView(radius: r, text: group.emoji)
    }
}

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var target: SendStageView?

    init(_ target: SendStageView) {
        self.target = target
    }

    @objc func fire() {
        target?.tick()
    }
}

// MARK: - Сцена: пузырьки + кнопка «потяни к центру»

@MainActor
final class SendStageView: UIView {
    var onTrigger: (() -> Void)?
    var onTip: ((String) -> Void)?
    var onRemove: (([String]) -> Void)?
    var onToast: ((String) -> Void)?
    weak var bridge: StageBridge?

    var hasFiles = false {
        didSet {
            refreshHint()
            // Все файлы отправлены: галочка, «набухание» и вспышка.
            if triggered && oldValue && !hasFiles { sbi.setState(.success) }
        }
    }
    var ipValid = false { didSet { refreshHint() } }
    var isWhite = false { didSet { applyTheme() } }
    var windowOpen = false { didSet { windowChanged(from: oldValue) } }

    private var canSend: Bool { return hasFiles && ipValid }
    private var safeBottom: CGFloat { return window?.safeAreaInsets.bottom ?? 0 }

    private let gooView = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    private let gooRenderer = GooRenderer()
    private let fxLayer = UIView()
    private let send = UIView()
    private let glowView = UIView()
    private let ring = UIView()
    private let sbi = ActionButtonView(frame: CGRect(x: 0, y: 0, width: 84, height: 84))
    private let hint = UILabel()
    private let chev = UIImageView()

    private var bubbles: [Bubble] = []
    private var ghosts: [Bubble] = []
    private var lastGroups: [BubbleGroup] = []
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0

    private var dragX: CGFloat = 0
    private var dragY: CGFloat = 0
    private var vx: CGFloat = 0
    private var vy: CGFloat = 0
    private var tx: CGFloat = 0
    private var ty: CGFloat = 0
    private var dragging = false
    private var spring = false
    private var triggered = false
    private var half = false
    private var sawWindow = false
    private var panStartX: CGFloat = 0
    private var panStartY: CGFloat = 0
    private var lastFade: CGFloat = -1

    // MARK: Инициализация

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        gooRenderer.attach(to: gooView, manual: true)
        addSubview(gooView)
        addSubview(fxLayer)
        fxLayer.isUserInteractionEnabled = false
        addSubview(chev)
        addSubview(hint)
        addSubview(send)
        buildSendButton()
        buildHint()
        applyTheme()
        refreshHint()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildSendButton() {
        let box = CGRect(x: 0, y: 0, width: 84, height: 84)
        send.bounds = box

        ring.frame = box
        ring.isUserInteractionEnabled = false
        ring.layer.cornerRadius = 42
        ring.layer.borderWidth = 2
        ring.layer.borderColor = stageAccent.cgColor
        send.addSubview(ring)
        startRipple(on: ring.layer, duration: 1.9)

        glowView.frame = box
        glowView.isUserInteractionEnabled = false
        glowView.layer.cornerRadius = 42
        glowView.backgroundColor = stageAccent.withAlphaComponent(0.18)
        glowView.layer.shadowColor = stageAccent.cgColor
        glowView.layer.shadowOpacity = 0.3
        glowView.layer.shadowRadius = 16
        glowView.layer.shadowOffset = CGSize(width: 0, height: 6)
        send.addSubview(glowView)

        sbi.frame = box
        send.addSubview(sbi)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        send.addGestureRecognizer(pan)
    }

    private func buildHint() {
        hint.textAlignment = .center
        hint.font = UIFont.systemFont(ofSize: 13)
        hint.isUserInteractionEnabled = false

        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        chev.image = UIImage(systemName: "chevron.up", withConfiguration: config)
        chev.contentMode = .center
        chev.isUserInteractionEnabled = false
        chev.tintColor = stageAccent

        let move = CABasicAnimation(keyPath: "transform.translation.y")
        move.fromValue = 0
        move.toValue = -6
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.4
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.75
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        chev.layer.add(group, forKey: "chev")
    }

    private func applyTheme() {
        if isWhite {
            hint.textColor = UIColor(red: 60.0 / 255.0, green: 60.0 / 255.0, blue: 67.0 / 255.0, alpha: 0.62)
        } else {
            hint.textColor = UIColor(red: 235.0 / 255.0, green: 235.0 / 255.0, blue: 245.0 / 255.0, alpha: 0.6)
        }
    }

    private func refreshHint() {
        if !hasFiles {
            hint.text = "Добавьте файлы"
        } else if !ipValid {
            hint.text = "Выберите получателя"
        } else {
            hint.text = "Потяните к центру, чтобы отправить"
        }
        chev.isHidden = !canSend
    }

    // MARK: Раскладка

    /// Область, где плавают пузырьки: вся ширина экрана и чуть выше/ниже якоря (как в концепте).
    private func currentStage() -> CGRect {
        var rect = CGRect(x: 0, y: bounds.height * 0.30, width: bounds.width, height: bounds.height * 0.34)
        if let a = bridge?.anchor, a.window != nil, a.bounds.width > 1, a.bounds.height > 1 {
            rect = a.convert(a.bounds, to: self)
        }
        return CGRect(x: 0, y: rect.minY - 28, width: bounds.width, height: rect.height + 56)
    }

    private func restCenter() -> CGPoint {
        return CGPoint(x: bounds.midX, y: bounds.height - safeBottom - 58 - 42)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gooView.frame = bounds
        fxLayer.frame = bounds
        send.center = restCenter()
        hint.frame = CGRect(x: 0, y: bounds.height - safeBottom - 28 - 18, width: bounds.width, height: 18)
        chev.frame = CGRect(x: bounds.midX - 11, y: bounds.height - safeBottom - 148 - 22, width: 22, height: 22)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let pSend = convert(point, to: send)
        let hitRect = CGRect(x: -6, y: -30, width: 136, height: 120)
        if hitRect.contains(pSend) { return send }
        if dragging || triggered { return nil }
        for b in bubbles.reversed() {
            let q = convert(point, to: b.view)
            if b.view.point(inside: q, with: event) { return b.view }
        }
        return nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            if link == nil {
                let proxy = DisplayLinkProxy(self)
                let l = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.fire))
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

    // MARK: Данные из SwiftUI

    func apply(groups: [BubbleGroup]) {
        if groups == lastGroups { return }
        lastGroups = groups

        let t = CGFloat(CACurrentMediaTime())
        var keep = Set<String>()
        for g in groups { keep.insert(g.key) }

        var survivors: [Bubble] = []
        for b in bubbles {
            if keep.contains(b.key) {
                survivors.append(b)
            } else {
                b.removedAt = t
                b.view.isUserInteractionEnabled = false
                ghosts.append(b)
            }
        }
        bubbles = survivors

        for g in groups {
            var existing: Bubble? = nil
            for b in bubbles where b.key == g.key { existing = b }
            if let b = existing {
                b.keys = g.keys
                b.name = g.name
                b.bytes = g.bytes
                b.count = g.count
                b.view.setText(g.emoji)
                b.view.setMore(g.count > 1)
            } else {
                addBubble(g, t)
            }
        }
        link?.isPaused = false
    }

    private func addBubble(_ g: BubbleGroup, _ t: CGFloat) {
        let lg = CGFloat(log10(Double(max(g.bytes, 1))))
        let radius = 31 + 17 * stClamp((lg - 3) / 6, 0, 1)

        let stage = currentStage()
        let sw = max(stage.width, 1)
        let sh = max(stage.height, 1)
        var best = CGPoint(x: 0.5, y: 0.5)
        var bestD: CGFloat = -1
        for _ in 0..<28 {
            let cx = 0.06 + CGFloat.random(in: 0..<1) * 0.88
            let cy = 0.10 + CGFloat.random(in: 0..<1) * 0.80
            var d: CGFloat = 10000
            for o in bubbles {
                let dx = (o.hx - cx) * sw
                let dy = (o.hy - cy) * sh
                d = min(d, (dx * dx + dy * dy).squareRoot())
            }
            if d > bestD {
                bestD = d
                best = CGPoint(x: cx, y: cy)
            }
        }

        let b = Bubble(group: g, r: radius, hx: best.x, hy: best.y, t0: t)
        b.view.onTap = { [weak self, weak b] in
            guard let self, let b else { return }
            self.onTip?(self.tipText(b))
            Haptic.light()
        }
        b.view.onLong = { [weak self, weak b] in
            guard let self, let b else { return }
            Haptic.medium()
            self.onRemove?(b.keys)
        }
        b.view.setMore(g.count > 1)
        b.view.transform = CGAffineTransform(scaleX: 0.01, y: 0.01)
        fxLayer.addSubview(b.view)
        bubbles.append(b)
    }

    private func tipText(_ b: Bubble) -> String {
        let size = Fmt.sizeHistory(b.bytes)
        if b.keys.count > 1 {
            return "\(b.name) и ещё \(b.keys.count - 1) · \(size)"
        }
        if b.key.hasPrefix("dir:") {
            let word = BubbleGrouping.plural(b.count, "файл", "файла", "файлов")
            return "\(b.name) · \(b.count) \(word) · \(size)"
        }
        return "\(b.name) · \(size)"
    }

    // MARK: Перетаскивание кнопки

    private func progress() -> CGFloat {
        let rest = restCenter()
        let total = hypot(rest.x - bounds.midX, rest.y - bounds.midY)
        let denom: CGFloat = total == 0 ? 1 : total
        let dist = hypot(rest.x + dragX - bounds.midX, rest.y + dragY - bounds.midY)
        return stClamp(1 - dist / denom, 0, 1)
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            if triggered { return }
            panStartX = dragX
            panStartY = dragY
            dragging = true
            spring = false
            vx = 0
            vy = 0
            sbi.setState(.merged)
            Haptic.light()
            link?.isPaused = false
        case .changed:
            if !dragging || triggered { return }
            let tr = g.translation(in: self)
            let f: CGFloat = canSend ? 1 : 0.12
            var x = panStartX + tr.x * f
            var y = panStartY + tr.y * f
            let rest = restCenter()
            if f == 1 {
                x = stClamp(rest.x + x, 40, bounds.width - 40) - rest.x
                y = stClamp(rest.y + y, 40, rest.y + 24) - rest.y
            }
            dragX = x
            dragY = y
            if f == 1 {
                let p = progress()
                if p > 0.5 && !half {
                    half = true
                    Haptic.medium()
                }
                if p < 0.4 { half = false }
                if p >= 0.96 { trigger() }
            }
        case .ended, .cancelled, .failed:
            endDrag()
        default:
            break
        }
    }

    private func endDrag() {
        if !dragging { return }
        dragging = false
        if triggered { return }
        if canSend && progress() >= 0.78 {
            trigger()
        } else {
            tx = 0
            ty = 0
            spring = true
            half = false
            if !canSend {
                onToast?(hasFiles ? "Выберите получателя — нужен корректный IP" : "Сначала добавьте файлы")
            }
            Haptic.medium()
            link?.isPaused = false
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self else { return }
                if !self.dragging && !self.triggered { self.sbi.setState(.idle) }
            }
        }
    }

    private func trigger() {
        if triggered { return }
        triggered = true
        dragging = false
        sawWindow = false
        sbi.setState(.pending)
        let rest = restCenter()
        tx = bounds.midX - rest.x
        ty = bounds.midY - rest.y
        spring = true
        Haptic.success()
        link?.isPaused = false
        onTrigger?()

        // Если окно отправки так и не открылось (например, уже идёт передача) — вернём кнопку.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self else { return }
            if self.triggered && !self.sawWindow && !self.windowOpen { self.endTrigger() }
        }
    }

    private func windowChanged(from old: Bool) {
        if windowOpen && !old { sawWindow = true }
        if !windowOpen && old && triggered { endTrigger() }
    }

    private func endTrigger() {
        triggered = false
        half = false
        tx = 0
        ty = 0
        spring = true
        link?.isPaused = false

        if sbi.state == .success {
            // Галочка остаётся на секунду, потом кнопка снова «отпускает» каплю.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_300_000_000)
                guard let self else { return }
                if !self.dragging && !self.triggered { self.sbi.setState(.idle) }
            }
        } else {
            // Отмена или ошибка: капля снова отделяется.
            sbi.setState(.idle)
        }
    }

    // MARK: Кадр (порт frame() из концепта)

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

        let rest = restCenter()
        let stage = currentStage()

        if spring {
            let k: CGFloat = 170
            let c: CGFloat = 16
            vx += (-k * (dragX - tx) - c * vx) * d
            vy += (-k * (dragY - ty) - c * vy) * d
            dragX += vx * d
            dragY += vy * d
            let near = abs(dragX - tx) < 0.3 && abs(dragY - ty) < 0.3
            if near && abs(vx) + abs(vy) < 2 {
                dragX = tx
                dragY = ty
                vx = 0
                vy = 0
                spring = false
            }
        }

        let sx = rest.x + dragX
        let sy = rest.y + dragY
        let p = progress()
        let e = stSmooth(0.03, 1, p)
        let o = 11 * e
        let busy = dragging || triggered

        var circles: [GooCircle] = []
        var all: [Bubble] = bubbles
        all.append(contentsOf: ghosts)

        // Проход 1: желаемые положения и размеры.
        var xs: [CGFloat] = []
        var ys: [CGFloat] = []
        var ks: [CGFloat] = []
        for b in all {
            let innerW = max(stage.width - 2 * b.r, 1)
            let innerH = max(stage.height - 2 * b.r, 1)
            let bx = stage.minX + b.r + b.hx * innerW
            let by = stage.minY + b.r + b.hy * innerH
            let wobX1: CGFloat = sin(t * 0.7 + b.ph) * 14
            let wobX2: CGFloat = sin(t * 1.3 + b.ph * 2) * 5
            let wobY1: CGFloat = cos(t * 0.55 + b.ph * 1.3) * 12
            let wobY2: CGFloat = cos(t * 1.1 + b.ph) * 4
            let wobX = wobX1 + wobX2
            let wobY = wobY1 + wobY2
            let orbX = cos(t * 2 + b.ph) * o
            let orbY = sin(t * 2 + b.ph) * o
            xs.append((bx + wobX) * (1 - e) + sx * e + orbX)
            ys.append((by + wobY) * (1 - e) + sy * e + orbY)

            let appear = stBack(stClamp((t - b.t0) / 0.6, 0, 1))
            let breathe = 1 + 0.08 * sin(t * 3.6 + b.ph)
            var k = appear * breathe * (1 - 0.12 * e)
            if let removed = b.removedAt {
                k *= 1 - stClamp((t - removed) / 0.3, 0, 1)
            }
            ks.append(max(k, 0))
        }

        // «Липкость»: близкие капли тянутся друг к другу и красиво сливаются.
        let cohesion = 1 - stSmooth(0, 0.2, e)
        if all.count > 1 && cohesion > 0 {
            for i in 0..<(all.count - 1) {
                for j in (i + 1)..<all.count {
                    let dx = xs[j] - xs[i]
                    let dy = ys[j] - ys[i]
                    let dist = (dx * dx + dy * dy).squareRoot()
                    let reach = all[i].r * ks[i] + all[j].r * ks[j] + 46
                    if dist < reach && dist > 0.5 {
                        let f = 1 - dist / reach
                        let move = f * f * 14 * cohesion
                        let ux = dx / dist
                        let uy = dy / dist
                        xs[i] += ux * move
                        ys[i] += uy * move
                        xs[j] -= ux * move
                        ys[j] -= uy * move
                    }
                }
            }
        }

        // Проход 2: скорость → вытягивание капли, «желе» и отрисовка.
        for (i, b) in all.enumerated() {
            let x = xs[i]
            let y = ys[i]
            let kk = ks[i]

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

            b.view.center = CGPoint(x: x, y: y)
            b.view.transform = CGAffineTransform(scaleX: kk, y: kk)
            b.view.rippleBox.alpha = 1 - e
            b.view.setContentAlpha(b.removedAt != nil ? 0 : max(0, 1 - e * 1.2))
            b.view.isUserInteractionEnabled = !busy && b.removedAt == nil
            if speed > 1 {
                b.view.setStretch(ux: b.vx / speed, uy: b.vy / speed, s: stretch)
            } else {
                b.view.setStretch(ux: 1, uy: 0, s: 0)
            }

            let phaseA = t * 1.4 + b.ph * 1.7
            let phaseB = t * 0.95 + b.ph * 2.3
            circles.append(GooCircle(x: x, y: y, r: b.r * kk, amp: jelly * b.r * kk, a: phaseA, b: phaseB, vx: b.vx, vy: b.vy))
        }

        var remaining: [Bubble] = []
        for b in ghosts {
            if let removed = b.removedAt, t - removed > 0.4 {
                b.view.removeFromSuperview()
            } else {
                remaining.append(b)
            }
        }
        ghosts = remaining

        let coreScale: CGFloat = bubbles.isEmpty ? 0 : stSmooth(0.5, 1, p)
        circles.append(GooCircle(x: sx, y: sy, r: 38 * coreScale))
        gooRenderer.circles = circles
        gooView.setNeedsDisplay()

        let fade = min(1, p * 1.8)
        if abs(fade - lastFade) > 0.01 || (fade == 0 && lastFade != 0) {
            lastFade = fade
            bridge?.fade = fade
        }

        let hh = stSmooth(0.72, 1, p)
        if sbi.state == .success {
            sbi.alpha = 1
        } else if bubbles.isEmpty {
            sbi.alpha = 0.45
        } else {
            sbi.alpha = canSend ? 1 - hh : 0.55
        }
        let inner = 1 - 0.5 * hh
        sbi.transform = CGAffineTransform(scaleX: inner, y: inner)
        glowView.alpha = sbi.alpha
        ring.isHidden = bubbles.isEmpty || busy

        let big: CGFloat = dragging ? 1.1 : 1
        send.transform = CGAffineTransform(translationX: dragX, y: dragY).scaledBy(x: big, y: big)

        let hintAlpha = 1 - min(1, p * 3)
        hint.alpha = hintAlpha
        chev.alpha = hintAlpha

        let idle = bubbles.isEmpty && ghosts.isEmpty && !spring && !dragging && !triggered
        if idle { link?.isPaused = true }
    }
}

enum Haptic {
    @MainActor static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    @MainActor static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    @MainActor static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

// MARK: - SwiftUI-обёртка

struct SendStage: UIViewRepresentable {
    let groups: [BubbleGroup]
    let hasFiles: Bool
    let ipValid: Bool
    let isWhite: Bool
    let windowOpen: Bool
    let bridge: StageBridge
    let onTrigger: () -> Void
    let onTip: (String) -> Void
    let onRemove: ([String]) -> Void
    let onToast: (String) -> Void

    func makeUIView(context: Context) -> SendStageView {
        let view = SendStageView(frame: .zero)
        view.bridge = bridge
        return view
    }

    func updateUIView(_ view: SendStageView, context: Context) {
        view.onTrigger = onTrigger
        view.onTip = onTip
        view.onRemove = onRemove
        view.onToast = onToast
        view.hasFiles = hasFiles
        view.ipValid = ipValid
        view.isWhite = isWhite
        view.windowOpen = windowOpen
        view.apply(groups: groups)
    }
}
