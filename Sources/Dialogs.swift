import UIKit

/// Alerts asked for by web pages. If one can't be shown, it answers "no" instead of leaving the page waiting.
@MainActor
enum Dialogs {
    static func tell(title: String, message: String) async {
        _ = await present(title: title, message: message, buttons: { alert, answer in
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(true) })
        })
    }

    static func confirm(title: String, message: String, yes: String, isDestructive: Bool = false) async -> Bool {
        await present(title: title, message: message) { alert, answer in
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(false) })
            alert.addAction(UIAlertAction(title: yes, style: isDestructive ? .destructive : .default) { _ in answer(true) })
        } != nil
    }

    static func ask(title: String, message: String, text: String) async -> String? {
        let alert = await present(title: title, message: message) { alert, answer in
            alert.addTextField { $0.text = text }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in answer(true) })
        }
        return alert?.textFields?.first?.text
    }

    static func login(host: String) async -> (user: String, password: String)? {
        let alert = await present(title: "Sign in to \(host)", message: "") { alert, answer in
            alert.addTextField { $0.placeholder = "User name"; $0.textContentType = .username; $0.autocapitalizationType = .none }
            alert.addTextField { $0.placeholder = "Password"; $0.textContentType = .password; $0.isSecureTextEntry = true }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in answer(false) })
            alert.addAction(UIAlertAction(title: "Sign in", style: .default) { _ in answer(true) })
        }
        guard let fields = alert?.textFields, fields.count == 2 else { return nil }
        return (fields[0].text ?? "", fields[1].text ?? "")
    }

    /// The alert if it was accepted, nil if it was cancelled or couldn't be shown.
    private static func present(title: String, message: String,
                                buttons: (UIAlertController, @escaping (Bool) -> Void) -> Void) async -> UIAlertController? {
        guard let host = topController(), !(host is UIAlertController), !host.isBeingDismissed else { return nil }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let accepted = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            buttons(alert) { done.resume(returning: $0) }
            host.present(alert, animated: true)
        }
        return accepted ? alert : nil
    }

    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
