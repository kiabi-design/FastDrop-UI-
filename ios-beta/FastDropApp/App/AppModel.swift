import SwiftUI
import UIKit
import Network
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    // MARK: Настройки и экран
    @Published var settings = AppSettings()
    @Published var loaded = false
    @Published var screens: [Screen] = []
    @Published var drawerT: CGFloat = 0
    @Published var toastText: String?
    @Published var previewURL: URL?

    // MARK: Сеть
    @Published var myIps: [String] = []
    @Published var peers: [DiscoveredPeer] = []
    @Published var isListening = false
    @Published var listenError: String?

    // MARK: Передача
    @Published var isTransferring = false
    @Published var isReceivingNow = false
    @Published var transferCompleted = false
    @Published var cancelRequested = false
    @Published var showStatusCard = false
    @Published var status = "Готово · v\(Config.appVersion)"
    @Published var currentFileName = ""
    @Published var currentFileIndex = 0
    @Published var totalFilesCount = 0
    @Published var progress = 0.0
    @Published var speedMBps = 0.0
    @Published var transferredBytes = 0
    @Published var totalBytes = 0
    @Published var etaText = "--:--"
    @Published var stats = SpeedStats()
    @Published var lastSavedPath: String?
    @Published var lastSavedFolder: String?

    // MARK: Серия приёма (несколько файлов подряд)
    @Published var rxFiles: [RxFile] = []
    @Published var rxSeriesActive = false
    private var rxEndTask: Task<Void, Never>?
    private var rxTextTask: Task<Void, Never>?

    // MARK: Очередь и ввод
    @Published var queue: [OutgoingItem] = []
    @Published var ipText = Config.defaultIP
    @Published var menuOpen = false
    @Published var dropHover = false
    @Published var showComposer = false
    @Published var composerText = ""
    @Published var showImporter = false
    @Published var importerMode: ImporterMode = .files

    // MARK: Внутреннее
    private var receiveEnabled = true
    private let discovery = DiscoveryService()
    private let receiver: ReceiverService
    private var peerSeen: [String: Date] = [:]
    private var beaconTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var hideCardTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private let cancelFlag = Locked(false)
    private let sendConnection = Locked<NWConnection?>(nil)
    private var accessedSaveURL: URL?
    private var started = false

    init() {
        receiver = ReceiverService(saveDirectory: AppModel.defaultSaveDirectory())
    }

    // MARK: - Производные значения

    var busy: Bool { isTransferring || isReceivingNow }
    var transferScreenOpen: Bool { screens.contains { $0.id == "transfer" } }
    var myOs: String { "iPhone" }
    var myIcon: String { Fmt.symbol(forOS: myOs) }

    var myName: String {
        if let custom = settings.deviceName?.trimmingCharacters(in: .whitespaces), !custom.isEmpty { return custom }
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    var receiveState: ReceiveState {
        if isReceivingNow { return .receiving }
        if isTransferring { return .sending }
        if isListening { return .waiting }
        if listenError != nil { return .error }
        return .off
    }

    /// 0…1: насколько «оживлять» фон (Metal) во время передачи.
    var energy: Double {
        busy ? min(1.0, 0.4 + speedMBps / 30.0) : 0
    }

    // MARK: - Запуск

    func bootstrap() async {
        guard !started else { return }
        started = true
        settings = SettingsStore.load()
        loaded = true
        receiver.saveDirectory.value = resolveSaveDirectory()

        let stream = receiver.events
        eventsTask = Task { [weak self] in
            for await event in stream {
                self?.handleReceive(event)
            }
        }

        refreshLocalIps()
        startUdpRadar()
        startReceiving(quiet: true)
    }

    func toast(_ text: String, seconds: Double = 1.5) {
        toastText = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { self?.toastText = nil }
        }
    }

    /// После возврата в приложение сокеты могли «уснуть» — пересоздаём их.
    func restartNetwork() {
        guard started, !busy else { return }
        refreshLocalIps()
        startUdpRadar()
        if receiveEnabled {
            receiver.stop()
            isListening = false
            startReceiving(quiet: true)
        }
    }

    func refreshLocalIps() {
        myIps = NetworkInfo.localIPv4Addresses()
    }

    // MARK: - Папка сохранения

    static func defaultSaveDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("FastDrop", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func resolveSaveDirectory() -> URL {
        if let bookmark = settings.customSaveBookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                if accessedSaveURL != url {
                    accessedSaveURL?.stopAccessingSecurityScopedResource()
                    _ = url.startAccessingSecurityScopedResource()
                    accessedSaveURL = url
                }
                if (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil {
                    return url
                }
            }
        }
        accessedSaveURL?.stopAccessingSecurityScopedResource()
        accessedSaveURL = nil
        return AppModel.defaultSaveDirectory()
    }

    var saveDirectoryName: String {
        receiver.saveDirectory.value.lastPathComponent
    }

    // MARK: - Настройки

    private func persist() { SettingsStore.save(settings) }

    func updateTheme(_ white: Bool) {
        settings.isWhiteTheme = white
        persist()
    }

    func updateDeviceName(_ name: String?) {
        settings.deviceName = name
        persist()
    }

    func resetSaveDir() {
        settings.customSaveDir = nil
        settings.customSaveBookmark = nil
        persist()
        receiver.saveDirectory.value = resolveSaveDirectory()
    }

    private func setSaveDir(_ url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            toast("Не удалось запомнить папку", seconds: 2)
            return
        }
        settings.customSaveDir = url.path
        settings.customSaveBookmark = bookmark
        persist()
        receiver.saveDirectory.value = resolveSaveDirectory()
    }

    // MARK: - История

    func addHistory(_ item: TransferHistoryItem) {
        settings.history.insert(item, at: 0)
        if settings.history.count > 100 {
            settings.history.removeSubrange(100..<settings.history.count)
        }
        persist()
    }

    func clearHistoryKind(_ direction: String) {
        settings.history.removeAll { $0.direction == direction }
        persist()
    }

    func clearHistory() {
        settings.history.removeAll()
        persist()
    }

    // MARK: - Экраны

    func push(_ screen: Screen) {
        withAnimation(.easeOut(duration: 0.26)) { screens.append(screen) }
    }

    func pop() {
        guard !screens.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.22)) { _ = screens.removeLast() }
    }

    func closeTransferScreen() {
        guard transferScreenOpen else { return }
        withAnimation(.easeOut(duration: 0.22)) { screens.removeAll { $0.id == "transfer" } }
    }

    func openTransferScreen(isSender: Bool) {
        guard !transferScreenOpen else { return }
        push(.transfer(isSender: isSender))
    }

    func openHistory() {
        hideKeyboard()
        push(.history)
    }

    func openDrawer() {
        hideKeyboard()
        menuOpen = false
        withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.32)) { drawerT = 1 }
    }

    func closeDrawer() {
        hideKeyboard()
        withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.28)) { drawerT = 0 }
    }

    // MARK: - UDP-радар

    private func startUdpRadar() {
        cleanupTask?.cancel()
        discovery.stop()
        do {
            try discovery.start { [weak self] data, ip in
                Task { @MainActor in self?.handleBeacon(data, from: ip) }
            }
        } catch {
            // радар не критичен: передача по ручному IP работает и без него
        }
        cleanupTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.removeStalePeers()
            }
        }
    }

    private func removeStalePeers() {
        let now = Date()
        let kept = peers.filter { now.timeIntervalSince(peerSeen[$0.ip] ?? .distantPast) <= 5 }
        if kept.count != peers.count {
            peers = kept
            peerSeen = peerSeen.filter { entry in kept.contains { $0.ip == entry.key } }
        }
    }

    private func handleBeacon(_ data: Data, from senderIp: String) {
        let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard msg.hasPrefix(Config.beaconPrefix) else { return }
        if myIps.contains(senderIp) { return }

        // Формат: FASTDROP_READY|<ОС>|<название>. Старый формат: FASTDROP_READY|<ОС>.
        let body = String(msg.dropFirst(Config.beaconPrefix.count))
        var parts: [String] = []
        for piece in body.split(separator: "|", omittingEmptySubsequences: false) {
            parts.append(String(piece).trimmingCharacters(in: .whitespaces))
        }
        if parts.isEmpty { parts = [""] }
        let os = (parts.first ?? "").isEmpty ? "Device" : parts[0]
        let name: String
        if parts.count > 1, !parts[1].isEmpty {
            name = parts[1]
        } else {
            name = os == "Device" ? "Устройство" : os
        }

        peerSeen[senderIp] = Date()
        if let index = peers.firstIndex(where: { $0.ip == senderIp }) {
            // Ничего не изменилось — экран не перерисовываем, время хранится отдельно.
            if peers[index].name != name || peers[index].os != os {
                peers[index] = DiscoveredPeer(ip: senderIp, name: name, os: os, lastSeen: Date())
            }
            return
        }

        peers.append(DiscoveredPeer(ip: senderIp, name: name, os: os, lastSeen: Date()))
        // Первое найденное устройство подставляем в поле IP, если оно не менялось.
        let cur = ipText.trimmingCharacters(in: .whitespaces)
        if cur.isEmpty || cur == Config.defaultIP || cur == "192.168.1." {
            ipText = senderIp
        }
    }

    private func startBroadcastingPresence() {
        beaconTask?.cancel()
        beaconTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sendBeacon()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func stopBroadcastingPresence() {
        beaconTask?.cancel()
        beaconTask = nil
    }

    private func sendBeacon() {
        guard isListening else { return }
        let safeName = myName.replacingOccurrences(of: "|", with: " ")
        let payload = Data("\(Config.beaconPrefix)\(myOs)|\(safeName)".utf8)
        discovery.send(payload, to: "255.255.255.255")
        for ip in myIps {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                discovery.send(payload, to: "\(parts[0]).\(parts[1]).\(parts[2]).255")
            }
        }
    }

    // MARK: - Приём

    func toggleReceive() {
        hideKeyboard()
        if busy { return }
        if isListening {
            stopReceiving()
            toast("Приём выключен")
        } else {
            receiveEnabled = true
            startReceiving()
        }
    }

    private func stopReceiving() {
        receiveEnabled = false
        stopBroadcastingPresence()
        receiver.stop()
        isListening = false
        listenError = nil
    }

    func startReceiving(quiet: Bool = false) {
        if isListening { return }
        refreshLocalIps()
        receiver.saveDirectory.value = resolveSaveDirectory()
        do {
            try receiver.start()
        } catch {
            isListening = false
            listenError = error.localizedDescription
            if !quiet { toast("Не удалось включить приём: \(error.localizedDescription)", seconds: 4) }
        }
    }

    private func handleReceive(_ event: ReceiveEvent) {
        switch event {
        case .listening(let ok, let message):
            isListening = ok
            listenError = ok ? nil : message
            if ok { startBroadcastingPresence() } else { stopBroadcastingPresence() }

        case .started(let rel, let total, _):
            rxEndTask?.cancel()
            rxTextTask?.cancel()
            hideCardTask?.cancel()
            if !rxSeriesActive {
                // Новая серия: статистика и список принятого начинаются заново.
                resetStats()
                rxFiles = []
                rxSeriesActive = true
                transferCompleted = false
            }
            rxFiles.append(RxFile(id: UUID().uuidString, name: rel, bytes: total, received: 0, path: nil, done: false))
            cancelRequested = false
            isReceivingNow = true
            showStatusCard = true
            currentFileName = rel
            currentFileIndex = 0
            totalFilesCount = 0
            totalBytes = total
            transferredBytes = 0
            progress = 0
            speedMBps = 0
            etaText = "--:--"
            status = "Приём: \(rel)"
            openTransferScreen(isSender: false)

        case .progress(let received, let total, let bytes, let ms):
            let sec = ms > 0 ? Double(ms) / 1000.0 : 0.001
            let speed = (Double(bytes) / 1_048_576.0) / sec
            stats.record(bytes: bytes, elapsedMs: ms)
            transferredBytes = received
            progress = total > 0 ? min(max(Double(received) / Double(total), 0), 1) : 0
            speedMBps = speed
            etaText = Fmt.eta(remaining: total - received, speedMBps: speed)
            if let i = rxFiles.indices.last { rxFiles[i].received = received }

        case .finished(let rel, let fullPath, let size, let from):
            addHistory(TransferHistoryItem(
                fileName: rel, sizeBytes: size, direction: Direction.received,
                savedPath: fullPath, timestamp: Date()
            ))
            isReceivingNow = false
            progress = 1
            speedMBps = 0
            etaText = "00:00"
            transferredBytes = size
            lastSavedPath = fullPath
            lastSavedFolder = (fullPath as NSString).deletingLastPathComponent
            if let i = rxFiles.lastIndex(where: { !$0.done }) {
                rxFiles[i].done = true
                rxFiles[i].received = size
                rxFiles[i].bytes = size
                rxFiles[i].path = fullPath
            }
            status = "Принято файлов: \(rxFiles.count)"
            scheduleRxEnd(rel: rel, fullPath: fullPath, size: size, from: from)

        case .cancelled:
            isReceivingNow = false
            rxSeriesActive = false
            rxEndTask?.cancel()
            rxTextTask?.cancel()
            rxFiles = []
            status = "Приём отменён"
            speedMBps = 0
            scheduleHideStatusCard()

        case .failed(let message):
            isReceivingNow = false
            rxSeriesActive = false
            rxEndTask?.cancel()
            rxTextTask?.cancel()
            speedMBps = 0
            status = message
            scheduleHideStatusCard()
        }
    }

    /// Серия считается законченной, если 3 секунды не приходит новых файлов.
    /// Одиночное текстовое сообщение открываем почти сразу, как и раньше.
    private func scheduleRxEnd(rel: String, fullPath: String, size: Int, from: String) {
        rxEndTask?.cancel()
        rxTextTask?.cancel()
        if rxFiles.count == 1 {
            rxTextTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard let self, !Task.isCancelled, !self.isReceivingNow, self.rxFiles.count == 1 else { return }
                self.openIncomingText(rel: rel, fullPath: fullPath, size: size, from: from)
            }
        }
        rxEndTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, !self.isReceivingNow else { return }
            self.finishRxSeries()
        }
    }

    private func finishRxSeries() {
        rxSeriesActive = false
        transferCompleted = true
        status = rxFiles.count == 1 ? "Файл принят" : "Принято файлов: \(rxFiles.count)"
        toast("Сохранено в папку \(saveDirectoryName)", seconds: 2)
        scheduleHideStatusCard()
    }

    private func openIncomingText(rel: String, fullPath: String, size: Int, from: String) {
        guard rel.lowercased().hasSuffix(".txt"), size <= 1024 * 1024 else { return }
        guard let data = FileManager.default.contents(atPath: fullPath), !data.isEmpty else { return }
        let text = String(decoding: data, as: UTF8.self)
        closeTransferScreen()
        push(.incomingText(IncomingMessage(
            senderName: peers.first(where: { $0.ip == from })?.name ?? "Устройство",
            deviceLabel: from,
            text: text
        )))
    }

    // MARK: - Статус

    private func resetStats() { stats = SpeedStats() }

    func scheduleHideStatusCard() {
        hideCardTask?.cancel()
        hideCardTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if !self.busy { self.showStatusCard = false }
        }
    }

    func dismissStatusCard() {
        hideCardTask?.cancel()
        showStatusCard = false
    }

    func statsLine() -> String {
        "МБ/с: средняя \(Fmt.speed(stats.avg)) · макс \(Fmt.speed(stats.maxOrNil)) · мин \(Fmt.speed(stats.minValue))"
    }

    func cancelTransfer() {
        let wasReceiving = isReceivingNow || rxSeriesActive
        cancelRequested = true
        cancelFlag.value = true
        sendConnection.value?.cancel()
        receiver.cancelActive()
        if wasReceiving {
            // Отправитель обычно сразу шлёт следующий файл — 10 секунд не принимаем.
            receiver.rejectIncoming(for: 10)
            rxEndTask?.cancel()
            rxTextTask?.cancel()
            rxSeriesActive = false
            rxFiles = []
        }
        isTransferring = false
        isReceivingNow = false
        speedMBps = 0
        status = "Передача отменена"
        scheduleHideStatusCard()
        closeTransferScreen()
    }

    // MARK: - Очередь

    func addToQueue(_ items: [OutgoingItem]) {
        guard !items.isEmpty else { return }
        queue.append(contentsOf: items)
        status = "В списке: \(queue.count)"
        if Config.sendImmediately { startSendingQueue() }
    }

    func removeQueued(at index: Int) {
        guard !busy, queue.indices.contains(index) else { return }
        queue.remove(at: index)
        status = queue.isEmpty ? "Список очищен" : "В списке: \(queue.count)"
    }

    func clearQueue() {
        guard !busy else { return }
        queue.removeAll()
        status = "Готово · v\(Config.appVersion)"
    }

    func openSendMenu() {
        hideKeyboard()
        if busy { return }
        menuOpen = true
    }

    func menuAction(_ action: () -> Void) {
        menuOpen = false
        action()
    }

    private func textItem(_ text: String, label: String) -> OutgoingItem {
        let bytes = Data(text.utf8)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let oneLine = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let preview = oneLine.count > 40 ? "\(oneLine.prefix(40))…" : oneLine
        return OutgoingItem(relativeName: "\(stamp)_\(label)", title: "Текст: \(preview)", sizeBytes: bytes.count, rawBytes: bytes)
    }

    func enqueueClipboard() {
        let text = UIPasteboard.general.string ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            toast("Буфер обмена пуст")
            return
        }
        addToQueue([textItem(text, label: "clipboard.txt")])
    }

    func openComposer() {
        composerText = ""
        showComposer = true
    }

    func submitComposer() {
        let text = composerText
        showComposer = false
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addToQueue([textItem(text, label: "message.txt")])
        }
    }

    func openImporter(_ mode: ImporterMode) {
        hideKeyboard()
        importerMode = mode
        showImporter = true
    }

    func handleImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, !urls.isEmpty else { return }
        switch importerMode {
        case .files:
            var items: [OutgoingItem] = []
            for url in urls {
                let started = url.startAccessingSecurityScopedResource()
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if started { url.stopAccessingSecurityScopedResource() }
                items.append(OutgoingItem(relativeName: url.lastPathComponent, sizeBytes: size, fileURL: url, scopeRoot: url))
            }
            addToQueue(items)
        case .folder:
            guard let dir = urls.first else { return }
            let items = FileCollector.collectFolder(dir)
            if items.isEmpty {
                toast("Выбранная папка пуста")
            } else {
                addToQueue(items)
            }
        case .saveDir:
            if let dir = urls.first { setSaveDir(dir) }
        }
    }

    // MARK: - Перетаскивание файлов

    func handleDrop(_ providers: [NSItemProvider]) {
        DropImporter.importProviders(providers) { [weak self] paths in
            Task { @MainActor in self?.onDroppedPaths(paths) }
        }
    }

    private func onDroppedPaths(_ paths: [String]) {
        if busy {
            toast("Идёт передача, подождите", seconds: 2)
            return
        }
        menuOpen = false
        let items = FileCollector.items(fromPaths: paths)
        if items.isEmpty {
            toast("Не удалось добавить файлы", seconds: 2)
            return
        }
        addToQueue(items)
        toast("Добавлено: \(items.count)", seconds: 2)
    }

    // MARK: - Отправка

    func startSendingQueue() {
        hideKeyboard()
        if busy { return }
        if queue.isEmpty {
            openSendMenu()
            return
        }
        let host = ipText.trimmingCharacters(in: .whitespaces)
        if host.isEmpty {
            toast("Укажите IP получателя", seconds: 2)
            return
        }
        let items = queue
        Task { await sendItemsQueue(host: host, items: items) }
    }

    private func sendItemsQueue(host: String, items: [OutgoingItem]) async {
        if busy { return }
        cancelRequested = false
        cancelFlag.value = false
        resetStats()
        hideCardTask?.cancel()

        menuOpen = false
        showStatusCard = true
        isTransferring = true
        transferCompleted = false
        totalFilesCount = items.count
        currentFileIndex = 0
        currentFileName = ""
        progress = 0
        speedMBps = 0
        transferredBytes = 0
        totalBytes = 0
        etaText = "--:--"
        status = "Подключение..."
        openTransferScreen(isSender: true)

        var sent: [UUID] = []
        do {
            for (i, item) in items.enumerated() {
                if cancelRequested { break }
                currentFileIndex = i + 1
                try await sendSingle(host: host, item: item)
                sent.append(item.id)
            }
            queue.removeAll { sent.contains($0.id) }
            if cancelRequested {
                status = "Передача отменена"
            } else {
                progress = 1
                speedMBps = 0
                etaText = "00:00"
                transferCompleted = true
                status = sent.count == 1 ? "Отправлено" : "Отправлено элементов: \(sent.count)"
            }
        } catch {
            queue.removeAll { sent.contains($0.id) }
            speedMBps = 0
            status = cancelRequested ? "Передача отменена" : "Ошибка отправки: \(error.localizedDescription)"
        }

        sendConnection.value = nil
        isTransferring = false
        scheduleHideStatusCard()
    }

    private func sendSingle(host: String, item: OutgoingItem) async throws {
        currentFileName = item.displayName
        totalBytes = item.sizeBytes
        transferredBytes = 0
        progress = 0
        speedMBps = 0
        etaText = "--:--"
        status = "Отправка (\(currentFileIndex)/\(totalFilesCount))"

        let flag = cancelFlag
        let holder = sendConnection
        try await SenderService.send(
            item: item,
            host: host,
            isCancelled: { flag.value },
            registerConnection: { conn in holder.value = conn },
            progress: { [weak self] p in self?.applySendProgress(p) }
        )

        addHistory(TransferHistoryItem(
            fileName: item.relativeName, sizeBytes: item.sizeBytes, direction: Direction.sent,
            savedPath: host, timestamp: Date()
        ))
    }

    private func applySendProgress(_ p: SendProgress) {
        transferredBytes = p.sent
        progress = p.total > 0 ? min(max(Double(p.sent) / Double(p.total), 0), 1) : 0
        if p.elapsedMs > 0 || p.bytes > 0 {
            let sec = p.elapsedMs > 0 ? Double(p.elapsedMs) / 1000.0 : 0.001
            let speed = (Double(p.bytes) / 1_048_576.0) / sec
            stats.record(bytes: p.bytes, elapsedMs: p.elapsedMs)
            speedMBps = speed
            etaText = Fmt.eta(remaining: p.total - p.sent, speedMBps: speed)
        } else {
            etaText = "00:00"
        }
    }

    // MARK: - Открытие файлов

    func openReceivedFile(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            toast("Не удалось открыть файл", seconds: 3)
            return
        }
        previewURL = URL(fileURLWithPath: path)
    }

    /// Открывает «Файлы» в папке, куда сохранён конкретный файл.
    func openFolder(ofPath path: String) {
        lastSavedFolder = (path as NSString).deletingLastPathComponent
        openReceivedFolder()
    }

    func openReceivedFolder() {
        guard let folder = lastSavedFolder, !folder.isEmpty else { return }
        let encoded = folder.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? folder
        guard let url = URL(string: "shareddocuments://\(encoded)") else {
            toast("Файлы лежат в: \(folder)", seconds: 4)
            return
        }
        Task {
            // Открывает приложение «Файлы» сразу в нужной папке.
            let ok = await UIApplication.shared.open(url)
            if !ok { toast("Файлы лежат в: \(folder)", seconds: 4) }
        }
    }

    // MARK: - Копирование IP

    func copyIp(_ ip: String) {
        UIPasteboard.general.string = ip
        toast("Скопировано: \(ip)")
    }
}
