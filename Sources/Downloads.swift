import SwiftUI
import WebKit

/// Every download, wherever it was started. Closing the tab doesn't stop it.
@MainActor
final class Downloads: NSObject, ObservableObject {
    static let shared = Downloads()

    struct Running: Identifiable {
        let id: ObjectIdentifier
        let download: WKDownload
        var file: URL
    }

    @Published private(set) var running: [Running] = []
    /// Finished files, newest first.
    @Published private(set) var files: [URL] = []
    var announce: (Notice) -> Void = { _ in }
    var settings: () -> BrowserState = { BrowserState() }
    var finished: () -> Void = {}
    private var kept: [ObjectIdentifier: WKDownload] = [:]

    func start(_ download: WKDownload) {
        kept[ObjectIdentifier(download)] = download
        download.delegate = self
    }

    func cancel(_ item: Running) {
        finish(item.download)
        item.download.cancel { _ in }
        try? FileManager.default.removeItem(at: item.file)
    }

    func delete(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        refresh()
    }

    func refresh() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        // Sorted downloads are in folders, and those are looked through as well.
        let all = FileManager.default.enumerator(at: Storage.downloads, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)?
            .compactMap { $0 as? URL } ?? []
        let busy = Set(running.map(\.file.path))
        func values(_ file: URL) -> URLResourceValues? { try? file.resourceValues(forKeys: Set(keys)) }
        files = all.filter { !busy.contains($0.path) && values($0)?.isDirectory != true }
            .sorted { (values($0)?.contentModificationDate ?? .distantPast) > (values($1)?.contentModificationDate ?? .distantPast) }
    }

    // MARK: Where files go

    /// A folder the user picked in Files. iPadOS only allows coming back to it with this note.
    private static let folderNote = Storage.root.appendingPathComponent("download-folder")

    static var chosenFolder: URL? {
        guard let note = try? Data(contentsOf: folderNote) else { return nil }
        var isOld = false
        return try? URL(resolvingBookmarkData: note, bookmarkDataIsStale: &isOld)
    }

    /// false if iPadOS doesn't allow keeping it.
    static func choose(folder: URL) -> Bool {
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
        guard let note = try? folder.bookmarkData() else { return false }
        return (try? note.write(to: folderNote, options: .atomic)) != nil
    }

    /// A name that isn't taken yet, in the folder for its kind if downloads are sorted.
    private func place(for name: String, in root: URL) -> URL {
        var folder = root
        if settings().sortsDownloads == true {
            folder = root.appendingPathComponent(FileKind(name: name).rawValue, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let base = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var file = folder.appendingPathComponent(name)
        var copy = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(base) \(copy)" + (ending.isEmpty ? "" : ".\(ending)"))
            copy += 1
        }
        return file
    }

    /// Something made here, such as a screenshot.
    func add(_ data: Data, name: String, ending: String) throws -> URL {
        let plain = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ")
        let file = place(for: "\(plain.prefix(80).trimmingCharacters(in: .whitespaces)).\(ending)", in: Storage.downloads)
        try data.write(to: file, options: .atomic)
        refresh()
        return file
    }

    /// WebKit always downloads into the app first. From there a finished file goes where the user wants it.
    private func deliver(_ file: URL) {
        let name = file.lastPathComponent
        switch settings().downloadPlace ?? .lindero {
        case .lindero:
            announce(Notice(text: "Downloaded \(name)", file: file))
        case .ask:
            announce(Notice(text: "Downloaded \(name)", file: file))
            let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: false)
            Dialogs.topController()?.present(picker, animated: true)
        case .folder:
            guard let folder = Self.chosenFolder else {
                return announce(Notice(text: "Downloaded \(name) to \(AppInfo.name), because no folder is chosen", file: file))
            }
            let isScoped = folder.startAccessingSecurityScopedResource()
            let target = place(for: name, in: folder)
            // A folder on a server can be slow, so this stays off the main thread.
            Task {
                let problem = await Task.detached { () -> String? in
                    do { try FileManager.default.moveItem(at: file, to: target); return nil } catch { return error.localizedDescription }
                }.value
                if isScoped { folder.stopAccessingSecurityScopedResource() }
                refresh()
                if problem == nil {
                    announce(Notice(text: "Downloaded \(name) to \(folder.lastPathComponent)"))
                } else {
                    announce(Notice(text: "\(folder.lastPathComponent) couldn't be reached, so \(name) is in \(AppInfo.name)", file: file))
                }
            }
        }
        finished()
    }

    @discardableResult
    private func finish(_ download: WKDownload) -> URL? {
        let id = ObjectIdentifier(download)
        kept[id] = nil
        let file = running.first { $0.id == id }?.file
        running.removeAll { $0.id == id }
        refresh()
        return file
    }
}

extension Downloads: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let file = place(for: (suggestedFilename as NSString).lastPathComponent, in: Storage.downloads)
        running.insert(Running(id: ObjectIdentifier(download), download: download, file: file), at: 0)
        announce(Notice(text: "Downloading \(file.lastPathComponent)"))
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = finish(download) else { return }
        deliver(file)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = finish(download)?.lastPathComponent ?? "file"
        announce(Notice(text: "Couldn't download \(name): \(error.localizedDescription)"))
    }
}
