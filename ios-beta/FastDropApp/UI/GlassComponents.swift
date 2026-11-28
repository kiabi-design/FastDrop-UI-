import SwiftUI
import UIKit

// MARK: - Тема и палитра

private struct IsWhiteKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isWhite: Bool {
        get { self[IsWhiteKey.self] }
        set { self[IsWhiteKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    /// RGBA в sRGB для передачи в шейдеры.
    var rgba: SIMD4<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
    }
}

struct GlassPalette {
    let isWhite: Bool

    var accent: Color { isWhite ? Color(hex: 0x1F8F4A) : Color(hex: 0x38AD5C) }
    var fg: Color { isWhite ? Color(hex: 0x0B0B12) : .white }
    var subtle: Color { isWhite ? Color(hex: 0x0B0B12, alpha: 0.6) : Color.white.opacity(0.65) }
    var danger: Color { Color(hex: 0xFF6B7A) }
    var success: Color { accent }
}

extension EdgeInsets {
    static func all(_ v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: v, bottom: v, trailing: v) }
    static func sym(h: CGFloat, v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: h, bottom: v, trailing: h) }
}

enum Haptics {
    static func selection() {
        Task { @MainActor in UISelectionFeedbackGenerator().selectionChanged() }
    }

    static func light() {
        Task { @MainActor in UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
}

func hideKeyboard() {
    Task { @MainActor in
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: - Нажатие

struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
    }
}

// MARK: - Фон

struct LiquidBackground<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    @Environment(\.scenePhase) private var scenePhase
    let active: Bool
    let content: Content

    init(active: Bool = true, @ViewBuilder content: () -> Content) {
        self.active = active
        self.content = content()
    }

    var body: some View {
        ZStack {
            (isWhite ? Color(hex: 0xE3EEE6) : Color.black)
                .ignoresSafeArea()
            MetalBackgroundView(
                isWhite: isWhite,
                energy: model.energy,
                active: active && scenePhase == .active
            )
            .ignoresSafeArea()
            .opacity(isWhite ? 0.75 : 0.5)
            content
        }
    }
}

// MARK: - Стеклянная карточка (кромка, блик и тень — в Metal)

struct GlassChrome: View {
    @Environment(\.isWhite) private var isWhite
    let radius: CGFloat
    let tint: Color?
    static let margin: CGFloat = 60

    var body: some View {
        let t = tint?.rgba ?? SIMD4<Float>(0, 0, 0, 0)
        let white: Float = isWhite ? 1 : 0
        let r = Float(radius)
        let m = Float(Self.margin)
        Color.black
            .visualEffect { content, proxy in
                content.colorEffect(
                    ShaderLibrary.glassRim(
                        .float2(proxy.size),
                        .float(m),
                        .float(r),
                        .float(white),
                        .float4(t.x, t.y, t.z, t.w)
                    )
                )
            }
            .padding(-Self.margin)
            .allowsHitTesting(false)
    }
}

struct GlassCard<Content: View>: View {
    let radius: CGFloat
    let padding: EdgeInsets
    let tint: Color?
    let content: Content

    init(
        radius: CGFloat = 28,
        padding: EdgeInsets = .all(18),
        tint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.radius = radius
        self.padding = padding
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background { GlassChrome(radius: radius, tint: tint) }
    }
}

// MARK: - Кнопки

struct GlassButton: View {
    @Environment(\.isWhite) private var isWhite
    let label: String
    var icon: String? = nil
    var active = false
    var danger = false
    var expand = false
    let action: (() -> Void)?

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let tint: Color? = danger ? p.danger : (active ? p.accent : nil)
        let textColor: Color = danger ? p.danger : (active ? p.accent : p.fg)

        Button {
            Haptics.selection()
            action?()
        } label: {
            GlassCard(radius: 999, padding: .sym(h: 22, v: 14), tint: tint) {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(textColor)
                    }
                    Text(label)
                        .font(.system(size: 15, weight: .semibold))
                        .tracking(0.2)
                        .lineLimit(1)
                        .foregroundColor(textColor)
                }
                .frame(maxWidth: expand ? .infinity : nil)
            }
        }
        .buttonStyle(PressableStyle())
        .disabled(action == nil)
        .opacity(action == nil ? 0.45 : 1.0)
    }
}

