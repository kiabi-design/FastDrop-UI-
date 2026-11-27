import Foundation

struct TransferHistoryItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var fileName: String
    var sizeBytes: Int
    var direction: String
    var savedPath: String
    var timestamp: Date

    private enum CodingKeys: String, CodingKey {
        case fileName, sizeBytes, direction, savedPath, timestamp
    }
}

struct DiscoveredPeer: Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    var name: String
    var os: String
    var lastSeen: Date
}

struct OutgoingItem: Identifiable {
    let id = UUID()
    let relativeName: String
    var title: String? = nil
    let sizeBytes: Int
    var fileURL: URL? = nil
    var rawBytes: Data? = nil
    /// Корневой URL с security-scope (выбранный файл или папка).
    var scopeRoot: URL? = nil

    var isText: Bool { rawBytes != nil }
    var displayName: String { title ?? relativeName }
}

struct IncomingMessage: Equatable {
    let senderName: String
    let deviceLabel: String
    let text: String
}

struct AppSettings: Codable {
    var isWhiteTheme = false
    var customSaveDir: String? = nil
    var customSaveBookmark: Data? = nil
    var deviceName: String? = nil
    var history: [TransferHistoryItem] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case isWhiteTheme, customSaveDir, customSaveBookmark, deviceName, history
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isWhiteTheme = try c.decodeIfPresent(Bool.self, forKey: .isWhiteTheme) ?? false
        customSaveDir = try c.decodeIfPresent(String.self, forKey: .customSaveDir)
        customSaveBookmark = try c.decodeIfPresent(Data.self, forKey: .customSaveBookmark)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        history = try c.decodeIfPresent([TransferHistoryItem].self, forKey: .history) ?? []
    }
}

/// Статистика скорости текущей передачи (МБ/с).
struct SpeedStats: Equatable {
    var bytes = 0
    var seconds = 0.0
    var maxValue = 0.0
    var minValue: Double? = nil

    mutating func record(bytes b: Int, elapsedMs: Int) {
        guard elapsedMs > 0 else { return }
        bytes += b
        seconds += Double(elapsedMs) / 1000.0
        if elapsedMs >= 150 {
            let sp = (Double(b) / 1_048_576.0) / (Double(elapsedMs) / 1000.0)
            if sp > maxValue { maxValue = sp }
            if let m = minValue {
                if sp < m { minValue = sp }
            } else {
                minValue = sp
            }
        }
    }

    var avg: Double? { seconds > 0 ? (Double(bytes) / 1_048_576.0) / seconds : nil }
    var maxOrNil: Double? { maxValue > 0 ? maxValue : nil }
}

enum Screen: Identifiable, Equatable {
    case transfer(isSender: Bool)
    case history
    case incomingText(IncomingMessage)

    var id: String {
        switch self {
        case .transfer: return "transfer"
        case .history: return "history"
        case .incomingText: return "incoming"
        }
    }
}

enum ImporterMode { case files, folder, saveDir }

enum ReceiveState { case waiting, receiving, sending, off, error }
