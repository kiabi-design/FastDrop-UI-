import ActivityKit
import Foundation

/// Показывает ход приёма и отправки в Dynamic Island и на экране блокировки.
@MainActor
final class LiveActivityController {
    private var activity: Activity<TransferActivityAttributes>?
    private var wasActive = false
    private var isSender = false
    private var sizes: [Int] = []
    private var lastPush = Date.distantPast

    /// Вызывается раз в секунду и при смене состояния передачи.
    func sync(_ model: AppModel) {
        let active = model.busy || model.rxSeriesActive
        if active {
            if !wasActive { begin(model) }
            wasActive = true
            push(model, force: false)
        } else if wasActive {
            wasActive = false
            finish(model)
        }
    }

    private func currentPhase(_ m: AppModel) -> String {
        if isSender { return "sending" }
        return m.isReceivingNow ? "receiving" : "waiting"
    }

    private func begin(_ m: AppModel) {
        isSender = m.isTransferring
        sizes = []
        if isSender {
            for item in m.queue { sizes.append(item.sizeBytes) }
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activity = nil
            return
        }
        let content = ActivityContent(state: makeState(m, phase: currentPhase(m)), staleDate: nil)
        activity = try? Activity.request(
            attributes: TransferActivityAttributes(isSender: isSender),
            content: content,
            pushType: nil
        )
        lastPush = Date()
    }

    private func push(_ m: AppModel, force: Bool) {
        guard let a = activity else { return }
        if !force && Date().timeIntervalSince(lastPush) < 1 { return }
        lastPush = Date()
        let content = ActivityContent(state: makeState(m, phase: currentPhase(m)), staleDate: nil)
        Task { await a.update(content) }
    }

    private func finish(_ m: AppModel) {
        guard let a = activity else { return }
        activity = nil

        var phase = "done"
        if m.status.hasPrefix("Ошибка") {
            phase = "failed"
        } else if !m.transferCompleted {
            phase = "cancelled"
        }

        let content = ActivityContent(state: makeState(m, phase: phase), staleDate: nil)
        Task {
            if phase == "cancelled" {
                await a.end(nil, dismissalPolicy: .immediate)
            } else {
                await a.end(content, dismissalPolicy: .after(Date().addingTimeInterval(8)))
            }
        }
    }

    private func makeState(_ m: AppModel, phase: String) -> TransferActivityAttributes.ContentState {
        var progress = m.progress
        var done = m.transferredBytes
        var total = m.totalBytes
        var title = m.currentFileName
        var count = m.rxFiles.count

        if isSender && !sizes.isEmpty {
            var sum = 0
            for s in sizes { sum += s }
            let before = max(0, m.currentFileIndex - 1)
            var prior = 0
            for (i, s) in sizes.enumerated() where i < before { prior += s }
            total = sum
            done = phase == "done" ? sum : min(sum, prior + m.transferredBytes)
            progress = sum > 0 ? Double(done) / Double(sum) : m.progress
            count = sizes.count
        }

        if !isSender && (phase == "waiting" || title.isEmpty) {
            title = "Принято файлов: \(count)"
        }
        if title.isEmpty { title = isSender ? "Отправка" : "Приём" }
        if phase == "done" { progress = 1 }

        return TransferActivityAttributes.ContentState(
            title: title,
            progress: min(1, max(0, progress)),
            speed: m.speedMBps,
            doneBytes: done,
            totalBytes: total,
            count: count,
            phase: phase
        )
    }
}
