import Foundation
import Network

enum ReceiveEvent: Sendable {
    case listening(Bool, String?)
    case started(relPath: String, total: Int, from: String)
    case progress(received: Int, total: Int, bytes: Int, elapsedMs: Int)
    case finished(relPath: String, fullPath: String, size: Int, from: String)
    case cancelled
    case failed(String)
}

/// TCP-приёмник. Протокол (совместим с Flutter, Linux и Windows 7):
///   отправитель → "<путь>|<размер>\n"
///   получатель  → "0\n"   (с какого байта продолжать; всегда 0)
///   отправитель → байты файла, затем закрывает соединение.
final class ReceiverService: @unchecked Sendable {
    let events: AsyncStream<ReceiveEvent>
    private let continuation: AsyncStream<ReceiveEvent>.Continuation

    let saveDirectory: Locked<URL>
    private let cancelled = Locked(false)
    private let activeConnection = Locked<NWConnection?>(nil)
    private let rejectUntil = Locked<Date>(Date.distantPast)
    private let generation = Locked<Int>(0)
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "fastdrop.receiver")

    init(saveDirectory: URL) {
        let (stream, cont) = AsyncStream<ReceiveEvent>.makeStream()
        events = stream
        continuation = cont
        self.saveDirectory = Locked(saveDirectory)
    }

    // MARK: Listener

    func start() throws {
        stop()
        guard let port = NWEndpoint.Port(rawValue: Config.transferPort) else { return }
        let l = try NWListener(using: NWConnection.tcpParameters(), on: port)
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.continuation.yield(.listening(true, nil))
            case .failed(let error):
                self?.continuation.yield(.listening(false, error.localizedDescription))
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            guard let self else { conn.cancel(); return }
            // После ручной отмены отправитель обычно шлёт следующий файл — не принимаем его.
            if Date() < self.rejectUntil.value {
                conn.cancel()
                return
            }
            Task.detached(priority: .userInitiated) { await self.handle(conn) }
        }
        l.start(queue: queue)
        listener = l
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
    }

    func rejectIncoming(for seconds: TimeInterval) {
        rejectUntil.value = Date().addingTimeInterval(seconds)
    }

    func cancelActive() {
        cancelled.value = true
        activeConnection.value?.cancel()
    }

    // MARK: Приём одного файла

    /// Файл пишется во временный «.fdpart». Если соединение оборвалось (экран заблокирован,
    /// пропал Wi-Fi), частичный файл остаётся: при повторной отправке приём продолжится с места обрыва.
    private func handle(_ conn: NWConnection) async {
        let remoteIP = ReceiverService.ip(of: conn.endpoint)

        // Новое соединение вытесняет старое: после обрыва отправитель подключается заново и докачивает.
        let myGen = generation.withLock { g -> Int in
            g += 1
            return g
        }
        activeConnection.value?.cancel()
        cancelled.value = false
        activeConnection.value = conn
        conn.start(queue: queue)

        let saveDir = saveDirectory.value
        let fm = FileManager.default

        var headerBuffer = Data()
        var headerParsed = false
        var reportable = false
        var relPath = "received_file"
        var total = 0
        var received = 0
        var interval = 0
        var lastUpdate = Date()
        var fileHandle: FileHandle?
        var partURL: URL?
        var finalURL: URL?

        func superseded() -> Bool {
            return generation.value != myGen
        }

        do {
            receiveLoop: while true {
                if cancelled.value || superseded() { break }
                let (chunk, complete) = try await conn.receiveChunk(maxLength: 1 << 20)
                var payload = chunk ?? Data()

                if !headerParsed {
                    headerBuffer.append(payload)
                    guard let nl = headerBuffer.firstIndex(of: 10) else {
                        if headerBuffer.count > 16384 { throw FDError.message("Некорректный заголовок") }
                        if complete { break receiveLoop }
                        continue
                    }

                    let line = String(decoding: headerBuffer[headerBuffer.startIndex..<nl], as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let sep = line.lastIndex(of: "|"), sep > line.startIndex else {
                        throw FDError.message("Некорректный заголовок")
                    }
                    relPath = Fmt.sanitizeRelativePath(String(line[line.startIndex..<sep]))
                    total = Int(line[line.index(after: sep)...].trimmingCharacters(in: .whitespaces)) ?? 0
                    reportable = true

                    let target = saveDir.appendingPathComponent(relPath)
                    let folder = target.deletingLastPathComponent()
                    let partFile = folder.appendingPathComponent("\(target.lastPathComponent).\(total).fdpart")
                    try fm.createDirectory(at: folder, withIntermediateDirectories: true)

                    // Докачка: подходит только свежий (до суток) частичный файл с тем же именем и размером.
                    var existing = 0
                    if let attrs = try? fm.attributesOfItem(atPath: partFile.path) {
                        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                        let modified = (attrs[.modificationDate] as? Date) ?? Date.distantPast
                        if size > 0 && size < total && Date().timeIntervalSince(modified) < 86_400 {
                            existing = size
                        } else {
                            try? fm.removeItem(at: partFile)
                        }
                    }

                    // Хватит ли места на диске (оставляем 50 МБ запаса).
                    let needed = total - existing
                    if let free = ReceiverService.freeSpace(at: saveDir), needed > free - 50 * 1024 * 1024 {
                        throw FDError.message("Недостаточно места: нужно \(Fmt.size(needed)), свободно \(Fmt.size(max(free, 0)))")
                    }

                    if existing == 0 { fm.createFile(atPath: partFile.path, contents: nil) }
                    let writer = try FileHandle(forWritingTo: partFile)
                    if existing > 0 { try writer.seekToEnd() }
                    fileHandle = writer
                    partURL = partFile
                    finalURL = target

                    // Отвечаем, с какого байта продолжать (0 — с начала).
                    try await conn.sendChunk(Data("\(existing)\n".utf8))

                    headerParsed = true
                    received = existing
                    payload = headerBuffer.subdata(in: headerBuffer.index(after: nl)..<headerBuffer.endIndex)
                    headerBuffer = Data()
                    lastUpdate = Date()
                    continuation.yield(.started(relPath: relPath, total: total, from: remoteIP))
                    if existing > 0 {
                        continuation.yield(.progress(received: existing, total: total, bytes: 0, elapsedMs: 0))
                    }
                }

                if !payload.isEmpty {
                    if cancelled.value || superseded() { break }
                    try fileHandle?.write(contentsOf: payload)
                    received += payload.count
                    interval += payload.count

                    let now = Date()
                    let elapsedMs = Int(now.timeIntervalSince(lastUpdate) * 1000)
                    let done = total > 0 && received >= total
                    if elapsedMs >= 200 || done {
                        continuation.yield(.progress(received: received, total: total, bytes: interval, elapsedMs: elapsedMs))
                        interval = 0
                        lastUpdate = now
                    }
                    if done { break receiveLoop }
                }

                if complete { break receiveLoop }
            }

            try fileHandle?.close()
            fileHandle = nil

            if superseded() {
                // Вытеснено новым соединением: частичный файл остаётся для докачки.
            } else if cancelled.value {
                if let partFile = partURL { try? fm.removeItem(at: partFile) }
                if headerParsed { continuation.yield(.cancelled) }
            } else if headerParsed {
                if total > 0 && received < total {
                    throw FDError.message("Соединение прервано (\(Fmt.size(received)) из \(Fmt.size(total))). Отправьте файл ещё раз — приём продолжится.")
                }
                guard let partFile = partURL, let target = finalURL else {
                    throw FDError.message("Не удалось сохранить файл")
                }
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.moveItem(at: partFile, to: target)
                continuation.yield(.finished(
                    relPath: relPath,
                    fullPath: target.path,
                    size: received > 0 ? received : total,
                    from: remoteIP
                ))
            }
        } catch {
            try? fileHandle?.close()
            fileHandle = nil
            if superseded() {
                // тихо: идёт новое соединение
            } else if cancelled.value {
                if let partFile = partURL { try? fm.removeItem(at: partFile) }
                if reportable { continuation.yield(.cancelled) }
            } else if reportable {
                continuation.yield(.failed("Ошибка приёма: \(error.localizedDescription)"))
            }
        }

        if generation.value == myGen { activeConnection.value = nil }
        conn.cancel()
    }

    private static func freeSpace(at url: URL) -> Int? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return Int(capacity)
    }

    private static func ip(of endpoint: NWEndpoint) -> String {
        guard case let .hostPort(host, _) = endpoint else { return "" }
        var text: String
        switch host {
        case .ipv4(let a): text = a.debugDescription
        case .ipv6(let a): text = a.debugDescription
        case .name(let n, _): text = n
        @unknown default: text = ""
        }
        if let pct = text.firstIndex(of: "%") { text = String(text[text.startIndex..<pct]) }
        if text.lowercased().hasPrefix("::ffff:") { text = String(text.dropFirst(7)) }
        return text
    }
}
