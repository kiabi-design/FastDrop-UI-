import SwiftUI
import UIKit

struct IncomingTextView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    let message: IncomingMessage

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)

        LiquidBackground {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                header(p)
                messageBlock(p)
                Spacer(minLength: 0)
                GlassButton(label: "Закрыть", icon: "xmark") { model.pop() }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
    }

    private func header(_ p: GlassPalette) -> some View {
        VStack(spacing: 0) {
            GlassCard(radius: 999, padding: .all(0), tint: p.accent) {
                Image(systemName: "iphone")
                    .font(.system(size: 40))
                    .foregroundColor(p.accent)
                    .frame(width: 92, height: 92)
            }
            Spacer().frame(height: 20)
            Text(message.senderName.isEmpty ? "Устройство" : message.senderName)
                .font(.system(size: 32, weight: .bold))
                .tracking(-0.5)
                .foregroundColor(p.fg)
                .multilineTextAlignment(.center)
            if !message.deviceLabel.isEmpty {
                Spacer().frame(height: 10)
                GlassChip(label: message.deviceLabel, mono: true, action: nil)
            }
            Spacer().frame(height: 26)
        }
    }

    private func messageBlock(_ p: GlassPalette) -> some View {
        VStack(spacing: 0) {
            Text("отправил вам сообщение:")
                .font(.system(size: 15))
                .foregroundColor(p.subtle)
            Spacer().frame(height: 14)

            GlassCard(radius: 28, padding: .all(18)) {
                ScrollView {
                    Text(message.text)
                        .font(.system(size: 16))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .foregroundColor(p.fg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 110, maxHeight: 260)
            }
            Spacer().frame(height: 20)

            HStack(spacing: 12) {
                GlassButton(label: "Проверка", icon: "checkmark.circle", expand: true) {
                    model.toast("Сообщение получено")
                }
                GlassButton(label: "Копировать", icon: "doc.on.doc", active: true, expand: true) {
                    UIPasteboard.general.string = message.text
                    model.toast("Скопировано в буфер обмена")
                }
            }
        }
    }
}
