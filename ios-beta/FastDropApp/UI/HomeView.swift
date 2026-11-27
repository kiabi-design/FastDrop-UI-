import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)

        LiquidBackground(active: model.screens.isEmpty && model.drawerT < 0.999) {
            ScrollView {
                VStack(spacing: 0) {
                    topBar(p)
                    Spacer().frame(height: 18)
                    hero
                    Spacer().frame(height: 18)
                    peersSection(p)
                    inputSection(p)
                    queueSection(p)
                    sendBar
                    busySection
                    statusSection(p)
                }
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 32, trailing: 16))
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                hideKeyboard()
                if model.menuOpen { model.menuOpen = false }
            })
        }
    }

    // MARK: Секции

    private var hero: some View {
        ReceiveHeroView(
            deviceName: model.myName,
            ips: model.myIps,
            state: model.receiveState,
            icon: model.myIcon,
            onTap: { model.toggleReceive() },
            onCopyIp: { model.copyIp($0) }
        )
    }

    @ViewBuilder
    private func peersSection(_ p: GlassPalette) -> some View {
        if !model.peers.isEmpty {
            peersCard(p)
            Spacer().frame(height: 16)
        }
    }

    @ViewBuilder
    private func inputSection(_ p: GlassPalette) -> some View {
        GlassTextField(
            text: $model.ipText,
            label: "IP получателя",
            hint: Config.defaultIP,
            keyboard: .decimalPad,
            mono: true,
            suffix: AnyView(ipSuffix(p)),
            onSubmit: { hideKeyboard() }
        )
        Spacer().frame(height: 10)
        HStack(spacing: 8) {
            GlassChip(label: ".") { model.ipText += "." }
            GlassChip(label: Config.defaultIP) { model.ipText = Config.defaultIP }
            GlassChip(label: "192.168.1.") { model.ipText = "192.168.1." }
            Spacer(minLength: 0)
        }
        Spacer().frame(height: 18)
    }

    @ViewBuilder
    private func queueSection(_ p: GlassPalette) -> some View {
        if !model.queue.isEmpty {
            queueCard(p)
            Spacer().frame(height: 16)
        }
    }

    private var sendBar: some View {
        SendMorphBar(
            expanded: model.menuOpen && !model.busy,
            enabled: !model.busy,
            active: model.isTransferring,
            label: model.queue.isEmpty ? "Отправить" : "Отправить (\(model.queue.count))",
            icon: "arrow.up",
            items: [
                MorphMenuItem(label: "Вставить", icon: "doc.on.clipboard") { model.menuAction { model.enqueueClipboard() } },
                MorphMenuItem(label: "Текст", icon: "text.alignleft") { model.menuAction { model.openComposer() } },
                MorphMenuItem(label: "Файл", icon: "doc.fill") { model.menuAction { model.openImporter(.files) } },
                MorphMenuItem(label: "Папка", icon: "folder.fill") { model.menuAction { model.openImporter(.folder) } },
            ],
            onPressed: { model.startSendingQueue() },
            onClose: { model.menuOpen = false }
        )
    }

    @ViewBuilder
    private var busySection: some View {
        if model.busy {
            Spacer().frame(height: 12)
            HStack(spacing: 10) {
                GlassButton(label: "Экран передачи", icon: "arrow.up.left.and.arrow.down.right") {
                    model.openTransferScreen(isSender: model.isTransferring)
                }
                GlassButton(label: "Отмена", icon: "xmark", danger: true) { model.cancelTransfer() }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func statusSection(_ p: GlassPalette) -> some View {
        if model.showStatusCard {
            Spacer().frame(height: 18)
            statusCard(p)
        }
    }

    // MARK: Верхняя панель

    private func topBar(_ p: GlassPalette) -> some View {
        HStack(spacing: 0) {
            GlassIconButton(icon: "line.3.horizontal") { model.openDrawer() }
            VStack(spacing: 0) {
                Text("FastDrop")
                    .font(.system(size: 19, weight: .bold))
                    .tracking(-0.3)
                    .foregroundColor(p.fg)
                Text("v\(Config.appVersion) β")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(p.subtle)
            }
            .frame(maxWidth: .infinity)
            GlassIconButton(icon: "clock.arrow.circlepath") { model.openHistory() }
            Spacer().frame(width: 10)
            GlassIconButton(icon: "arrow.clockwise") { model.refreshLocalIps() }
        }
    }

    // MARK: Поле IP

    private func ipSuffix(_ p: GlassPalette) -> some View {
        HStack(spacing: 0) {
            Button {
                if let s = UIPasteboard.general.string {
                    model.ipText = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } label: {
                Image(systemName: "doc.on.clipboard")
                    .foregroundColor(p.subtle)
                    .frame(width: 40, height: 40)
            }
            Button { hideKeyboard() } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .foregroundColor(p.subtle)
                    .frame(width: 40, height: 40)
            }
        }
    }

    // MARK: Найденные устройства

    private func peersCard(_ p: GlassPalette) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                GlassLabel("НАЙДЕНЫ")
                Spacer().frame(height: 6)
                ForEach(model.peers) { peer in
                    let selected = model.ipText.trimmingCharacters(in: .whitespaces) == peer.ip
                    Button {
                        model.ipText = peer.ip
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: Fmt.symbol(forOS: peer.os))
                                .font(.system(size: 20))
                                .foregroundColor(selected ? p.accent : p.fg)
                                .frame(width: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(peer.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(p.fg)
                                Text(peer.ip)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(p.subtle)
                            }
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundColor(p.accent)
                            }
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Очередь

    private func queueCard(_ p: GlassPalette) -> some View {
        var addAction: (() -> Void)? = nil
        if !model.busy { addAction = { model.openSendMenu() } }
        return GlassCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    GlassLabel("ВЫБРАНО (\(model.queue.count))")
                    Spacer()
                    GlassChip(label: "Добавить", icon: "plus", action: addAction)
                    if !model.busy {
                        Spacer().frame(width: 8)
                        GlassChip(label: "Очистить") { model.clearQueue() }
                    }
                }
                Spacer().frame(height: 8)
                ForEach(Array(model.queue.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 12) {
                        Image(systemName: item.isText ? "text.alignleft" : (item.relativeName.contains("/") ? "folder.fill" : "doc.fill"))
                            .font(.system(size: 18))
                            .foregroundColor(p.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.displayName)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundColor(p.fg)
                            Text(Fmt.size(item.sizeBytes))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(p.subtle)
                        }
                        Spacer(minLength: 0)
                        if !model.busy {
                            Button { model.removeQueued(at: index) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(p.subtle)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Карточка статуса

    private func statusCard(_ p: GlassPalette) -> some View {
        let isError = model.status.hasPrefix("Ошибка")
        let card = GlassCard(padding: .all(20)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(String(format: "%.1f МБ/с", model.speedMBps))
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.5)
                        .foregroundColor(p.accent)
                    Spacer()
                    Text(model.etaText)
                        .font(.system(size: 16, design: .monospaced))
                        .foregroundColor(p.subtle)
                    if !model.busy {
                        Button { model.dismissStatusCard() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(p.subtle)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer().frame(height: 14)
                GlassProgressBar(value: model.progress, color: isError ? p.danger : nil, animating: model.busy)
                    .animation(.easeOut(duration: 0.18), value: model.progress)
                Spacer().frame(height: 10)
                HStack {
                    Text(String(format: "%.1f%%", model.progress * 100))
                        .font(.system(size: 12))
                        .foregroundColor(p.fg)
                    Spacer()
                    Text("\(Fmt.size(model.transferredBytes)) / \(Fmt.size(model.totalBytes))")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(p.subtle)
                }
                if !model.currentFileName.isEmpty {
                    Spacer().frame(height: 8)
                    Text(model.currentFileName)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundColor(p.subtle)
                }
                Spacer().frame(height: 8)
                Text(model.status)
                    .font(.system(size: 12))
                    .foregroundColor(isError ? p.danger : p.fg)
                if !model.busy, model.stats.avg != nil, !isError {
                    Spacer().frame(height: 8)
                    Text(model.statsLine())
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(p.subtle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        return Group {
            if model.busy {
                Button { model.openTransferScreen(isSender: model.isTransferring) } label: { card }
                    .buttonStyle(PressableStyle(scale: 0.985))
            } else {
                card
            }
        }
    }
}
