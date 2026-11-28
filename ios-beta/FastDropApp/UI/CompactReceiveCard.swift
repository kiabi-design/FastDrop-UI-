import SwiftUI

/// Компактная карточка приёма (вдвое ниже прежней): иконка с кругами, название, статус и IP.
struct CompactReceiveCard: View {
    @Environment(\.isWhite) private var isWhite
    @Environment(\.scenePhase) private var scenePhase

    let deviceName: String
    let ips: [String]
    let state: ReceiveState
    let icon: String
    let onTap: () -> Void
    let onCopyIp: (String) -> Void

    private var animated: Bool {
        return scenePhase == .active && (state == .waiting || state == .receiving || state == .sending)
    }

    private func stateColor(_ p: GlassPalette) -> Color {
        switch state {
        case .waiting, .sending: return p.accent
        case .receiving: return p.success
        case .off: return p.subtle
        case .error: return p.danger
        }
    }

    private var statusText: String {
        switch state {
        case .waiting: return "Ожидание отправителя"
        case .receiving: return "Идёт приём файла"
        case .sending: return "Идёт отправка"
        case .off: return "Приём выключен"
        case .error: return "Не удалось включить приём"
        }
    }

    private var hintText: String {
        switch state {
        case .waiting: return "Вас видят другие устройства"
        case .receiving, .sending: return "Не закрывайте приложение"
        case .off: return "Нажмите, чтобы включить"
        case .error: return "Нажмите, чтобы повторить"
        }
    }

    private var tappable: Bool { return state == .waiting || state == .off || state == .error }

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let color = stateColor(p)

        let card = GlassCard(radius: 28, padding: EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14)) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    iconWithRings(color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deviceName)
                            .font(.system(size: 20, weight: .bold))
                            .tracking(-0.4)
                            .lineLimit(1)
                            .foregroundColor(p.fg)
                        Text(statusText)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .foregroundColor(color)
                        Text(hintText)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .foregroundColor(p.subtle)
                    }
                    Spacer(minLength: 0)
                }
                ipChips
            }
        }

        if tappable {
            Button {
                Haptics.selection()
                onTap()
            } label: { card }
            .buttonStyle(PressableStyle(scale: 0.985))
        } else {
            card
        }
    }

    /// Круги рисует тот же Metal-шейдер, что и раньше; уменьшаем его в 2.5 раза.
    private func iconWithRings(_ color: Color) -> some View {
        ZStack {
            PulseRings(color: color, animated: animated, speed: state == .waiting ? 1 : 2)
                .frame(width: 210, height: 210)
                .scaleEffect(0.4)
            GlassCard(radius: 999, padding: .all(0), tint: color) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundColor(color)
                    .frame(width: 42, height: 42)
            }
        }
        .frame(width: 84, height: 84)
    }

    @ViewBuilder
    private var ipChips: some View {
        if !ips.isEmpty {
            WrapChips(items: ips) { ip in
                GlassChip(label: ip, mono: true) { onCopyIp(ip) }
            }
        }
    }
}
