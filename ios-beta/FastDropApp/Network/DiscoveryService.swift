import Foundation
import Darwin

/// UDP-радар: слушает FASTDROP_READY|<ОС>|<имя> и рассылает свой маяк.
/// Работает на BSD-сокетах: так проще включить SO_BROADCAST и SO_REUSEPORT, как в Dart-версии.
final class DiscoveryService: @unchecked Sendable {
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "fastdrop.discovery")
    private var handler: (@Sendable (Data, String) -> Void)?

    func start(handler: @escaping @Sendable (Data, String) -> Void) throws {
        stop()
        self.handler = handler

        let sock = socket(AF_INET, SOCK_DGRAM, 0)
        guard sock >= 0 else { throw FDError.message("Не удалось создать UDP-сокет") }

        var yes: Int32 = 1
        let len = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, len)
        setsockopt(sock, SOL_SOCKET, SO_REUSEPORT, &yes, len)
        setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &yes, len)

        var addr = DiscoveryService.makeAddress("0.0.0.0", port: Config.discoveryPort)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                bind(sock, sp, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(sock)
            throw FDError.message("Порт \(Config.discoveryPort) занят")
        }

        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        let src = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        src.setEventHandler { [weak self] in self?.drain(sock) }
        src.setCancelHandler { close(sock) }
        src.resume()

        fd = sock
        source = src
    }

    func stop() {
        source?.cancel()
        source = nil
        fd = -1
    }

    func send(_ payload: Data, to ip: String) {
        let sock = fd
        guard sock >= 0 else { return }
        var addr = DiscoveryService.makeAddress(ip, port: Config.discoveryPort)
        payload.withUnsafeBytes { raw in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                    _ = sendto(sock, raw.baseAddress, raw.count, 0, sp, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private func drain(_ sock: Int32) {
        var buffer = [UInt8](repeating: 0, count: 2048)
        while true {
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                withUnsafeMutablePointer(to: &from) { fp -> Int in
                    fp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                        recvfrom(sock, raw.baseAddress, raw.count, 0, sp, &fromLen)
                    }
                }
            }
            if n <= 0 { break }

            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var sin = from.sin_addr
            inet_ntop(AF_INET, &sin, &ipBuf, socklen_t(INET_ADDRSTRLEN))
            handler?(Data(buffer[0..<n]), String(cString: ipBuf))
        }
    }

    private static func makeAddress(_ ip: String, port: UInt16) -> sockaddr_in {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        inet_pton(AF_INET, ip, &a.sin_addr)
        return a
    }
}
