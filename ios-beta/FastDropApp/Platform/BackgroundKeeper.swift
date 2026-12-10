import UIKit
import AVFoundation

/// Не даёт iOS усыпить приложение, пока идёт передача большого файла:
/// фоновая задача + тихое аудио. Работает только во время передачи.
@MainActor
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    private var taskID: UIBackgroundTaskIdentifier = .invalid
    private var player: AVAudioPlayer?
    private var active = false

    func setActive(_ on: Bool) {
        if on == active { return }
        active = on
        if on {
            begin()
        } else {
            end()
        }
    }

    private func begin() {
        taskID = UIApplication.shared.beginBackgroundTask(withName: "FastDropTransfer") { [weak self] in
            Task { @MainActor in self?.endTask() }
        }
        startSilentAudio()
    }

    private func end() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        endTask()
    }

    private func endTask() {
        if taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
            taskID = .invalid
        }
    }

    private func startSilentAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: BackgroundKeeper.silentWav())
            p.numberOfLoops = -1
            p.prepareToPlay()
            p.play()
            player = p
        } catch {
            player = nil
        }
    }

    /// Секунда тишины (WAV, 8 кГц, 16 бит, моно).
    private static func silentWav() -> Data {
        let sampleRate: UInt32 = 8000
        let dataSize: UInt32 = sampleRate * 2
        var data = Data()

        func put32(_ value: UInt32) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 4))
        }
        func put16(_ value: UInt16) {
            var v = value.littleEndian
            data.append(Data(bytes: &v, count: 2))
        }

        data.append(contentsOf: Array("RIFF".utf8))
        put32(36 + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        put32(16)
        put16(1)
        put16(1)
        put32(sampleRate)
        put32(sampleRate * 2)
        put16(2)
        put16(16)
        data.append(contentsOf: Array("data".utf8))
        put32(dataSize)
        data.append(Data(count: Int(dataSize)))
        return data
    }
}
