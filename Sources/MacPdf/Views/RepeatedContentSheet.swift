import PDFKit
import SwiftUI

/// Deletes what is picked on one page from all the pages it comes back on.
struct RepeatedContentSheet: View {
    @ObservedObject var tab: PDFTab
    let request: RepeatedContentRequest
    @StateObject private var finder: RepeatedContent
    @Environment(\.dismiss) private var dismiss
    @State private var rangeText = ""
    @State private var byPlace: Bool

    init(tab: PDFTab, request: RepeatedContentRequest) {
        self.tab = tab
        self.request = request
        _finder = StateObject(wrappedValue: RepeatedContent(document: tab.document, picked: request.picked))
        _byPlace = State(initialValue: request.varies)
    }

    private var parsed: Result<[Int], PageRange.ParseError> { PageRange.parse(rangeText, pageCount: tab.pageCount) }
    private var chosen: [Int] { (try? parsed.get()) ?? [] }
    private var affected: [Int] { finder.affected(chosen, byPlace: byPlace) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "eraser.line.dashed")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tekrarlanan İçeriği Sil").font(.headline)
                    Text("Kırmızı çerçeveli alanlar bulundukları bütün sayfalardan silinir.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 18) {
                if let preview = request.preview {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 210, height: 270)
                        .shadow(radius: 2)
                }
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sayfalar").font(.callout.weight(.medium))
                        TextField("1-5, 8", text: $rangeText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        HStack(spacing: 8) {
                            Button("Tümü") { rangeText = "1-\(tab.pageCount)" }
                            if tab.pageCount > 1 { Button("İlk sayfa dışında") { rangeText = "2-" } }
                        }
                        .controlSize(.small)
                    }
                    Toggle(isOn: $byPlace) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Aynı yerdeki farklı yazıları da sil")
                            Text("Sayfa numarası gibi her sayfada değişen yazılar için.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                    status.font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Text("⌘Z ile hepsi birden geri alınır.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("İptal") { finder.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(finder.phase == .deleting)
                Button("Sil", role: .destructive) { delete() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(finder.phase != .ready || affected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .interactiveDismissDisabled(finder.phase == .deleting)
        .onAppear {
            rangeText = "1-\(tab.pageCount)"
            finder.scan()
        }
        .onDisappear { finder.cancel() }
    }

    @ViewBuilder private var status: some View {
        switch finder.phase {
        case .scanning:
            VStack(alignment: .leading, spacing: 6) {
                Text("Sayfalar taranıyor…").foregroundStyle(.secondary)
                if finder.progress > 0 { ProgressView(value: finder.progress) } else { ProgressView().progressViewStyle(.linear) }
            }
        case .deleting:
            VStack(alignment: .leading, spacing: 6) {
                Text("Siliniyor…").foregroundStyle(.secondary)
                ProgressView().progressViewStyle(.linear)
            }
        case .failed:
            Label("Bu belgenin sayfaları okunamadı.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .ready:
            if case .failure(let error) = parsed {
                Label(PageRange.message(for: error, pageCount: tab.pageCount), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if affected.isEmpty {
                Label("Seçilen sayfalarda bulunamadı.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label("\(chosen.count) sayfanın \(affected.count) tanesinde bulundu.", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func delete() {
        Task {
            guard let changes = await finder.edited(chosen, byPlace: byPlace) else { return }
            tab.applyRepeatedDeletion(changes)
            dismiss()
        }
    }
}

/// What the sheet starts from: the picked things and a picture of the page that shows them.
struct RepeatedContentRequest: Identifiable {
    let id = UUID()
    let picked: [PageDeletion]
    let varies: Bool
    let preview: NSImage?

    @MainActor
    init(picked: [PageDeletion], varies: Bool) {
        self.picked = picked
        self.varies = varies
        preview = picked.first.flatMap(Self.picture)
    }

    @MainActor
    private static func picture(of deletion: PageDeletion) -> NSImage? {
        let page = deletion.page, box = page.bounds(for: .cropBox)
        let size = page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(420 / size.width, 540 / size.height)
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: pixels))
        context.scaleBy(x: scale, y: scale)
        context.saveGState()
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        page.transform(context, for: .cropBox)
        context.setStrokeColor(NSColor.systemRed.cgColor)
        context.setFillColor(NSColor.systemRed.withAlphaComponent(0.15).cgColor)
        context.setLineWidth(1.5 / scale)
        for outline in (deletion.content?.outlines(of: deletion.elements) ?? []) + deletion.annotations.map(\.bounds) {
            let rect = outline.insetBy(dx: -2, dy: -2)
            context.fill(rect)
            context.stroke(rect)
        }
        return context.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: pixels.width / 2, height: pixels.height / 2)) }
    }
}

/// Shows the sheet for the tab in front when it asks for it.
struct RepeatedContentPresenter: View {
    @ObservedObject var tab: PDFTab

    var body: some View {
        Color.clear.sheet(item: $tab.repeatedRequest) { RepeatedContentSheet(tab: tab, request: $0) }
    }
}
