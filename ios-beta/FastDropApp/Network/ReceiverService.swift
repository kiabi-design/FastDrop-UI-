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

    private func handle(_ conn: NWConnection) async {
        let remoteIP = ReceiverService.ip(of: conn.endpoint)
        cancelled.value = false
        activeConnection.value = conn
        conn.start(queue: queue)

        let saveDir = saveDirectory.value
        let fm = FileManager.default

        var headerBuffer = Data()
        var headerParsed = false
        var relPath = "received_file"
        var total = 0
        var received = 0
        var interval = 0
        var lastUpdate = Date()
        var fileHandle: FileHandle?
        var outURL: URL?

        func dropPartial() {
            try? fileHandle?.close()
            fileHandle = nil
            if let url = outURL { try? fm.removeItem(at: url) }
        }

        do {
            receiveLoop: while true {
                if cancelled.value { break }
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

                    let url = saveDir.appendingPathComponent(relPath)
                    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    // Всегда пишем с нуля, чтобы повторная отправка того же имени не ломалась.
                    fm.createFile(atPath: url.path, contents: nil)
                    fileHandle = try FileHandle(forWritingTo: url)
                    outURL = url

                    try await conn.sendChunk(Data("0\n".utf8))

                    headerParsed = true
                    payload = headerBuffer.subdata(in: headerBuffer.index(after: nl)..<headerBuffer.endIndex)
                    headerBuffer = Data()
                    lastUpdate = Date()
                    continuation.yield(.started(relPath: relPath, total: total, from: remoteIP))
                }

                if !payload.isEmpty {
                    if cancelled.value { break }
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

            if cancelled.value {
                if let url = outURL { try? fm.removeItem(at: url) }
                if headerParsed { continuation.yield(.cancelled) }
            } else if headerParsed {
                if total > 0 && received < total {
                    throw FDError.message("Соединение прервано (\(received) из \(total) байт)")
                }
                continuation.yield(.finished(
                    relPath: relPath,
                    fullPath: outURL?.path ?? saveDir.appendingPathComponent(relPath).path,
                    size: received > 0 ? received : total,
                    from: remoteIP
                ))
            }
        } catch {
            dropPartial()
            if headerParsed {
                if cancelled.value {
                    continuation.yield(.cancelled)
                } else {
                    continuation.yield(.failed("Ошибка приёма: \(error.localizedDescription)"))
                }
            }
        }

        activeConnection.value = nil
        conn.cancel()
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
