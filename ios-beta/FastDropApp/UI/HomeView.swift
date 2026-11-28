import SwiftUI
import UIKit

private struct StageRectKey: PreferenceKey {
    static let defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// Контейнер, который гаснет, когда пользователь тянет кнопку отправки к центру.
private struct FadeContainer<Content: View>: View {
    @ObservedObject var bridge: StageBridge
    let content: Content

    init(bridge: StageBridge, @ViewBuilder content: () -> Content) {
        self.bridge = bridge
        self.content = content()
    }

    var body: some View {
        content
            .opacity(Double(1 - bridge.fade))
            .allowsHitTesting(bridge.fade < 0.09)
    }
}

private struct BlinkDot: View {
    let color: Color
    @State private var on = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .opacity(on ? 1 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite
    @StateObject private var bridge = StageBridge()
    @State private var stageRect: CGRect = .zero
    @State private var tip: String?
    @State private var tipTask: Task<Void, Never>?

    private var ipValid: Bool { return IPCheck.isValidIPv4(model.ipText) }

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        let groupList = BubbleGrouping.groups(from: model.queue)

        LiquidBackground(active: model.screens.isEmpty && model.drawerT < 0.999) {
            ZStack {
                FadeContainer(bridge: bridge) {
                    scrollColumn(p, groupList)
                }
                SendStage(
                    groups: groupList,
                    stageRect: stageRect,
                    hasFiles: !model.queue.isEmpty,
                    ipValid: ipValid,
                    isWhite: isWhite,
                    windowOpen: model.transferScreenOpen,
                    bridge: bridge,
                    onTrigger: { model.startSendingQueue() },
                    onTip: { text in showTip(text) },
                    onRemove: { keys in removeGroups(keys) },
                    onToast: { text in model.toast(text, seconds: 2) }
                )
                .ignoresSafeArea()
            }
        }
        .onPreferenceChange(StageRectKey.self) { rect in
            stageRect = rect
        }
    }

    // MARK: Колонка интерфейса

