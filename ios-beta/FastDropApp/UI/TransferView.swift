import SwiftUI

struct TransferView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    let isSender: Bool

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let clamped = min(max(model.progress, 0), 1)
        let isError = model.status.hasPrefix("Ошибка")
        let isDone = !model.busy && model.transferCompleted && !isError
        let canOpen = !isSender && isDone && !(model.lastSavedPath ?? "").isEmpty
        let statusColor = isError ? p.danger : (isDone ? p.success : p.subtle)
        let barColor = isError ? p.danger : (isDone ? p.success : p.accent)

        LiquidBackground {
            VStack(spacing: 0) {
                HStack {
                    GlassChip(label: isSender ? "Отправка" : "Приём", selected: true, icon: isSender ? "arrow.up" : "arrow.down", action: nil)
                    Spacer()
                    if model.totalFilesCount > 0 {
                        GlassChip(label: "\(model.currentFileIndex) / \(model.totalFilesCount)", mono: true, action: nil)
                    }
                }

                GeometryReader { geo in
                    ScrollView {
                        VStack {
                            Spacer(minLength: 0)
                            card(p, clamped: clamped, isError: isError, isDone: isDone, canOpen: canOpen,
                                 statusColor: statusColor, barColor: barColor)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: geo.size.height)
                    }
                    .scrollIndicators(.hidden)
                }

                bottomButtons
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 20, trailing: 20))
        }
    }

    private func card(_ p: GlassPalette, clamped: Double, isError: Bool, isDone: Bool, canOpen: Bool,
                      statusColor: Color, barColor: Color) -> some View {
        GlassCard(radius: 36, padding: .all(24)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(String(format: "%.1f", model.speedMBps))
                                .font(.system(size: 52, weight: .bold))
                                .tracking(-1.5)
                                .foregroundColor(p.fg)
                                .monospacedDigit()
                            Text("МБ/с")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(p.subtle)
                        }
                        Text(model.etaText)
                            .font(.system(size: 15, design: .monospaced))
                            .foregroundColor(p.subtle)
                    }
                    Spacer()
                    if model.busy {
                        GlassIconButton(icon: "xmark", danger: true) { model.cancelTransfer() }
                    } else if isDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 34))
                            .foregroundColor(p.success)
                    }
                }
                Spacer().frame(height: 22)
                GlassProgressBar(value: clamped, color: barColor, height: 12, animating: model.busy)
                    .animation(.easeOut(duration: 0.18), value: clamped)
                Spacer().frame(height: 12)
                HStack {
                    Text(String(format: "%.1f%%", clamped * 100))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(p.fg)
                    Spacer()
                    Text("\(Fmt.size(model.transferredBytes)) / \(Fmt.size(model.totalBytes))")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(p.subtle)
                }
                Spacer().frame(height: 18)
                HStack(spacing: 10) {
                    Button {
                        if canOpen, let path = model.lastSavedPath { model.openReceivedFile(path) }
                    } label: {
                        Text(model.currentFileName.isEmpty ? "Файл" : model.currentFileName)
                            .font(.system(size: 15, weight: .semibold))
                            .underline(canOpen)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundColor(p.fg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canOpen)

                    if canOpen {
                        GlassIconButton(icon: "folder.fill", size: 42) { model.openReceivedFolder() }
                    }
                }
                Spacer().frame(height: 8)
                Text(model.status)
                    .font(.system(size: 14))
                    .foregroundColor(statusColor)
                if isDone, model.stats.avg != nil {
                    Spacer().frame(height: 18)
                    HStack(spacing: 10) {
                        statCell("Средняя", model.stats.avg, p)
                        statCell("Макс", model.stats.maxOrNil, p)
                        statCell("Мин", model.stats.minValue, p)
                    }
                }
            }
        }
    }

    private func statCell(_ label: String, _ value: Double?, _ p: GlassPalette) -> some View {
        GlassCard(radius: 18, padding: .sym(h: 8, v: 10)) {
            VStack(spacing: 4) {
                Text(label).font(.system(size: 11, weight: .semibold)).foregroundColor(p.subtle)
                Text(Fmt.speed(value)).font(.system(size: 18, weight: .bold)).foregroundColor(p.fg)
                Text("МБ/с").font(.system(size: 10)).foregroundColor(p.subtle)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var bottomButtons: some View {
        if isSender && !model.busy {
            HStack(spacing: 12) {
                GlassButton(label: "Готово", active: true, expand: true) { model.closeTransferScreen() }
                GlassButton(label: "Отправить ещё", expand: true) {
                    model.closeTransferScreen()
                    model.openSendMenu()
                }
            }
        } else if !isSender && !model.busy {
            GlassButton(label: "Готово", active: true, expand: true) { model.closeTransferScreen() }
        } else {
            GlassButton(label: "Отмена", icon: "xmark", danger: true, expand: true) { model.cancelTransfer() }
        }
    }
}
