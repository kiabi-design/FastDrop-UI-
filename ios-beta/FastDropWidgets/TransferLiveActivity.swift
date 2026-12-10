import ActivityKit
import WidgetKit
import SwiftUI

private let fdBlue = Color(red: 0.30, green: 0.56, blue: 0.96)

private func phaseIcon(_ state: TransferActivityAttributes.ContentState, isSender: Bool) -> String {
    switch state.phase {
    case "done": return "checkmark.circle.fill"
    case "failed": return "exclamationmark.triangle.fill"
    default: return isSender ? "arrow.up.circle.fill" : "arrow.down.circle.fill"
    }
}

private func percentText(_ state: TransferActivityAttributes.ContentState) -> String {
    return "\(Int((state.progress * 100).rounded()))%"
}

private func sizeText(_ bytes: Int) -> String {
    let mb = Double(bytes) / 1_048_576.0
    if mb < 1024 { return String(format: "%.1f МБ", mb) }
    return String(format: "%.2f ГБ", mb / 1024.0)
}

private func statusText(_ state: TransferActivityAttributes.ContentState, isSender: Bool) -> String {
    switch state.phase {
    case "done": return isSender ? "Отправлено" : "Принято"
    case "failed": return "Ошибка передачи"
    case "waiting": return "Ожидание следующих файлов"
    case "sending": return String(format: "Отправка · %.1f МБ/с", state.speed)
    default: return String(format: "Приём · %.1f МБ/с", state.speed)
    }
}

struct TransferLockScreenView: View {
    let state: TransferActivityAttributes.ContentState
    let isSender: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: phaseIcon(state, isSender: isSender))
                    .font(.system(size: 22))
                    .foregroundColor(fdBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text(statusText(state, isSender: isSender))
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(percentText(state))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            ProgressView(value: state.progress)
                .tint(fdBlue)
            HStack {
                Text("\(sizeText(state.doneBytes)) из \(sizeText(state.totalBytes))")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(16)
    }
}

struct TransferLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TransferActivityAttributes.self) { context in
            TransferLockScreenView(state: context.state, isSender: context.attributes.isSender)
                .activityBackgroundTint(Color.black.opacity(0.8))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: phaseIcon(context.state, isSender: context.attributes.isSender))
                        .font(.system(size: 26))
                        .foregroundColor(fdBlue)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(percentText(context.state))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: context.state.progress)
                            .tint(fdBlue)
                        HStack {
                            Text(statusText(context.state, isSender: context.attributes.isSender))
                            Spacer()
                            Text("\(sizeText(context.state.doneBytes)) из \(sizeText(context.state.totalBytes))")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: phaseIcon(context.state, isSender: context.attributes.isSender))
                    .foregroundColor(fdBlue)
            } compactTrailing: {
                Text(percentText(context.state))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: phaseIcon(context.state, isSender: context.attributes.isSender))
                    .foregroundColor(fdBlue)
            }
            .keylineTint(fdBlue)
        }
    }
}
