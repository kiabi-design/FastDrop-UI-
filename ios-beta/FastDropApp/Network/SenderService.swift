import Foundation
import Network

struct SendProgress: Sendable {
    let sent: Int
    let total: Int
    let bytes: Int
    let elapsedMs: Int
}

enum SenderService {
    /// Отправляет один элемент очереди. Бросает ошибку при обрыве или отмене.
    static func send(
        item: OutgoingItem,
        host: String,
        isCancelled: @escaping @Sendable () -> Bool,
        registerConnection: @escaping @Sendable (NWConnection?) -> Void,
        progress: @escaping @MainActor @Sendable (SendProgress) -> Void
    ) async throws {
        guard let port = NWEndpoint.Port(rawValue: Config.transferPort) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWConnection.tcpParameters())
        registerConnection(conn)
        defer {
            registerConnection(nil)
            conn.cancel()
        }

        try await conn.waitUntilReady(timeout: 6)

        // Заголовок и ответ получателя (с какого байта продолжать).
        try await conn.sendChunk(Data("\(item.relativeName)|\(item.sizeBytes)\n".utf8))
        let offset = try await readOffset(conn, size: item.sizeBytes)

        var sent = offset
        var interval = 0
        var last = Date()

        // Получатель сохранил часть файла — продолжаем с места обрыва.
        if offset > 0 && item.rawBytes == nil {
            await progress(SendProgress(sent: offset, total: item.sizeBytes, bytes: 0, elapsedMs: 0))
        }

        if let raw = item.rawBytes {
            if sent < raw.count {
                try await conn.sendChunk(raw.subdata(in: sent..<raw.count))
            }
            sent = raw.count
            await progress(SendProgress(sent: sent, total: item.sizeBytes, bytes: 0, elapsedMs: 0))
        } else if let url = item.fileURL {
            let scoped = item.scopeRoot?.startAccessingSecurityScopedResource() ?? false
            defer { if scoped { item.scopeRoot?.stopAccessingSecurityScopedResource() } }

            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            try file.seek(toOffset: UInt64(sent))

            while sent < item.sizeBytes {
                if isCancelled() { throw FDError.message("Отменено") }
                let toRead = min(Config.chunkSize, item.sizeBytes - sent)
                guard let chunk = try file.read(upToCount: toRead), !chunk.isEmpty else { break }

                try await conn.sendChunk(chunk)
                sent += chunk.count
                interval += chunk.count

                let now = Date()
                let elapsedMs = Int(now.timeIntervalSince(last) * 1000)
                if elapsedMs >= 200 || sent >= item.sizeBytes {
                    await progress(SendProgress(sent: sent, total: item.sizeBytes, bytes: interval, elapsedMs: elapsedMs))
                    interval = 0
                    last = now
                }
            }
            if sent < item.sizeBytes { throw FDError.message("Файл изменился во время отправки") }
        }

        // Закрываем свою сторону и ждём, пока получатель дочитает и закроет соединение.
        try await conn.sendChunk(nil, final: true)
        let watchdog = DispatchWorkItem { conn.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: watchdog)
        while true {
            do {
                let (_, complete) = try await conn.receiveChunk(maxLength: 1024)
                if complete { break }
            } catch {
                break
            }
        }
        watchdog.cancel()
    }

    private static func readOffset(_ conn: NWConnection, size: Int) async throws -> Int {
        let watchdog = DispatchWorkItem { conn.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: watchdog)
        defer { watchdog.cancel() }

        var buffer = Data()
        while !buffer.contains(10) {
            let (chunk, complete) = try await conn.receiveChunk(maxLength: 64)
            if let chunk { buffer.append(chunk) }
            if complete && !buffer.contains(10) { throw FDError.message("Получатель закрыл соединение") }
        }
        let line = String(decoding: buffer.prefix(while: { $0 != 10 }), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return max(0, min(Int(line) ?? 0, size))
    }
}
