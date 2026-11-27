import Foundation

enum Config {
    static let appVersion = "1.2"
    /// Порты ниже 49152, чтобы не конфликтовать с эфемерными портами iOS (как во Flutter-версии).
    static let transferPort: UInt16 = 14680
    static let discoveryPort: UInt16 = 14681
    static let chunkSize = 1024 * 1024
    static let beaconPrefix = "FASTDROP_READY|"
    static let defaultIP = "172.20.10.1"
    /// false: выбранные файлы попадают в список «ВЫБРАНО», отправка по кнопке.
    static let sendImmediately = false
}

enum Direction {
    static let sent = "Отправлено"
    static let received = "Принято"
}
