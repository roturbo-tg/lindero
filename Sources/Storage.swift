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

    private static let historyFile = root.appendingPathComponent("history.json")

    static func loadHistory() -> History {
        (try? JSONDecoder().decode(History.self, from: Data(contentsOf: historyFile))) ?? History()
    }

    static func save(_ history: History) {
        try? JSONEncoder().encode(history).write(to: historyFile, options: .atomic)
    }

    /// A copy of all workspaces, tabs and favorites that can be carried to another install.
    static func writeBackup(_ state: BrowserState) -> URL? {
        let day = Date().formatted(.iso8601.year().month().day())
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(AppInfo.name) backup \(day).json")
        guard let data = try? JSONEncoder().encode(state.withoutPrivate), (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }

    enum Found {
        case backup(BrowserState)
        case edge(EdgeExport)
    }

    static func readBackup(_ file: URL) -> Found? {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let export = try? JSONDecoder().decode(EdgeExport.self, from: data), export.kind == EdgeExport.expectedKind { return .edge(export) }
        guard var state = try? JSONDecoder().decode(BrowserState.self, from: data) else { return nil }
        state.normalize()
        return .backup(state)
    }

    // MARK: Daily copies

    struct DailyCopy: Identifiable {
        let file: URL
        let date: Date
        var id: URL { file }
    }

    private static let dayFormat = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

    /// The first time each day, with what was there at that moment. A week of them is kept.
    static func keepDailyCopy(_ state: BrowserState) {
        let file = folder("Daily").appendingPathComponent(Date().formatted(dayFormat) + ".json")
        // An empty browser isn't worth a day's copy.
        guard !FileManager.default.fileExists(atPath: file.path), state.workspaces.contains(where: { $0.tabs.contains { $0.url != nil } }),
              let data = try? JSONEncoder().encode(state.withoutPrivate) else { return }
        try? data.write(to: file, options: .atomic)
        for old in dailyCopies().dropFirst(7) { try? FileManager.default.removeItem(at: old.file) }
    }

    /// Newest first.
    static func dailyCopies() -> [DailyCopy] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder("Daily"), includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            (try? Date(file.deletingPathExtension().lastPathComponent, strategy: dayFormat)).map { DailyCopy(file: file, date: $0) }
        }.sorted { $0.date > $1.date }
    }

    /// Kept in case a restore was a mistake.
    static func keepCopyBeforeRestore(_ state: BrowserState) {
        try? JSONEncoder().encode(state.withoutPrivate).write(to: root.appendingPathComponent("state-before-restore.json"), options: .atomic)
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
        guard let data = try? JSONEncoder().encode(state.withoutPrivate) else { return }
        try? data.write(to: stateFile, options: .atomic)
    }

    // Each tab's back/forward history and scroll position, as WebKit gives it to us.
    private static func sessionFile(_ id: UUID) -> URL { folder("Sessions").appendingPathComponent(id.uuidString) }

    static func loadSession(_ id: UUID) -> Data? { try? Data(contentsOf: sessionFile(id)) }

    static func saveSession(_ data: Data, for id: UUID) { try? data.write(to: sessionFile(id), options: .atomic) }

    static func removeSession(_ id: UUID) { try? FileManager.default.removeItem(at: sessionFile(id)) }

    static func moveSession(from old: UUID, to new: UUID) {
        removeSession(new)
        try? FileManager.default.moveItem(at: sessionFile(old), to: sessionFile(new))
    }

    static func removeSessions(except keep: Set<UUID>) {
        let names = Set(keep.map(\.uuidString))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder("Sessions"), includingPropertiesForKeys: nil)) ?? []
        for file in files where !names.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}
