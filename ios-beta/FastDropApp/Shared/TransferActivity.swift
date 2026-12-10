import ActivityKit
import Foundation

/// Данные Live Activity (Dynamic Island и экран блокировки).
/// Файл входит и в приложение, и в расширение FastDropWidgets.
struct TransferActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var progress: Double
        var speed: Double
        var doneBytes: Int
        var totalBytes: Int
        var count: Int
        /// "receiving", "sending", "waiting", "done", "failed"
        var phase: String
    }

    var isSender: Bool
}
