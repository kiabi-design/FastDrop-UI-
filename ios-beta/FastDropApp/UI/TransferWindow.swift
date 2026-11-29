import SwiftUI

/// Окно передачи.
/// Отправка: пузырьки разлетаются по экрану, у каждого свой прогресс, заполненные втягиваются в «дыру».
/// Приём: капли рождаются из «дыры» и остаются на экране (тап — файл, удержание — папка).
struct TransferWindow: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    let isSender: Bool

    @State private var snapshot: [OutgoingItem] = []

    // MARK: Производные значения

    private var hasSnapshot: Bool { return isSender && !snapshot.isEmpty }

    /// Идёт передача (для приёма — ещё и пауза между файлами серии).
    private var isActive: Bool {
        if isSender { return model.busy }
        return model.busy || model.rxSeriesActive
    }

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
        if !isSender { return model.progress }
        if totalBytes <= 0 { return model.progress }
        return min(1, max(0, Double(doneBytes) / Double(totalBytes)))
    }

    private var isFailed: Bool { return !isActive && model.status.hasPrefix("Ошибка") }
    private var isDone: Bool { return !isActive && model.transferCompleted && !isFailed }

    // Приём: итоги серии.
    private var rxReceivedBytes: Int {
        var sum = 0
        for f in model.rxFiles { sum += f.done ? f.bytes : f.received }
        return sum
    }

    private var rxDoneCount: Int {
        var n = 0
        for f in model.rxFiles where f.done { n += 1 }
        return n
    }

    private var rxSeriesEnded: Bool {
        return !model.rxSeriesActive && !model.isReceivingNow && !model.rxFiles.isEmpty
    }

    /// Пузыри отправки и доля каждого, уже переданная получателю.
    private func sinkItems(done: Bool) -> [SinkItem] {
        if !hasSnapshot { return [] }
        let groups = BubbleGrouping.groups(from: snapshot)
        let before = max(0, model.currentFileIndex - 1)
        var doneByKey: [String: Int] = [:]
        for (i, item) in snapshot.enumerated() {
            let k = BubbleGrouping.key(for: item)
            if done || i < before {
                doneByKey[k, default: 0] += item.sizeBytes
            } else if i == before && model.busy {
                doneByKey[k, default: 0] += model.transferredBytes
            }
        }
        var list: [SinkItem] = []
        for g in groups {
            var sent = 0
            for key in g.keys { sent += doneByKey[key] ?? 0 }
            var fraction: Double = 0
            if done {
                fraction = 1
            } else if g.bytes > 0 {
                fraction = min(1, max(0, Double(sent) / Double(g.bytes)))
            }
            list.append(SinkItem(key: g.key, emoji: g.emoji, bytes: g.bytes, fraction: fraction, multi: g.count > 1))
        }
        return list
    }

    // MARK: Экран

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let value = progressValue
        let failed = isFailed
        let done = isDone

        LiquidBackground {
            VStack(spacing: 0) {
                topRow(p, done: done, failed: failed)
                stage(p, value: value, done: done, failed: failed)
                titleBlock(p, done: done, failed: failed)
                Spacer().frame(height: 10)
                statsCard(p, done: done)
                Spacer().frame(height: 14)
                actions(done: done, failed: failed)
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
        }
        .onAppear {
            if isSender { snapshot = model.queue }
        }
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
        } else if !isSender && model.rxFiles.count > 1 {
            chipText = "Приём · \(model.rxFiles.count)"
        }

        return HStack {
            GlassChip(label: chipText, selected: !failed, icon: isSender ? "arrow.up" : "arrow.down", action: nil)
            Spacer()
            GlassIconButton(
                icon: done ? "checkmark" : "xmark",
                danger: isActive
            ) {
                if isActive {
                    model.cancelTransfer()
                } else {
                    model.closeTransferScreen()
                }
            }
        }
    }

    // MARK: Сцена

    private func stage(_ p: GlassPalette, value: Double, done: Bool, failed: Bool) -> some View {
        ZStack {
            stageLayer(done: done, failed: failed)
            centerLabel(value: value, done: done, failed: failed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func stageLayer(done: Bool, failed: Bool) -> some View {
        if isSender {
            SinkStage(items: sinkItems(done: done), finished: done, failed: failed)
        } else {
            RxStage(
                files: model.rxFiles,
                seriesEnded: rxSeriesEnded,
                failed: failed,
                onOpenFile: { path in model.openReceivedFile(path) },
                onOpenFolder: { path in model.openFolder(ofPath: path) },
                onToast: { text in model.toast(text, seconds: 2) }
            )
        }
    }

    private func centerLabel(value: Double, done: Bool, failed: Bool) -> some View {
        let receivingNow = model.isReceivingNow
        let waiting = !isSender && model.rxSeriesActive && !model.isReceivingNow

        return VStack(spacing: 1) {
            if failed {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 30, weight: .bold))
            } else if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 30, weight: .bold))
            } else if waiting {
                Text("\(model.rxFiles.count)")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("принято")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(0.75)
            } else if isSender || receivingNow {
                Text("\(Int((value * 100).rounded()))%")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(String(format: "%.1f МБ/с", model.speedMBps))
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(0.75)
            }
        }
        .foregroundColor(Color.white.opacity(0.92))
        .allowsHitTesting(false)
    }

    private func titleBlock(_ p: GlassPalette, done: Bool, failed: Bool) -> some View {
        VStack(spacing: 6) {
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

    private func fileTitle(done: Bool) -> String {
        if isSender {
            if done && hasSnapshot {
                let word = BubbleGrouping.plural(snapshot.count, "файл", "файла", "файлов")
                return "\(snapshot.count) \(word) · \(Fmt.sizeHistory(totalBytes))"
            }
            if model.currentFileName.isEmpty { return "Подготовка…" }
            return model.currentFileName
        }

        if model.isReceivingNow && !model.currentFileName.isEmpty { return model.currentFileName }
        if !model.rxFiles.isEmpty {
            let n = model.rxFiles.count
            let word = BubbleGrouping.plural(n, "файл", "файла", "файлов")
            return "Принято: \(n) \(word) · \(Fmt.sizeHistory(rxReceivedBytes))"
        }
        return "Приём…"
    }

    private func statusLine(done: Bool, failed: Bool) -> String {
        if failed { return model.status }
        if done { return isSender ? "Отправка завершена" : "Приём завершён" }
        if isSender { return "Отправка на \(model.ipText.trimmingCharacters(in: .whitespaces))…" }
        if model.isReceivingNow { return "Приём…" }
        return "Ожидание следующих файлов…"
    }

    // MARK: Статистика

    private func statsCard(_ p: GlassPalette, done: Bool) -> some View {
        var c1 = ("Осталось", Fmt.eta(remaining: totalBytes - doneBytes, speedMBps: model.speedMBps))
        var c2 = ("Передано", Fmt.sizeHistory(doneBytes))
        var c3 = ("Всего", Fmt.sizeHistory(totalBytes))
        if !isSender {
            c1 = ("Принято", "\(rxDoneCount)")
            c2 = ("Размер", Fmt.sizeHistory(rxReceivedBytes))
            c3 = ("Скорость", String(format: "%.1f МБ/с", model.speedMBps))
        }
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
        if isActive {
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
