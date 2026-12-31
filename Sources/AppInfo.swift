import Foundation

/// The only place the app's display name appears in code (ios/Info.plist holds the Home Screen name).
enum AppInfo {
    static let name = "Lindero"

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}
