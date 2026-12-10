import SwiftUI
import UniformTypeIdentifiers

/// Saves chosen pages (for example "3-6, 9") as a new PDF.
struct ExportPagesSheet: View {
    @ObservedObject var tab: PDFTab
    @Environment(\.dismiss) private var dismiss
    @State private var rangeText: String = ""

    private var parsed: Result<[Int], PageRange.ParseError> {
        PageRange.parse(rangeText, pageCount: tab.pageCount)
    }

    private var pages: [Int]? {
        if case .success(let list) = parsed { return list }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sayfaları Ayrı PDF Olarak Kaydet")
                        .font(.headline)
                    Text("\(tab.title) · \(tab.pageCount) sayfa")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Sayfalar")
                    .font(.callout.weight(.medium))
                TextField("Örnek: 1-5, 8, 12-", text: $rangeText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(export)
                HStack(spacing: 8) {
                    quickButton("Bu sayfa", "\(tab.currentPageIndex + 1)")
                    quickButton("Tümü", "1-\(tab.pageCount)")
                    if tab.pageCount > 1 {
                        quickButton("Bu sayfadan sona", "\(tab.currentPageIndex + 1)-")
                    }
                }
            }

            rules

            Group {
                switch parsed {
                case .success(let list):
                    Label("\(list.count) sayfa yeni PDF'e kopyalanacak. Notlar, işaretler ve döndürmeler korunur.",
                          systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                case .failure(let error):
                    if !rangeText.trimmingCharacters(in: .whitespaces).isEmpty {
                        Label(PageRange.message(for: error, pageCount: tab.pageCount), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else {
                        Text("Sayfa numaralarını virgülle ya da boşlukla ayırın; aralık için tire kullanın.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("İptal") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Kaydet…", action: export)
                    .keyboardShortcut(.defaultAction)
                    .disabled(pages == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { rangeText = "\(tab.currentPageIndex + 1)" }
    }

    /// What can be typed, each with an example and what it gives.
    private var rules: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Yazım kuralları")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                rule("5", "Tek sayfa")
                rule("1-5", "Aralık: 1'den 5'e kadar, ikisi de dahil")
                rule("1-5, 8 10", "Birden çok parça: virgül, noktalı virgül ya da boşlukla ayırın")
                rule("12-", "12. sayfadan son sayfaya kadar")
                rule("-3", "İlk sayfadan 3. sayfaya kadar")
                rule("9-6", "Ters sıra: 9, 8, 7, 6")
            }
            Text("Sayfalar yazdığınız sırayla eklenir; iki kez yazılan sayfa bir kez alınır.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }

    private func rule(_ example: String, _ meaning: LocalizedStringKey) -> some View {
        GridRow {
            Button {
                rangeText = example
            } label: {
                Text(verbatim: example)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Örneği alana yaz")
            Text(meaning)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private func quickButton(_ title: LocalizedStringKey, _ value: String) -> some View {
        Button(title) { rangeText = value }
            .controlSize(.small)
    }

    private func export() {
        guard let pages, !pages.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Sayfaları Kaydet")
        panel.allowedContentTypes = [.pdf]
        let suffix = rangeText.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "_")
        panel.nameFieldStringValue = "\(tab.title) (\(String(localized: "sayfa")) \(suffix)).pdf"
        panel.directoryURL = tab.url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL != tab.url.standardizedFileURL else {
            NSSound.beep()
            return
        }
        if tab.exportPages(pages, to: url) {
            dismiss()
        }
    }
}
