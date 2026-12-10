import PDFKit
import SwiftUI

/// Small previews of every page; click to go there. Right-click to rotate or export a page.
struct ThumbnailsView: View {
    @ObservedObject var tab: PDFTab
    let width: Double

    private var thumbWidth: CGFloat { max(80, CGFloat(width) - 56) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(0..<tab.pageCount, id: \.self) { index in
                        ThumbnailCell(tab: tab, index: index, width: thumbWidth,
                                      isCurrent: index == tab.currentPageIndex)
                            .id(index)
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .onAppear { proxy.scrollTo(tab.currentPageIndex, anchor: .center) }
            .onChange(of: tab.currentPageIndex) { _, newValue in
                withAnimation(.easeInOut(duration: 0.15)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
            }
        }
    }
}

private struct ThumbnailCell: View {
    @ObservedObject var tab: PDFTab
    let index: Int
    let width: CGFloat
    let isCurrent: Bool

    @State private var image: NSImage?

    private var cacheKey: String { "\(index)-\(tab.pagesRevision)-\(Int(width))" }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Rectangle()
                        .fill(Color.white.opacity(0.85))
                        .aspectRatio(0.72, contentMode: .fit)
                }
            }
            .frame(width: width)
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .overlay(
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(isCurrent ? Color.accentColor : Color.primary.opacity(0.12),
                                  lineWidth: isCurrent ? 3 : 0.5)
                    .padding(isCurrent ? -4 : 0)
            )

            Text(pageLabel)
                .font(.system(size: 10.5, weight: isCurrent ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(isCurrent ? Color.accentColor : Color.secondary)
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onTapGesture { tab.goToPage(index) }
        .contextMenu {
            Button { tab.goToPage(index) } label: { Label("Bu Sayfaya Git", systemImage: "arrow.right.doc.on.clipboard") }
            Divider()
            Button { rotate(-90) } label: { Label("Sola Döndür", systemImage: "rotate.left") }
            Button { rotate(90) } label: { Label("Sağa Döndür", systemImage: "rotate.right") }
            Divider()
            Button { exportThisPage() } label: { Label("Bu Sayfayı PDF Olarak Kaydet…", systemImage: "square.and.arrow.up") }
        }
        .help(String(localized: "Sayfa \(index + 1)"))
        .task(id: cacheKey) { await render() }
    }

    /// The page label printed in the document (for example "iv"), or the page number.
    private var pageLabel: String {
        if let label = tab.document.page(at: index)?.label, !label.isEmpty, label != "\(index + 1)" {
            return "\(label) (\(index + 1))"
        }
        return "\(index + 1)"
    }

    private func rotate(_ degrees: Int) {
        guard let page = tab.document.page(at: index) else { return }
        tab.rotate(page, by: degrees)
    }

    private func exportThisPage() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(tab.title) - \(String(localized: "sayfa")) \(index + 1).pdf"
        panel.directoryURL = tab.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            _ = tab.exportPages([index], to: url)
        }
    }

    @MainActor
    private func render() async {
        if let cached = tab.thumbnailCache.object(forKey: cacheKey as NSString) {
            image = cached
            return
        }
        // Give scrolling a turn before drawing; cells scrolled past are cancelled.
        await Task.yield()
        guard !Task.isCancelled, let page = tab.document.page(at: index) else { return }
        let box = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let aspect = rotated ? box.width / max(1, box.height) : box.height / max(1, box.width)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = NSSize(width: width * scale, height: width * aspect * scale)
        let rendered = page.thumbnail(of: size, for: .cropBox)
        tab.thumbnailCache.setObject(rendered, forKey: cacheKey as NSString)
        image = rendered
    }
}
