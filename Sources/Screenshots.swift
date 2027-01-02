import PDFKit
import SwiftUI

enum Screenshots {
    /// WebKit gives the whole page as a PDF, which is drawn here as one picture. nil if it would be too large to open anywhere.
    static func picture(of pdf: Data) -> Data? {
        guard let document = PDFDocument(data: pdf), document.pageCount > 0 else { return nil }
        let pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
        let sizes = pages.map { $0.bounds(for: .mediaBox).size }
        let width = sizes.map(\.width).max() ?? 0, height = sizes.map(\.height).reduce(0, +)
        guard width > 0, height > 0 else { return nil }
        // Sharp when the page is short, smaller when it's long.
        let scale = min(2, 30000 / height, (120_000_000 / (width * height)).squareRoot())
        guard scale >= 0.4 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            var top: CGFloat = 0
            for (page, size) in zip(pages, sizes) {
                context.cgContext.saveGState()
                // PDF pages count upwards from the bottom.
                context.cgContext.translateBy(x: 0, y: top + size.height)
                context.cgContext.scaleBy(x: 1, y: -1)
                page.draw(with: .mediaBox, to: context.cgContext)
                context.cgContext.restoreGState()
                top += size.height
            }
        }
    }
}

/// What's on screen, with a frame to cut out a part, or buttons for the whole page.
struct ScreenshotSheet: View {
    @EnvironmentObject private var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    /// The chosen part, from 0 to 1 in both directions. nil is everything.
    @State private var area: CGRect?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay {
                        GeometryReader { space in
                            ZStack(alignment: .topLeading) {
                                Color.clear.contentShape(Rectangle()).gesture(drag(in: space.size))
                                if let area {
                                    let frame = CGRect(x: area.minX * space.size.width, y: area.minY * space.size.height,
                                                       width: area.width * space.size.width, height: area.height * space.size.height)
                                    Path { $0.addRect(CGRect(origin: .zero, size: space.size)); $0.addRect(frame) }
                                        .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                                        .allowsHitTesting(false)
                                    Rectangle().strokeBorder(.white, lineWidth: 2)
                                        .frame(width: frame.width, height: frame.height)
                                        .offset(x: frame.minX, y: frame.minY)
                                        .allowsHitTesting(false)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                Text(area == nil ? "Drag over the picture to choose a part of it." : "Tap the picture to choose everything again.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Copy") { copy() }
                    Button("Save picture") { save() }.buttonStyle(.borderedProminent).foregroundStyle(Theme.ink)
                }
                .controlSize(.large)
                HStack(spacing: 12) {
                    Button("Whole page as picture") { dismiss(); store.saveWholePage(asPicture: true) }
                    Button("Whole page as PDF") { dismiss(); store.saveWholePage(asPicture: false) }
                }
            }
            .buttonStyle(.bordered)
            .padding(20)
            .tint(store.theme.tint)
            .navigationTitle("Screenshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .interactiveDismissDisabled()
        .presentationSizing(.page)
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let from = drag.startLocation, to = drag.location
                let frame = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
                let inside = frame.intersection(CGRect(origin: .zero, size: size))
                guard !inside.isNull, size.width > 0, size.height > 0, inside.width > 8, inside.height > 8 else { return area = nil }
                area = CGRect(x: inside.minX / size.width, y: inside.minY / size.height,
                              width: inside.width / size.width, height: inside.height / size.height)
            }
    }

    private var chosen: UIImage {
        guard let area, let all = image.cgImage else { return image }
        let part = CGRect(x: area.minX * CGFloat(all.width), y: area.minY * CGFloat(all.height),
                          width: area.width * CGFloat(all.width), height: area.height * CGFloat(all.height))
        return all.cropping(to: part.integral).map { UIImage(cgImage: $0) } ?? image
    }

    private func copy() {
        UIPasteboard.general.image = chosen
        dismiss()
        store.show(Notice(text: "Copied"))
    }

    private func save() {
        if let data = chosen.pngData() { store.saveFile(data, name: store.activePage?.webView.title ?? "", ending: "png") }
        dismiss()
    }
}
