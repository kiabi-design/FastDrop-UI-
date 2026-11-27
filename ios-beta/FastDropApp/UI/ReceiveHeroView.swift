import SwiftUI

/// Главная карточка: название устройства и Metal-анимация ожидания отправителя.
struct ReceiveHeroView: View {
    @Environment(\.isWhite) private var isWhite
    @Environment(\.scenePhase) private var scenePhase

    let deviceName: String
    let ips: [String]
    let state: ReceiveState
    let icon: String
    let onTap: () -> Void
    let onCopyIp: (String) -> Void

    private var animated: Bool {
        scenePhase == .active && (state == .waiting || state == .receiving || state == .sending)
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
        case .waiting: return "Другие устройства видят вас в сети"
        case .receiving, .sending: return "Не закрывайте приложение"
        case .off: return "Нажмите, чтобы включить"
        case .error: return "Нажмите, чтобы повторить"
        }
    }

    private var tappable: Bool { state == .waiting || state == .off || state == .error }

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let color = stateColor(p)

        let card = GlassCard(radius: 36, padding: EdgeInsets(top: 6, leading: 18, bottom: 20, trailing: 18)) {
            VStack(spacing: 0) {
                ZStack {
                    PulseRings(color: color, animated: animated, speed: state == .waiting ? 1 : 2)
                    GlassCard(radius: 999, padding: .all(0), tint: color) {
                        Image(systemName: icon)
                            .font(.system(size: 40, weight: .regular))
                            .foregroundColor(color)
                            .frame(width: 92, height: 92)
                    }
                }
                .frame(height: 210)
                .frame(maxWidth: .infinity)

                Text(deviceName)
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.5)
                    .lineLimit(1)
                    .foregroundColor(p.fg)

                HStack(spacing: 0) {
                    Text(statusText)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(color)
                    if state == .waiting {
                        DotsView(color: color, running: animated)
                    }
                }
                .padding(.top, 8)

                Text(hintText)
                    .font(.system(size: 12))
                    .foregroundColor(p.subtle)
                    .padding(.top, 4)

                if !ips.isEmpty {
                    WrapChips(items: ips) { ip in
                        GlassChip(label: ip, mono: true) { onCopyIp(ip) }
                    }
                    .padding(.top, 14)
                }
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
}

/// «.», «..», «...» — меняется раз в полсекунды.
private struct DotsView: View {
    let color: Color
    let running: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let n = 1 + Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 3
            Text(String(repeating: ".", count: running ? n : 1))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 20, alignment: .leading)
        }
    }
}

/// Простая «сетка с переносом» для чипов.
struct WrapChips<Item: Hashable, Content: View>: View {
    let items: [Item]
    var spacing: CGFloat = 8
    let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: spacing) {
            ForEach(items, id: \.self) { item in content(item) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var alignment: HorizontalAlignment = .center

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let rows = layoutRows(maxWidth: maxW, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(rows.count - 1, 0)) * spacing
        let width = proposal.width ?? (rows.map { $0.width }.max() ?? 0)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = layoutRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x: CGFloat
            switch alignment {
            case .leading: x = bounds.minX
            case .trailing: x = bounds.maxX - row.width
            default: x = bounds.minX + (bounds.width - row.width) / 2
            }
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func layoutRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            let extra = row.indices.isEmpty ? size.width : size.width + spacing
            if !row.indices.isEmpty && row.width + extra > maxWidth {
                rows.append(Row())
                row = rows[rows.count - 1]
            }
            let add = row.indices.isEmpty ? size.width : size.width + spacing
            row.indices.append(index)
            row.width += add
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
