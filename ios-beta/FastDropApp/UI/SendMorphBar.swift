import SwiftUI
import UIKit

struct MorphMenuItem: Identifiable {
    let id = UUID()
    let label: String
    let icon: String
    let action: () -> Void
}

/// Кнопка, которая «перетекает» в стеклянную панель с пунктами (как нижняя панель Liquid Glass).
struct SendMorphBar: View {
    let expanded: Bool
    let enabled: Bool
    let active: Bool
    let label: String
    let icon: String
    let items: [MorphMenuItem]
    let onPressed: () -> Void
    let onClose: () -> Void

    @State private var t: Double = 0

    var body: some View {
        MorphLayout(
            t: t, expanded: expanded, enabled: enabled, active: active,
            label: label, icon: icon, items: items, onPressed: onPressed, onClose: onClose
        )
        .onAppear { t = expanded ? 1 : 0 }
        .onChange(of: expanded) { _, now in
            if now { Haptics.light() }
            withAnimation(.timingCurve(0.645, 0.045, 0.355, 1.0, duration: now ? 0.46 : 0.34)) {
                t = now ? 1 : 0
            }
        }
    }
}

/// Animatable: SwiftUI подаёт сюда промежуточные значения t на каждом кадре.
private struct MorphLayout: View, Animatable {
    @Environment(\.isWhite) private var isWhite

    var t: Double
    let expanded: Bool
    let enabled: Bool
    let active: Bool
    let label: String
    let icon: String
    let items: [MorphMenuItem]
    let onPressed: () -> Void
    let onClose: () -> Void

    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    private var collapsedWidth: CGFloat {
        let font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        let w = (label as NSString).size(withAttributes: [.font: font, .kern: 0.2]).width
        return 22 * 2 + 19 + 8 + w + 2
    }

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let tt = min(max(t, 0), 1)
        let height = 52.0 + (76.0 - 52.0) * tt
        let collapsedOpacity = min(max(1.0 - tt * 2.4, 0), 1)
        let expandedOpacity = min(max((tt - 0.4) / 0.6, 0), 1)

        GeometryReader { geo in
            let maxW = geo.size.width
            let cw = min(collapsedWidth, maxW)
            let width = cw + (maxW - cw) * tt

            GlassCard(radius: 999, padding: .all(0), tint: (active && !expanded) ? p.accent : nil) {
                ZStack {
                    collapsedContent(p)
                        .opacity(collapsedOpacity)
                        .allowsHitTesting(!expanded && collapsedOpacity >= 0.5)

                    expandedContent(p)
                        .frame(width: maxW, height: height)
                        .opacity(expandedOpacity)
                        .allowsHitTesting(expanded && expandedOpacity >= 0.5)
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(height: height)
    }

    private func collapsedContent(_ p: GlassPalette) -> some View {
        let color = active ? p.accent : p.fg
        return Button {
            Haptics.selection()
            onPressed()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(color)
                Text(label)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(0.2)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundColor(color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private func expandedContent(_ p: GlassPalette) -> some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                MorphItemButton(icon: item.icon, label: item.label, action: item.action)
            }
            Button {
                Haptics.selection()
                onClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(p.subtle)
                    .frame(width: 46)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(6)
    }
}

private struct MorphItemButton: View {
    @Environment(\.isWhite) private var isWhite
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20, weight: .regular))
                Text(label).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(p.fg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(MorphItemStyle(accent: p.accent, fg: p.fg, isWhite: isWhite))
    }
}

private struct MorphItemStyle: ButtonStyle {
    let accent: Color
    let fg: Color
    let isWhite: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(configuration.isPressed ? accent : fg)
            .background(
                Capsule().fill(configuration.isPressed ? fg.opacity(isWhite ? 0.10 : 0.18) : Color.clear)
            )
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
