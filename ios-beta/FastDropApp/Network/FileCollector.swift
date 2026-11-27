import Foundation
import UniformTypeIdentifiers

enum FileCollector {
    /// Все файлы папки с относительными путями «имя_папки/подпапка/файл».
    static func collectFolder(_ root: URL) -> [OutgoingItem] {
        let started = root.startAccessingSecurityScopedResource()
        defer { if started { root.stopAccessingSecurityScopedResource() } }

        let folderName = root.lastPathComponent
        let subpaths = (try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []
        var items: [OutgoingItem] = []
        for rel in subpaths {
            let url = root.appendingPathComponent(rel)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            items.append(OutgoingItem(
                relativeName: "\(folderName)/\(rel)",
                sizeBytes: values.fileSize ?? 0,
                fileURL: url,
                scopeRoot: root
            ))
        }
        return items
    }

    static func items(fromPaths paths: [String]) -> [OutgoingItem] {
        var items: [OutgoingItem] = []
        let fm = FileManager.default
        for raw in paths {
            var path = raw
            if path.hasPrefix("file://"), let url = URL(string: path) { path = url.path }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir) else { continue }
            let url = URL(fileURLWithPath: path)
            if isDir.boolValue {
                items.append(contentsOf: collectFolder(url))
            } else {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                items.append(OutgoingItem(relativeName: url.lastPathComponent, sizeBytes: size, fileURL: url))
            }
        }
        return items
    }
}

/// Перетаскивание файлов в окно (замена UIDropInteraction из AppDelegate.swift).
enum DropImporter {
    static func importProviders(_ providers: [NSItemProvider], completion: @escaping @Sendable ([String]) -> Void) {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let dir = fm.temporaryDirectory.appendingPathComponent("fastdrop_drop_\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let group = DispatchGroup()
        let paths = Locked<[String]>([])

        for provider in providers {
            group.enter()
            provider.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, _ in
                defer { group.leave() }
                guard let url else { return }
                let dest = dir.appendingPathComponent(url.lastPathComponent)
                do {
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: url, to: dest)
                    paths.withLock { $0.append(dest.path) }
                } catch {
                    // файл не удалось скопировать — пропускаем
                }
            }
        }

        group.notify(queue: .main) { completion(paths.value) }
    }
}