    private func scrollColumn(_ p: GlassPalette, _ groupList: [BubbleGroup]) -> some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 12) {
                    topBar(p)
                    hero
                    stagePlaceholder(p, groupList)
                    recipientCard(p)
                }
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 184, trailing: 16))
                .frame(minHeight: geo.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                hideKeyboard()
                if model.menuOpen { model.menuOpen = false }
            })
        }
    }

    private var hero: some View {
        CompactReceiveCard(
            deviceName: model.myName,
            ips: model.myIps,
            state: model.receiveState,
            icon: model.myIcon,
            onTap: { model.toggleReceive() },
            onCopyIp: { ip in model.copyIp(ip) }
        )
    }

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

    // MARK: Сцена с пузырьками (сами пузырьки рисует SendStage поверх)

    private func stagePlaceholder(_ p: GlassPalette, _ groupList: [BubbleGroup]) -> some View {
        ZStack {
            Color.clear
            stageContent(p, groupList)
            tipLayer(p)
            menuLayer
        }
        .frame(minHeight: 120, maxHeight: .infinity)
        .background(
            GeometryReader { g in
                Color.clear.preference(key: StageRectKey.self, value: g.frame(in: .global))
            }
        )
        .animation(.easeOut(duration: 0.22), value: model.menuOpen)
    }

    @ViewBuilder
    private func stageContent(_ p: GlassPalette, _ groupList: [BubbleGroup]) -> some View {
        if groupList.isEmpty {
            emptyState(p)
        } else {
            bottomRow(p, groupList)
        }
    }

    private func emptyState(_ p: GlassPalette) -> some View {
        Button {
            model.openSendMenu()
        } label: {
            VStack(spacing: 10) {
                GlassCard(radius: 999, padding: .all(0), tint: p.accent) {
                    Image(systemName: "plus")
                        .font(.system(size: 34, weight: .light))
                        .foregroundColor(p.accent)
                        .frame(width: 84, height: 84)
                }
                Text("Выбрать файл")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(p.fg)
                Text("или перетащите их сюда")
                    .font(.system(size: 13))
                    .foregroundColor(p.subtle)
            }
        }
        .buttonStyle(PressableStyle())
        .opacity(model.menuOpen ? 0 : 1)
    }

    private func bottomRow(_ p: GlassPalette, _ groupList: [BubbleGroup]) -> some View {
        var picks = 0
        for g in groupList {
            picks += g.key == "more" ? g.keys.count : 1
        }
        var bytes = 0
        for item in model.queue { bytes += item.sizeBytes }
        let word = BubbleGrouping.plural(picks, "элемент", "элемента", "элементов")

        return VStack {
            Spacer()
            HStack {
                GlassCard(radius: 999, padding: .sym(h: 15, v: 9)) {
                    Text("\(picks) \(word) · \(Fmt.sizeHistory(bytes))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(p.fg)
                }
                Spacer()
                GlassIconButton(icon: "plus", size: 44) { model.openSendMenu() }
            }
        }
    }

    @ViewBuilder
    private func tipLayer(_ p: GlassPalette) -> some View {
        if let tip {
            VStack {
                GlassCard(radius: 999, padding: .sym(h: 15, v: 9)) {
                    Text(tip)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(p.fg)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var menuLayer: some View {
        if model.menuOpen && !model.busy {
            AddMenuPanel()
        }
    }

    private func showTip(_ text: String) {
        withAnimation(.easeOut(duration: 0.25)) { tip = text }
        tipTask?.cancel()
        tipTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) { tip = nil }
            }
        }
    }

    private func removeGroups(_ keys: [String]) {
        if model.busy { return }
        let set = Set(keys)
        model.queue.removeAll { set.contains(BubbleGrouping.key(for: $0)) }
    }

    // MARK: Получатель

    private func recipientCard(_ p: GlassPalette) -> some View {
        let trimmed = model.ipText.trimmingCharacters(in: .whitespaces)
        let showBad = !trimmed.isEmpty && !ipValid

        return GlassCard(radius: 30, padding: .all(16)) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    GlassLabel("ПОЛУЧАТЕЛЬ")
                    Spacer()
                    BlinkDot(color: ipValid ? p.accent : p.subtle)
                    Text(ipValid ? "Готов" : "Укажите IP")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(ipValid ? p.accent : p.subtle)
                }
                peersRow(p)
                GlassTextField(
                    text: $model.ipText,
                    hint: "192.168.0.14",
                    keyboard: .decimalPad,
                    mono: true,
                    suffix: AnyView(ipSuffix(p)),
                    onSubmit: { hideKeyboard() }
                )
                .overlay(
                    Capsule()
                        .stroke(p.danger, lineWidth: 1.5)
                        .opacity(showBad ? 1 : 0)
                )
                quickChips
            }
        }
    }

    @ViewBuilder
    private func peersRow(_ p: GlassPalette) -> some View {
        if !model.peers.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.peers) { peer in
                        peerChip(peer, p)
                    }
                }
                .padding(2)
            }
        }
    }

    private func peerChip(_ peer: DiscoveredPeer, _ p: GlassPalette) -> some View {
        let selected = model.ipText.trimmingCharacters(in: .whitespaces) == peer.ip
        let fill: Color = selected ? p.accent.opacity(0.25) : p.fg.opacity(0.08)
        let edge: Color = selected ? p.accent : Color.clear

        return Button {
            model.ipText = peer.ip
            Haptics.selection()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: Fmt.symbol(forOS: peer.os))
                    .font(.system(size: 20))
                    .foregroundColor(selected ? p.accent : p.fg)
                VStack(alignment: .leading, spacing: 0) {
                    Text(peer.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundColor(p.fg)
                    Text(peer.ip)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(p.subtle)
                }
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 14))
            .background(Capsule().fill(fill))
            .overlay(Capsule().stroke(edge, lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle())
    }

    private var quickChips: some View {
        HStack(spacing: 8) {
            GlassChip(label: ".") { model.ipText += "." }
            GlassChip(label: Config.defaultIP) { model.ipText = Config.defaultIP }
            GlassChip(label: "192.168.1.") { model.ipText = "192.168.1." }
            Spacer(minLength: 0)
        }
    }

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
}

// MARK: - Меню «Выбрать файл»

private struct AddMenuPanel: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.isWhite) private var isWhite

    var body: some View {
        let p = GlassPalette(isWhite: isWhite)
        GlassCard(radius: 999, padding: .all(6)) {
            HStack(spacing: 0) {
                item("doc.on.clipboard", "Вставить", p) { model.enqueueClipboard() }
                item("text.alignleft", "Текст", p) { model.openComposer() }
                item("doc.fill", "Файл", p) { model.openImporter(.files) }
                item("folder.fill", "Папка", p) { model.openImporter(.folder) }
                Button {
                    Haptics.selection()
                    model.menuOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(p.subtle)
                        .frame(width: 46, height: 64)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    private func item(_ icon: String, _ label: String, _ p: GlassPalette, _ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            model.menuAction(action)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20))
                Text(label).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(p.fg)
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
