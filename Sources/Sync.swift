import SwiftUI
import UIKit

/// Keeps the workspaces here the same as on the other devices. The rules are in SyncDoc.swift; this is the part that talks to the server.
@MainActor
final class Sync: ObservableObject {
    static let shared = Sync()

    enum Status: Equatable {
        case off, connecting, good
        case problem(String)
        /// Many tabs went at once. Is that meant for the other devices too?
        case asks(Int)
    }

    private struct Memory: Codable {
        var doc = SyncDoc()
        var shadow = SyncShadow()
        var version = 0
        var aliases: [String: SyncAlias] = [:]
    }

    private struct Answer: Decodable {
        var version: Int
        var data: String?
        /// Whether a new code may still be used with this server.
        var open: Bool?
    }

    struct Problem: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    @Published private(set) var status = Status.off
    @Published private(set) var lastGood: Date?
    @Published private(set) var code: SyncCode?
    weak var store: BrowserStore?

    private var memory = Memory()
    private var remote: SyncDoc?
    private var server = 0
    private var isBusy = false
    private var isNeededAgain = false
    private var waiting: Task<Void, Never>?
    private var soon: Task<Void, Never>?
    private let file = Storage.root.appendingPathComponent("sync.json")

    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings)
    }()

    private init() {
        guard let code = Secret.read().flatMap({ SyncCode($0) }) else { return }
        self.code = code
        memory = (try? JSONDecoder().decode(Memory.self, from: Data(contentsOf: file))) ?? Memory()
        status = .connecting
    }

    private func save() { try? JSONEncoder().encode(memory).write(to: file, options: .atomic) }

    // MARK: When

    /// At launch and whenever the app comes back.
    func wake() {
        guard code != nil, waiting == nil else { return }
        waiting = Task { [weak self] in await self?.listen() }
        changed()
    }

    /// The app leaves the screen: whatever changed goes out first.
    func sleep() {
        waiting?.cancel()
        waiting = nil
        soon?.cancel()
        guard code != nil else { return }
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await cycle()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Something in the workspaces changed.
    func changed() {
        guard code != nil else { return }
        soon?.cancel()
        soon = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            if !Task.isCancelled { await self?.cycle() }
        }
    }

    /// Waits at the server until another device changes something.
    private func listen() async {
        var pause = 2
        while !Task.isCancelled, code != nil {
            do {
                let answer = try await ask("GET", "?after=\(remote == nil ? 0 : memory.version)&wait=25", seconds: 35)
                pause = 2
                if answer.data != nil || remote == nil {
                    try take(answer)
                    await cycle()
                }
            } catch {
                guard !Task.isCancelled else { return }
                fail(error)
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 30)
            }
        }
    }

    private func fail(_ error: Error) {
        if case .asks = status { return }
        status = .problem((error as? Problem)?.text ?? "The server can't be reached. Changes are sent when it's back.")
    }

    // MARK: Server

    private func ask(_ method: String, _ rest: String = "", body: [String: Any]? = nil, seconds: Double = 8) async throws -> Answer {
        guard let code else { throw Problem(text: "Not connected") }
        var last: Error = Problem(text: "No server")
        for i in code.servers.indices {
            let at = (server + i) % code.servers.count
            let base = code.servers[at].hasSuffix("/") ? String(code.servers[at].dropLast()) : code.servers[at]
            guard let url = URL(string: base + "/v1/doc" + rest) else { continue }
            // A second address is for when the first can't be reached, so finding that out shouldn't take long.
            var request = URLRequest(url: url, timeoutInterval: i == 0 || seconds < 10 ? seconds : 35)
            request.httpMethod = method
            request.setValue("Bearer \(code.token)", forHTTPHeaderField: "Authorization")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            do {
                let (data, response) = try await session.data(for: request)
                let result = (response as? HTTPURLResponse)?.statusCode ?? 0
                server = at
                if result == 401 || result == 403 { throw Problem(text: "This server belongs to another sync code.") }
                guard result == 200 || result == 409 else { throw Problem(text: "The server answered \(result).") }
                isRefused = result == 409
                lastGood = Date()
                return try JSONDecoder().decode(Answer.self, from: data)
            } catch {
                if error is Problem { throw error }
                last = error
            }
        }
        throw last
    }
    /// The last change was based on something older than what the server has.
    private var isRefused = false

    private func take(_ answer: Answer) throws {
        guard let code else { return }
        let new = try answer.data.map { text -> SyncDoc in
            do { return try code.open(text) } catch { throw Problem(text: "What the server has can't be unlocked with this code.") }
        } ?? SyncDoc()
        guard new.v <= 1 else { throw Problem(text: "Update \(AppInfo.name): your other device uses a newer version.") }
        remote = new
        memory.version = answer.version
        memory.doc = .merge(memory.doc, new)
    }

    /// Writes down what changed here, sends it, and shows what came from elsewhere.
    func cycle(force: Bool = false) async {
        guard let code, let store else { return }
        guard !isBusy else { isNeededAgain = true; return }
        isBusy = true
        defer {
            isBusy = false
            if isNeededAgain { isNeededAgain = false; changed() }
        }
        do {
            // The state is complete only after the app has read it.
            if remote == nil { try take(await ask("GET", "?after=0")) }
            for _ in 0..<6 {
                let now = Date().timeIntervalSince1970 * 1000
                memory.aliases = memory.aliases.filter { id, _ in memory.shadow.tabs[id] != nil }
                try memory.doc.absorb(store.state, since: memory.shadow, aliases: memory.aliases, now: now.rounded(), force: force)
                memory.doc.forgetOld(now: now)
                store.applySync { memory.doc.apply(to: &$0, aliases: memory.aliases) }
                memory.shadow = SyncShadow(store.state, aliases: memory.aliases)
                save()
                guard memory.doc != remote else { break }
                let sent = memory.doc
                let answer = try await ask("PUT", body: ["basedOn": memory.version, "data": try code.lock(sent)])
                guard self.code == code else { return }
                if isRefused { try take(answer) } else {
                    memory.version = answer.version
                    remote = sent
                }
            }
            save()
            status = .good
        } catch let many as SyncDoc.TooManyClosed {
            if status != .asks(many.count) { store.show(Notice(text: "\(many.count) tabs closed at once. Answer in Settings, Sync, whether your other devices should close them too.")) }
            status = .asks(many.count)
        } catch {
            fail(error)
        }
    }

    // MARK: Pages that move by themselves

    /// While a page opens, a site may send it somewhere else, such as its sign-in page. The other devices keep the address it had.
    func pageMoved(_ id: UUID, from old: String?, to new: String, byItself: Bool) {
        guard code != nil, let old, old != new else { return }
        let key = id.syncID
        let synced = memory.aliases[key].flatMap { $0.here == old ? $0.synced : nil } ?? old
        memory.aliases[key] = byItself && SyncDoc.isPage(synced) && synced != new ? SyncAlias(synced: synced, here: new) : nil
    }

    // MARK: Connecting

    /// What another device has, to ask about before anything here changes.
    func look(at text: String) async throws -> SyncDoc {
        guard let new = SyncCode(text) else { throw Problem(text: "That isn't a Lindero sync code.") }
        let old = code
        code = new
        server = 0
        defer { code = old }
        let answer = try await ask("GET", "?after=0")
        guard let data = answer.data else {
            throw Problem(text: answer.open == false ? "This server belongs to another sync code." : "The server has nothing for this code yet. Connect the device that made it first.")
        }
        return try new.open(data)
    }

    /// `keepsMine` adds the tabs that only this iPad has. Otherwise workspaces with the same name get the other device's tabs.
    func connect(_ text: String, keepsMine: Bool) async throws {
        let found = try await look(at: text)
        guard let store, let new = SyncCode(text) else { return }
        store.joinSync(found, keepsMine: keepsMine)
        begin(new, text)
        // Nothing here counts as closed or moved, because there was no last time.
        memory.doc = found
        memory.shadow = SyncShadow(store.state)
        await cycle()
        wake()
    }

    /// The first device. Returns the code for the others.
    func make(servers: [String]) async throws {
        var secret = Data(count: 32)
        guard secret.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess,
              let new = SyncCode(servers: servers, secret: secret) else { throw Problem(text: "That isn't an address.") }
        code = new
        server = 0
        do {
            let answer = try await ask("GET", "?after=0")
            guard answer.open == true else { throw Problem(text: "This server is in use with another code. Paste that code instead.") }
        } catch {
            code = nil
            throw error is Problem ? error : Problem(text: "That server can't be reached.")
        }
        begin(new, new.text)
        await cycle()
        wake()
    }

    private func begin(_ new: SyncCode, _ text: String) {
        waiting?.cancel()
        waiting = nil
        code = new
        remote = nil
        memory = Memory()
        status = .connecting
        Secret.write(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func disconnect() {
        waiting?.cancel()
        waiting = nil
        soon?.cancel()
        code = nil
        remote = nil
        memory = Memory()
        status = .off
        lastGood = nil
        Secret.write(nil)
        try? FileManager.default.removeItem(at: file)
    }

    /// The answer to `.asks`: close them everywhere, or get them back here.
    func answer(closesEverywhere: Bool) async {
        if !closesEverywhere {
            // Without a memory of them, nothing looks closed, and they come back from the doc.
            memory.shadow = store.map { SyncShadow($0.state, aliases: memory.aliases) } ?? memory.shadow
        }
        status = .connecting
        await cycle(force: closesEverywhere)
    }
}

/// The sync code, in the iPad's keychain. Inside some installers there is none, and then a file that only this app can read.
private enum Secret {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "lindero-sync",
                                               kSecAttrAccount as String: "code"]
    private static let file = Storage.root.appendingPathComponent("sync-code")

    static func read() -> String? {
        var found: CFTypeRef?
        let wanted = query.merging([kSecReturnData as String: true]) { $1 }
        if SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess, let data = found as? Data { return String(decoding: data, as: UTF8.self) }
        return try? String(contentsOf: file, encoding: .utf8)
    }

    static func write(_ text: String?) {
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: file)
        guard let text else { return }
        let new = query.merging([kSecValueData as String: Data(text.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        if SecItemAdd(new as CFDictionary, nil) != errSecSuccess {
            try? Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}

// MARK: - Settings

struct SyncSettings: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject private var sync = Sync.shared
    @State private var text = ""
    @State private var address = ""
    @State private var problem: String?
    @State private var isBusy = false
    @State private var found: SyncDoc?
    @State private var asksToLeave = false

    var body: some View {
        Form {
            if let problem { Section { Text(problem).foregroundStyle(.red) } }
            if sync.code == nil { setup } else { connected }
        }
        .disabled(isBusy)
        .navigationTitle("Sync")
        .alert("Use the workspaces from your other device?", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { doc in
            Button("Use those") { connect(keepsMine: false) }
            Button("Combine with mine") { connect(keepsMine: true) }
            Button("Cancel", role: .cancel) {}
        } message: { doc in
            Text(Self.summary(doc, store.state))
        }
    }

    @ViewBuilder private var setup: some View {
        Section {
            SecureField("lindero-sync:…", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Connect") { look() }.disabled(text.isEmpty)
        } header: {
            Text("I have a sync code")
        } footer: {
            Text("From the Edge extension on your PC, or from another device with \(AppInfo.name).")
        }
        Section {
            TextField("http://192.168.1.10:8790", text: $address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Make a sync code") { make() }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("This is my first device")
        } footer: {
            Text("The address of your own server. Separate two with a space, such as one at home and one through Tailscale. Tabs, groups and workspaces are locked on this iPad before they're sent, so the server can't read them. Logins, history and private tabs are never sent.")
        }
    }

    @ViewBuilder private var connected: some View {
        Section {
            switch sync.status {
            case .asks(let count):
                Text("\(count) tabs were closed at once. Should your other devices close them too?")
                Button("Close them everywhere") { Task { await sync.answer(closesEverywhere: true) } }
                Button("Bring them back here") { Task { await sync.answer(closesEverywhere: false) } }
            case .problem(let text): Label(text, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
            case .connecting: Label("Connecting…", systemImage: "icloud")
            case .good, .off: Label("Up to date", systemImage: "checkmark.icloud")
            }
            if let date = sync.lastGood { LabeledContent("Last connected", value: date.formatted(date: .omitted, time: .standard)) }
            Button("Sync now") { Task { await sync.cycle() } }
        }
        Section {
            ForEach(store.state.workspaces.filter(\.isSynced)) { workspace in
                LabeledContent(workspace.name, value: "\(workspace.tabs.filter { $0.url != nil }.count) tabs")
            }
        } header: {
            Text("Synced workspaces")
        } footer: {
            Text("The default window and private tabs stay on this iPad.")
        }
        Section {
            Button("Copy the sync code") { UIPasteboard.general.setItems([["public.utf8-plain-text": sync.code?.text ?? ""]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]) }
            Button("Disconnect this iPad", role: .destructive) { asksToLeave = true }
                .confirmationDialog("Disconnect this iPad?", isPresented: $asksToLeave, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive) { sync.disconnect() }
                } message: { Text("Your tabs stay here. You need the sync code to connect again.") }
        } footer: {
            Text("Whoever has the code can read and change your tabs. A password manager is a good place for it. A copied code is cleared after two minutes.")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        problem = nil
        isBusy = true
        Task {
            do { try await work() } catch { problem = (error as? Sync.Problem)?.text ?? "The server can't be reached." }
            isBusy = false
        }
    }
    private func look() { run { found = try await sync.look(at: text) } }
    private func connect(keepsMine: Bool) { run { try await sync.connect(text, keepsMine: keepsMine); text = "" } }
    private func make() {
        let servers = address.split(whereSeparator: { $0 == " " || $0 == "," }).map { part in
            let whole = part.contains("://") ? String(part) : "http://" + part
            return whole.hasSuffix("/") ? String(whole.dropLast()) : whole
        }
        run { try await sync.make(servers: servers); address = "" }
    }

    private static func summary(_ doc: SyncDoc, _ state: BrowserState) -> String {
        let spaces = doc.w.filter { $0.value.d != true }.sorted { $0.value.n < $1.value.n }
        let lines = spaces.map { "\($0.value.n): \(doc.openTabs(in: $0.key).count) tabs" }
        let names = Set(spaces.map { $0.value.n.lowercased() })
        let same = state.workspaces.filter { $0.isSynced && names.contains($0.name.lowercased()) }.map(\.name)
        let note = same.isEmpty ? "They're added to what you have."
            : "\u{201C}Use those\u{201D} replaces the tabs you have in \(same.joined(separator: " and ")). Tabs it closes can be reopened."
        return lines.joined(separator: "\n") + "\n\n" + note
    }
}
