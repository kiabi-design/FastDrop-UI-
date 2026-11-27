import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    @State private var tab = Direction.sent

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let all = model.settings.history
        let sentCount = all.filter { $0.direction == Direction.sent }.count
        let recvCount = all.filter { $0.direction == Direction.received }.count
        let isSentTab = tab == Direction.sent
        let list = all.filter { $0.direction == tab }

        LiquidBackground {
            VStack(spacing: 0) {
                HStack {
                    GlassIconButton(icon: "chevron.left") { model.pop() }
                    Text("История")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(p.fg)
                        .frame(maxWidth: .infinity)
                    if list.isEmpty {
                        Spacer().frame(width: 44)
                    } else {
                        GlassIconButton(icon: "trash") { model.clearHistoryKind(tab) }
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16))

                HStack(spacing: 10) {
                    GlassButton(label: "Отправлено (\(sentCount))", active: isSentTab, expand: true) { tab = Direction.sent }
                    GlassButton(label: "Принято (\(recvCount))", active: !isSentTab, expand: true) { tab = Direction.received }
                }
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))

                if list.isEmpty {
                    Spacer()
                    Text(isSentTab ? "Ничего не отправлено" : "Ничего не принято")
                        .font(.system(size: 15))
                        .foregroundColor(p.subtle)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(list) { item in row(item, isSentTab: isSentTab, p: p) }
                        }
                        .padding(EdgeInsets(top: 4, leading: 16, bottom: 24, trailing: 16))
                    }
                }
            }
        }
    }

    private func metaText(_ item: TransferHistoryItem, isSentTab: Bool) -> String {
        var text = Fmt.sizeHistory(item.sizeBytes) + " · " + Fmt.date(item.timestamp)
        if isSentTab { text += " · на " + item.savedPath }
        return text
    }

    @ViewBuilder
    private func row(_ item: TransferHistoryItem, isSentTab: Bool, p: GlassPalette) -> some View {
        let canOpen = !isSentTab && !item.savedPath.isEmpty
        let meta = metaText(item, isSentTab: isSentTab)

        let content = GlassCard(radius: 22, padding: .sym(h: 16, v: 12)) {
            HStack(spacing: 12) {
                Image(systemName: isSentTab ? "arrow.up.right" : "arrow.down.circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(isSentTab ? p.success : p.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundColor(p.fg)
                    Text(meta)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundColor(p.subtle)
                }
                Spacer(minLength: 0)
                if canOpen {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 16))
                        .foregroundColor(p.subtle)
                }
            }
        }

        if canOpen {
            Button { model.openReceivedFile(item.savedPath) } label: { content }
                .buttonStyle(PressableStyle(scale: 0.985))
        } else {
            content
        }
    }
}