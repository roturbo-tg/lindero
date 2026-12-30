import SwiftUI
import WebKit

struct PageArea: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        if let page = store.activePage {
            LoadedPage(page: page)
        } else {
            NewTabPage()
        }
    }
}

private struct LoadedPage: View {
    @EnvironmentObject private var store: BrowserStore
    @ObservedObject var page: WebTab

    var body: some View {
        ZStack(alignment: .top) {
            WebViewHost(webView: page.webView)
            if let failure = page.failure {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 44))
                    Text("This page didn't open").font(.title2.weight(.semibold))
                    Text(failure).multilineTextAlignment(.center).foregroundStyle(store.theme.muted)
                    Button("Try again") { page.reload() }
                        .buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(Theme.ink)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(store.theme.menu)
            }
            if page.isLoading {
                GeometryReader { space in
                    Rectangle().fill(store.theme.tint).frame(width: space.size.width * max(page.progress, 0.05), height: 3)
                }
                .frame(height: 3)
                .allowsHitTesting(false)
            }
        }
    }
}

/// Holds whichever web view belongs to the active tab.
private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ holder: UIView, context: Context) {
        guard holder.subviews.first !== webView else { return }
        holder.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = holder.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(webView)
    }
}

private struct NewTabPage: View {
    @EnvironmentObject private var store: BrowserStore

    var body: some View {
        let theme = store.theme
        VStack(spacing: 26) {
            HStack(spacing: 14) {
                WorkspaceBadge(workspace: store.workspace, size: 40)
                Text(store.workspace.name).font(.system(size: 30, weight: .semibold)).lineLimit(1)
            }
            Button { store.focusAddressBar() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                    Text("Search or enter web address")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.muted)
                .padding(.horizontal, 22)
                .frame(height: 56)
                .frame(maxWidth: 560)
                .background(theme.field, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.menu)
    }
}