struct GlassIconButton: View {
    @Environment(\.isWhite) private var isWhite
    let icon: String
    var danger = false
    var size: CGFloat = 44
    let action: (() -> Void)?

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        Button {
            Haptics.selection()
            action?()
        } label: {
            GlassCard(radius: 999, padding: .all(0), tint: danger ? p.danger : nil) {
                Image(systemName: icon)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundColor(danger ? p.danger : p.fg)
                    .frame(width: size, height: size)
            }
        }
        .buttonStyle(PressableStyle())
        .disabled(action == nil)
        .opacity(action == nil ? 0.45 : 1.0)
    }
}

struct GlassChip: View {
    @Environment(\.isWhite) private var isWhite
    let label: String
    var selected = false
    var mono = false
    var icon: String? = nil
    let action: (() -> Void)?

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let color = selected ? p.accent : p.fg
        let chip = GlassCard(radius: 999, padding: .sym(h: 15, v: 10), tint: selected ? p.accent : nil) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(color)
                }
                Text(label)
                    .font(.system(size: 13, weight: .semibold, design: mono ? .monospaced : .default))
                    .foregroundColor(color)
            }
        }
        if let action {
            Button {
                Haptics.selection()
                action()
            } label: { chip }
            .buttonStyle(PressableStyle())
        } else {
            chip
        }
    }
}

struct GlassLabel: View {
    @Environment(\.isWhite) private var isWhite
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .tracking(1.2)
            .foregroundColor(GlassPalette(isWhite: isWhite).subtle)
    }
}

// MARK: - Поле ввода

struct GlassTextField: View {
    @Environment(\.isWhite) private var isWhite
    @Binding var text: String
    var label: String? = nil
    var hint: String = ""
    var keyboard: UIKeyboardType = .default
    var mono = false
    var multiline = false
    var autofocus = false
    var suffix: AnyView? = nil
    var onSubmit: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        GlassCard(
            radius: multiline ? 24 : 999,
            padding: EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: suffix == nil ? 20 : 6)
        ) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) {
                    if let label {
                        Text(label)
                            .font(.system(size: 12))
                            .foregroundColor(p.subtle)
                    }
                    TextField(
                        text: $text,
                        prompt: Text(hint).foregroundColor(p.subtle),
                        axis: multiline ? .vertical : .horizontal
                    ) { EmptyView() }
                    .lineLimit(multiline ? 6 : 1)
                    .font(.system(size: 16, design: mono ? .monospaced : .default))
                    .foregroundColor(p.fg)
                    .tint(p.accent)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit { onSubmit?() }
                    .onAppear {
                        if autofocus {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
                        }
                    }
                    .frame(minHeight: multiline ? 110 : 28, alignment: .topLeading)
                }
                if let suffix { suffix }
            }
        }
    }
}

// MARK: - Прогресс (Metal: свечение + бегущий блик)

struct GlassProgressBar: View, Animatable {
    @Environment(\.isWhite) private var isWhite
    var value: Double
    var color: Color? = nil
    var height: CGFloat = 10
    var animating: Bool = false

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let c = (color ?? p.accent).rgba
        let fg = p.fg.rgba
        let v = Float(min(max(value, 0), 1))
        let margin: CGFloat = 20
        let m = Float(margin)
        let moving: Float = animating ? 1 : 0

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animating)) { ctx in
            let t = Float(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
            Color.black
                .visualEffect { content, proxy in
                    content.colorEffect(
                        ShaderLibrary.glassProgress(
                            .float2(proxy.size),
                            .float(m),
                            .float(v),
                            .float(t),
                            .float4(c.x, c.y, c.z, c.w),
                            .float4(fg.x, fg.y, fg.z, fg.w),
                            .float(moving)
                        )
                    )
                }
                .frame(height: height + 2 * margin)
                .padding(.vertical, -margin)
        }
        .frame(height: height)
    }
}

// MARK: - Круги ожидания (Metal-анимация)

struct PulseRings: View {
    let color: Color
    let animated: Bool
    let speed: Float

    var body: some View {
        let c = color.rgba
        let sp = speed
        let on: Float = animated ? 1 : 0
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animated)) { ctx in
            let phase = Float(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3.0) / 3.0)
            Color.black
                .visualEffect { content, proxy in
                    content.colorEffect(
                        ShaderLibrary.pulseRings(
                            .float2(proxy.size),
                            .float(phase),
                            .float(sp),
                            .float(on),
                            .float4(c.x, c.y, c.z, c.w)
                        )
                    )
                }
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Тост

struct ToastView: View {
    @Environment(\.isWhite) private var isWhite
    let text: String

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        GlassCard(radius: 999, padding: .sym(h: 22, v: 13)) {
            Text(text)
                .font(.system(size: 14))
                .foregroundColor(p.fg)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
    }
}
