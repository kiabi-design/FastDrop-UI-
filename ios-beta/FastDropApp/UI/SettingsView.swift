import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    let onClose: () -> Void

    @State private var nameText = ""
    @State private var nameTask: Task<Void, Never>?

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)

        LiquidBackground {
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        GlassIconButton(icon: "chevron.left") { onClose() }
                        Text("Настройки · v\(Config.appVersion) β")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(p.fg)
                            .frame(maxWidth: .infinity)
                        Spacer().frame(width: 44)
                    }
                    Spacer().frame(height: 18)

                    // Тема
                    GlassCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Белый фон")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(p.fg)
                                Text(isWhite ? "Включён белый фон" : "Включён OLED-чёрный фон")
                                    .font(.system(size: 13))
                                    .foregroundColor(p.subtle)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { model.settings.isWhiteTheme },
                                set: { model.updateTheme($0) }
                            ))
                            .labelsHidden()
                            .tint(p.accent)
                        }
                    }
                    Spacer().frame(height: 16)

                    // Название устройства
                    GlassCard {
                        VStack(alignment: .leading, spacing: 0) {
                            GlassLabel("НАЗВАНИЕ УСТРОЙСТВА")
                            Spacer().frame(height: 12)
                            GlassTextField(text: $nameText, hint: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
                            Spacer().frame(height: 8)
                            Text("Так вас видят другие устройства")
                                .font(.system(size: 12))
                                .foregroundColor(p.subtle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer().frame(height: 16)

                    // Папка сохранения
                    GlassCard {
                        VStack(alignment: .leading, spacing: 0) {
                            GlassLabel("ПАПКА СОХРАНЕНИЯ")
                            Spacer().frame(height: 12)
                            GlassCard(radius: 999, padding: .sym(h: 20, v: 14)) {
                                Text(model.settings.customSaveDir ?? "По умолчанию: папка FastDrop")
                                    .font(.system(size: 14))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundColor(model.settings.customSaveDir == nil ? p.subtle : p.fg)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Spacer().frame(height: 12)
                            HStack(spacing: 8) {
                                GlassChip(label: "Выбрать папку", icon: "folder.fill") { model.openImporter(.saveDir) }
                                GlassChip(label: "По умолчанию") { model.resetSaveDir() }
                                Spacer(minLength: 0)
                            }
                            Spacer().frame(height: 10)
                            Text("По умолчанию файлы лежат в «Файлы» → FastDrop → FastDrop")
                                .font(.system(size: 12))
                                .foregroundColor(p.subtle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 32, trailing: 16))
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { nameText = model.settings.deviceName ?? "" }
        .onChange(of: nameText) { _, value in
            if value.count > 24 {
                nameText = String(value.prefix(24))
                return
            }
            nameTask?.cancel()
            nameTask = Task {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                let v = value.trimmingCharacters(in: .whitespaces)
                if v == (model.settings.deviceName ?? "") { return }
                model.updateDeviceName(v.isEmpty ? nil : v)
            }
        }
    }
}
