import SwiftUI

/// Состояние «капли» с орбитальными шариками (порт X.orb / X.subs из концепта).
@MainActor
final class BlobState {
    var orb: CGFloat = 1
    var subR: [CGFloat] = Array(repeating: 18, count: 8)
    var done = false
    var idx = 0
    var count = 1
    private var last: CFTimeInterval = 0

    func circles(at time: CFTimeInterval, size: CGSize) -> [GooCircle] {
        var dt: CGFloat = 1.0 / 60.0
        if last != 0 { dt = CGFloat(min(0.1, time - last)) }
        last = time

        let f12 = 1 - pow(1 - 0.12, dt * 60)
        let f06 = 1 - pow(1 - 0.06, dt * 60)
        let t = CGFloat(time)
        let cx = size.width / 2
        let cy = size.height / 2

        let orbTarget: CGFloat = done ? 0 : 1
        orb += (orbTarget - orb) * f06

        var list: [GooCircle] = []
        let pulse = 1 + 0.04 * sin(t * 2.2) + (done ? 0.1 : 0)
        list.append(GooCircle(x: cx, y: cy, r: 46 * pulse))

        let n = min(count, 8)
        for i in 0..<n {
            let fi = CGFloat(i)
            var target: CGFloat = 0
            if !done && i >= idx { target = 18 + 4 * sin(t * 2.6 + fi) }
            subR[i] += (target - subR[i]) * f12
            let a = t * (0.9 + 0.12 * fi) + fi * 2.4
            let o = (36 + 10 * sin(t * 1.3 + fi)) * orb
            list.append(GooCircle(x: cx + cos(a) * o, y: cy + sin(a) * o, r: max(subR[i], 0)))
        }
        return list
    }
}

