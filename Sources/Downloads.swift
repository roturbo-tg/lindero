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
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: Storage.downloads, includingPropertiesForKeys: keys,
                                                               options: .skipsHiddenFiles)) ?? []
        let busy = Set(running.map(\.file.lastPathComponent))
        func date(_ file: URL) -> Date { (try? file.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast }
        files = all.filter { !busy.contains($0.lastPathComponent) }.sorted { date($0) > date($1) }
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
        let name = (suggestedFilename as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ending = (name as NSString).pathExtension
        var file = Storage.downloads.appendingPathComponent(name)
        var copy = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = Storage.downloads.appendingPathComponent("\(base) \(copy)" + (ending.isEmpty ? "" : ".\(ending)"))
            copy += 1
        }
        running.insert(Running(id: ObjectIdentifier(download), download: download, file: file), at: 0)
        announce(Notice(text: "Downloading \(file.lastPathComponent)"))
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = finish(download) else { return }
        announce(Notice(text: "Downloaded \(file.lastPathComponent)", file: file))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = finish(download)?.lastPathComponent ?? "file"
        announce(Notice(text: "Couldn't download \(name): \(error.localizedDescription)"))
    }
}
