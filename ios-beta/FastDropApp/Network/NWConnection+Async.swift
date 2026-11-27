import Foundation
import Network

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func run(_ block: () -> Void) {
        lock.lock()
        let go = !fired
        fired = true
        lock.unlock()
        if go { block() }
    }
}

extension NWConnection {
    /// Ждём состояния .ready, но не дольше `timeout` секунд.
    func waitUntilReady(timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once()
            self.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { cont.resume() }
                case .failed(let error):
                    once.run { cont.resume(throwing: error) }
                case .cancelled:
                    once.run { cont.resume(throwing: FDError.message("Подключение отменено")) }
                default:
                    break
                }
            }
            self.start(queue: DispatchQueue.global(qos: .userInitiated))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                once.run { cont.resume(throwing: FDError.message("Не удалось подключиться к получателю")) }
                self?.cancel()
            }
        }
    }

    func receiveChunk(maxLength: Int) async throws -> (data: Data?, isComplete: Bool) {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(data: Data?, isComplete: Bool), Error>) in
            self.receive(minimumIncompleteLength: 1, maximumLength: maxLength) { data, _, isComplete, error in
                if let error {
                    cont.resume(throwing: error)
                } else {
                    cont.resume(returning: (data, isComplete))
                }
            }
        }
    }

    /// Отправляет данные. `final: true` закрывает свою сторону (FIN), как shutdown(SHUT_WR).
    func sendChunk(_ data: Data?, final: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.send(
                content: data,
                contentContext: final ? .finalMessage : .defaultMessage,
                isComplete: final,
                completion: .contentProcessed { error in
                    if let error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume()
                    }
                }
            )
        }
    }

    static func tcpParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        return params
    }
}