struct TransferWindow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    let isSender: Bool

    @State private var snapshot: [OutgoingItem] = []
    @State private var blob = BlobState()

    // MARK: Производные значения

    private var hasSnapshot: Bool { return isSender && !snapshot.isEmpty }

    private var totalBytes: Int {
        if hasSnapshot {
            var sum = 0
            for item in snapshot { sum += item.sizeBytes }
            return sum
        }
        return model.totalBytes
    }

    private var doneBytes: Int {
        if hasSnapshot {
            if model.transferCompleted && !model.busy { return totalBytes }
            let before = max(0, model.currentFileIndex - 1)
            var prior = 0
            for (i, item) in snapshot.enumerated() where i < before {
                prior += item.sizeBytes
            }
            return min(totalBytes, prior + model.transferredBytes)
        }
        return model.transferredBytes
    }

    private var progressValue: Double {
        if totalBytes <= 0 { return model.progress }
        return min(1, max(0, Double(doneBytes) / Double(totalBytes)))
    }

    private var isFailed: Bool { return !model.busy && model.status.hasPrefix("Ошибка") }
    private var isDone: Bool { return !model.busy && model.transferCompleted && !isFailed }

    // MARK: Экран

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let value = progressValue
        let failed = isFailed
        let done = isDone

        LiquidBackground {
            VStack(spacing: 0) {
                topRow(p, done: done, failed: failed)
                Spacer(minLength: 8)
                middle(p, value: value, done: done, failed: failed)
                Spacer(minLength: 8)
                statsCard(p, done: done)
                Spacer().frame(height: 14)
                actions(done: done, failed: failed)
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
        }
        .onAppear {
            if isSender { snapshot = model.queue }
            blob.count = max(1, snapshot.count)
            blob.idx = max(0, model.currentFileIndex - 1)
        }
        .onChange(of: model.currentFileIndex) { _, v in blob.idx = max(0, v - 1) }
        .onChange(of: snapshot.count) { _, v in blob.count = max(1, v) }
        .onChange(of: done) { _, v in blob.done = v }
    }

    // MARK: Верх

    private func topRow(_ p: GlassPalette, done: Bool, failed: Bool) -> some View {
        var chipText = isSender ? "Отправка" : "Приём"
        if failed {
            chipText = "Ошибка"
        } else if done {
            chipText = "Готово"
        } else if hasSnapshot && snapshot.count > 1 {
            chipText = "\(max(1, model.currentFileIndex)) из \(snapshot.count)"
        }

        return HStack {
            GlassChip(label: chipText, selected: !failed, icon: isSender ? "arrow.up" : "arrow.down", action: nil)
            Spacer()
            GlassIconButton(
                icon: done ? "checkmark" : "xmark",
                danger: !done && !failed
            ) {
                if model.busy {
                    model.cancelTransfer()
                } else {
                    model.closeTransferScreen()
                }
            }
        }
    }

    // MARK: Центр: кольцо + капля

    private func middle(_ p: GlassPalette, value: Double, done: Bool, failed: Bool) -> some View {
        let ringColors: [Color] = failed
            ? [Color(hex: 0xFF8A95), Color(hex: 0xFF453A)]
            : [Color(hex: 0x7DFFA0), Color(hex: 0x1FB84A)]
        let glowColor: Color = failed ? Color(hex: 0xFF453A, alpha: 0.6) : Color(hex: 0x30D158, alpha: 0.6)
        let state = blob

        return VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color(hex: 0x30D158, alpha: 0.18), lineWidth: 14)
                    .padding(7)
                Circle()
                    .trim(from: 0, to: CGFloat(value))
                    .stroke(
                        LinearGradient(colors: ringColors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .shadow(color: glowColor, radius: 8)
                    .padding(7)
                    .animation(.easeOut(duration: 0.18), value: value)

                GooView(provider: { time, size in state.circles(at: time, size: size) })
                    .frame(width: 230, height: 230)
                    .allowsHitTesting(false)

                centerLabel(p, value: value, done: done, failed: failed)
            }
            .frame(width: 292, height: 292)

            Text(fileTitle(done: done))
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(p.fg)
                .lineLimit(1)
                .truncationMode(.middle)

            Text(statusLine(done: done, failed: failed))
                .font(.system(size: 14))
                .foregroundColor(failed ? p.danger : (done ? p.accent : p.subtle))
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
    }

    private func centerLabel(_ p: GlassPalette, value: Double, done: Bool, failed: Bool) -> some View {
        VStack(spacing: 2) {
            if failed {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundColor(.white)
            } else if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundColor(.white)
            } else {
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                Text(String(format: "%.1f МБ/с", model.speedMBps))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.85))
            }
        }
        .shadow(color: Color.black.opacity(0.3), radius: 6, x: 0, y: 2)
        .allowsHitTesting(false)
    }

    private func fileTitle(done: Bool) -> String {
        if done && hasSnapshot {
            let word = BubbleGrouping.plural(snapshot.count, "файл", "файла", "файлов")
            return "\(snapshot.count) \(word) · \(Fmt.sizeHistory(totalBytes))"
        }
        if model.currentFileName.isEmpty { return isSender ? "Подготовка…" : "Приём…" }
        return model.currentFileName
    }

    private func statusLine(done: Bool, failed: Bool) -> String {
        if failed { return model.status }
        if done { return isSender ? "Отправка завершена" : "Файл принят" }
        if isSender { return "Отправка на \(model.ipText.trimmingCharacters(in: .whitespaces))…" }
        return "Приём…"
    }

    // MARK: Статистика

    private func statsCard(_ p: GlassPalette, done: Bool) -> some View {
        var c1 = ("Осталось", Fmt.eta(remaining: totalBytes - doneBytes, speedMBps: model.speedMBps))
        var c2 = ("Передано", Fmt.sizeHistory(doneBytes))
        var c3 = ("Всего", Fmt.sizeHistory(totalBytes))
        if done {
            c1 = ("Средняя", Fmt.speed(model.stats.avg) + " МБ/с")
            c2 = ("Макс.", Fmt.speed(model.stats.maxOrNil) + " МБ/с")
            c3 = ("Мин.", Fmt.speed(model.stats.minValue) + " МБ/с")
        }

        return GlassCard(radius: 28, padding: .sym(h: 4, v: 14)) {
            HStack(spacing: 0) {
                statColumn(c1.0, c1.1, p)
                Rectangle().fill(p.subtle.opacity(0.35)).frame(width: 1, height: 30)
                statColumn(c2.0, c2.1, p)
                Rectangle().fill(p.subtle.opacity(0.35)).frame(width: 1, height: 30)
                statColumn(c3.0, c3.1, p)
            }
        }
    }

    private func statColumn(_ label: String, _ value: String, _ p: GlassPalette) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(p.fg)
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(p.subtle)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Кнопки

    @ViewBuilder
    private func actions(done: Bool, failed: Bool) -> some View {
        if model.busy {
            GlassButton(label: "Отменить", danger: true, expand: true) { model.cancelTransfer() }
        } else if done && isSender {
            HStack(spacing: 12) {
                GlassButton(label: "+ Ещё", expand: true) {
                    model.closeTransferScreen()
                    model.openSendMenu()
                }
                GlassButton(label: "Готово", active: true, expand: true) { model.closeTransferScreen() }
            }
        } else if done {
            GlassButton(label: "Готово", active: true, expand: true) { model.closeTransferScreen() }
        } else {
            GlassButton(label: "Закрыть", expand: true) { model.closeTransferScreen() }
        }
    }
}
