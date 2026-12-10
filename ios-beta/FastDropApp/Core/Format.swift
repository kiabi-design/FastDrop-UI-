import Foundation

enum Fmt {
    static func size(_ bytes: Int) -> String {
        if bytes <= 0 { return "0 Б" }
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        var v = Double(bytes)
        var i = 0
        while v >= 1024 && i < units.count - 1 {
            v /= 1024
            i += 1
        }
        let num = String(format: i >= 2 ? "%.2f" : "%.0f", v)
        return "\(num) \(units[i])"
    }

    /// Размер в истории: КБ с одной цифрой после запятой.
    static func sizeHistory(_ b: Int) -> String {
        if b <= 0 { return "0 Б" }
        if b < 1024 * 1024 { return String(format: "%.1f КБ", Double(b) / 1024) }
        if b < 1024 * 1024 * 1024 { return String(format: "%.2f МБ", Double(b) / (1024 * 1024)) }
        if b < 1024 * 1024 * 1024 * 1024 { return String(format: "%.2f ГБ", Double(b) / (1024 * 1024 * 1024)) }
        return String(format: "%.2f ТБ", Double(b) / (1024.0 * 1024 * 1024 * 1024))
    }

    static func eta(remaining: Int, speedMBps: Double) -> String {
        if speedMBps <= 0.05 || remaining <= 0 { return "--:--" }
        let sec = Int((Double(remaining) / (speedMBps * 1024 * 1024)).rounded())
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }

    static func speed(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: "%.1f", v)
    }

    static func date(_ t: Date) -> String {
        let c = Calendar.current.dateComponents([.day, .month, .hour, .minute], from: t)
        return String(format: "%02d.%02d %02d:%02d", c.day ?? 0, c.month ?? 0, c.hour ?? 0, c.minute ?? 0)
    }

    /// Убирает «..», «.», запрещённые символы. Должно совпадать с Dart/Python-версиями.
    static func sanitizeRelativePath(_ raw: String) -> String {
        let bad: Set<Character> = [":", "*", "?", "\"", "<", ">", "|"]
        let replacement: Character = "_"
        let normalized: String = raw.replacingOccurrences(of: "\\", with: "/")

        var parts: [String] = []
        for piece in normalized.split(separator: "/", omittingEmptySubsequences: true) {
            let seg = String(piece)
            if seg == "." || seg == ".." { continue }
            var clean = ""
            for ch in seg {
                clean.append(bad.contains(ch) ? replacement : ch)
            }
            parts.append(clean)
        }
        return parts.isEmpty ? "received_file" : parts.joined(separator: "/")
    }

    static func symbol(forOS os: String) -> String {
        switch os {
        case "iPhone": return "iphone"
        case "Android": return "smartphone"
        case "Linux": return "laptopcomputer"
        case "Windows": return "desktopcomputer"
        default: return "display"
        }
    }
}
