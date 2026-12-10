import SwiftUI
import UIKit
import QuickLook
import UniformTypeIdentifiers

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var live = LiveActivityController()
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let isWhite = model.settings.isWhiteTheme
        let transferActive = model.busy || model.rxSeriesActive
        let importerTypes: [UTType] = (model.importerMode == .files) ? [.item] : [.folder]

        ZStack {
            DrawerStack()
                .allowsHitTesting(model.screens.isEmpty)

            ForEach(model.screens) { screen in
                screenView(screen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(transition(for: screen))
            }

            if model.dropHover { DropOverlay() }
            if model.showComposer { ComposerOverlay() }

            if let text = model.toastText {
                VStack {
                    Spacer()
                    ToastView(text: text).padding(.bottom, 34)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toastText)
        .environment(\.isWhite, isWhite)
        .preferredColorScheme(isWhite ? .light : .dark)
        .background(isWhite ? Color(hex: 0xEDF0F5) : Color.black)
        .onDrop(of: [UTType.item], isTargeted: $model.dropHover) { providers in
            model.handleDrop(providers)
            return true
        }
        .fileImporter(
            isPresented: $model.showImporter,
            allowedContentTypes: importerTypes,
            allowsMultipleSelection: model.importerMode == .files
        ) { result in
            model.handleImport(result)
        }
        .quickLookPreview($model.previewURL)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.restartNetwork() }
        }
        .onChange(of: transferActive) { _, active in
            // Пока идёт передача: экран не гаснет, приложение не засыпает, статус в Dynamic Island.
            UIApplication.shared.isIdleTimerDisabled = active
            BackgroundKeeper.shared.setActive(active)
            live.sync(model)
        }
        .onReceive(ticker) { _ in
            live.sync(model)
        }
        .task { await model.bootstrap() }
    }

    @ViewBuilder
    private func screenView(_ screen: Screen) -> some View {
        switch screen {
        case .transfer(let isSender): TransferWindow(isSender: isSender)
        case .history: HistoryView()
        case .incomingText(let message): IncomingTextView(message: message)
        }
    }

    /// Окно передачи появляется плавно (при отправке — после того, как «капля» долетела до центра).
    private func transition(for screen: Screen) -> AnyTransition {
        switch screen {
        case .transfer(let isSender):
            let delay: Double = isSender ? 0.52 : 0
            let appear = AnyTransition.opacity.animation(.easeInOut(duration: 0.45).delay(delay))
            let leave = AnyTransition.opacity.animation(.easeInOut(duration: 0.3))
            return AnyTransition.asymmetric(insertion: appear, removal: leave)
        default:
            return AnyTransition.move(edge: .trailing)
        }
    }
}

// MARK: - Главный экран + выезжающая панель настроек

private struct DrawerStack: View {
    @EnvironmentObject private var model: AppModel
    @State private var dragStart: CGFloat?
    @State private var dragIsHorizontal: Bool?

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let t = model.drawerT

            ZStack {
                HomeView()
                    .offset(x: w * 0.22 * t)
                    .opacity(t >= 1 ? 0 : 1)

                if t > 0 {
                    Color.black.opacity(0.45 * t)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)

                    SettingsView(onClose: { model.closeDrawer() })
                        .offset(x: -w * (1 - t))
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        if dragIsHorizontal == nil {
                            // Открывать панель можно только свайпом от левого края:
                            // остальная область занята пузырьками и кнопкой отправки.
                            let horizontal = abs(value.translation.width) > abs(value.translation.height)
                            let fromEdge = value.startLocation.x < 28 || model.drawerT > 0
                            dragIsHorizontal = horizontal && fromEdge
                            if dragIsHorizontal == true {
                                dragStart = model.drawerT
                                hideKeyboard()
                            }
                        }
                        guard dragIsHorizontal == true, let start = dragStart else { return }
                        model.drawerT = min(max(start + value.translation.width / w, 0), 1)
                    }
                    .onEnded { value in
                        defer {
                            dragStart = nil
                            dragIsHorizontal = nil
                        }
                        guard dragIsHorizontal == true, let start = dragStart else { return }
                        let projected = start + value.predictedEndTranslation.width / w
                        let open = projected > 0.5
                        withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.3)) {
                            model.drawerT = open ? 1 : 0
                        }
                    }
            )
        }
    }
}

// MARK: - Оверлеи

private struct DropOverlay: View {
    @Environment(\.isWhite) private var isWhite

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
            GlassCard(radius: 32, padding: .sym(h: 28, v: 24), tint: p.accent) {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 40))
                        .foregroundColor(p.accent)
                    Text("Отпустите, чтобы добавить")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(p.fg)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ComposerOverlay: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { hideKeyboard() }

            GlassCard(radius: 32, padding: .all(20)) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Отправить текст")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(p.fg)
                    Spacer().frame(height: 14)
                    GlassTextField(
                        text: $model.composerText,
                        hint: "Введите текст или ссылку...",
                        multiline: true,
                        autofocus: true
                    )
                    Spacer().frame(height: 16)
                    HStack(spacing: 12) {
                        GlassButton(label: "Отмена", expand: true) {
                            hideKeyboard()
                            model.showComposer = false
                        }
                        GlassButton(label: "Добавить", active: true, expand: true) {
                            hideKeyboard()
                            model.submitComposer()
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }
}
