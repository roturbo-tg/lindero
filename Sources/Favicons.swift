import SwiftUI
import UIKit

/// Site icons, kept on disk by host so the strip fills in at once on launch.
@MainActor
final class Favicons: ObservableObject {
    static let shared = Favicons()
    @Published private(set) var images: [String: UIImage] = [:]
    private var missing = Set<String>()
    private var fetching = Set<String>()
    private let folder = Storage.folder("Icons")

    static func key(_ url: String?) -> String? {
        guard let url, let parts = URL(string: url), let host = parts.host(), !host.isEmpty else { return nil }
        return host + (parts.port.map { "_\($0)" } ?? "")
    }

    func image(for url: String?) -> UIImage? {
        guard let key = Self.key(url) else { return nil }
        return images[key]
    }

    /// Called when a row appears, so only the icons on screen are read from disk.
    func loadFromDisk(_ url: String?) {
        guard let key = Self.key(url), images[key] == nil, !missing.contains(key) else { return }
        if let image = UIImage(contentsOfFile: file(key).path) {
            images[key] = image
        } else {
            missing.insert(key)
        }
    }

    func fetch(for page: URL, candidates: [String]) {
        guard let key = Self.key(page.absoluteString), images[key] == nil, !fetching.contains(key) else { return }
        fetching.insert(key)
        var urls = candidates.compactMap { URL(string: $0, relativeTo: page)?.absoluteURL }
        if let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL { urls.append(fallback) }
        Task {
            defer { fetching.remove(key) }
            for url in urls.prefix(5) {
                guard url.scheme == "https" || url.scheme == "http",
                      let (data, response) = try? await URLSession.shared.data(from: url),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let full = UIImage(data: data), full.size.width > 1,
                      let small = await full.byPreparingThumbnail(ofSize: CGSize(width: 64, height: 64)) else { continue }
                images[key] = small
                missing.remove(key)
                try? small.pngData()?.write(to: file(key), options: .atomic)
                return
            }
        }
    }

    func clear() {
        images = [:]
        missing = []
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".png") }
}

struct TabIcon: View {
    let tab: BrowserTab
    @ObservedObject private var icons = Favicons.shared
    private static let tints: [UInt32] = [0x8cc7ff, 0xffc56b, 0x9be3a8, 0xff9d8a, 0xc9b3ff, 0x7fe0dc, 0xf7a8d4, 0xd8dde6]

    var body: some View {
        Group {
            if let image = icons.image(for: tab.url) {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else if let key = Favicons.key(tab.url) {
                let name = key.hasPrefix("www.") ? String(key.dropFirst(4)) : key
                // Swift's own hash changes on every launch, so add up the letters instead.
                let sum = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(hex: Self.tints[sum % Self.tints.count]))
                    .overlay {
                        Text(name.prefix(1).uppercased()).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.ink)
                    }
            } else {
                Image(systemName: "square.on.square.dashed").font(.system(size: 16))
            }
        }
        .frame(width: 22, height: 22)
        .onAppear { icons.loadFromDisk(tab.url) }
        .onChange(of: tab.url) { icons.loadFromDisk(tab.url) }
    }
}
