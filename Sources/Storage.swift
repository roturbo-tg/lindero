import Foundation

/// Files in the app's own Application Support folder.
enum Storage {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Browser", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func folder(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Visible in the Files app.
    static var downloads: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static let stateFile = root.appendingPathComponent("state.json")

    static func loadState() -> BrowserState {
        guard let data = try? Data(contentsOf: stateFile) else { return BrowserState() }
        do {
            var state = try JSONDecoder().decode(BrowserState.self, from: data)
            state.normalize()
            return state
        } catch {
            // Never write over tabs that couldn't be read: set the file aside first.
            let aside = root.appendingPathComponent("state-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: stateFile, to: aside)
            return BrowserState()
        }
    }

    static func save(_ state: BrowserState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateFile, options: .atomic)
    }

    // Each tab's back/forward history and scroll position, as WebKit gives it to us.
    private static func sessionFile(_ id: UUID) -> URL { folder("Sessions").appendingPathComponent(id.uuidString) }

    static func loadSession(_ id: UUID) -> Data? { try? Data(contentsOf: sessionFile(id)) }

    static func saveSession(_ data: Data, for id: UUID) { try? data.write(to: sessionFile(id), options: .atomic) }

    static func removeSessions(except keep: Set<UUID>) {
        let names = Set(keep.map(\.uuidString))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder("Sessions"), includingPropertiesForKeys: nil)) ?? []
        for file in files where !names.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}
