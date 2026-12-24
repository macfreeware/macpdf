import PDFKit
import SwiftUI

/// Shows what a PDF tells about itself, and lets it be changed or removed.
struct DocumentInfoSheet: View {
    @ObservedObject var tab: PDFTab
    @Environment(\.dismiss) private var dismiss
    @State private var info = DocumentInfo()
    @State private var original = DocumentInfo()
    @State private var removesEverything = false
    @State private var showsXMP = false

    private var canEdit: Bool { tab.document.allowsDocumentChanges }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Belge Bilgileri").font(.headline)
                    Text(verbatim: tab.url.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                        fields.disabled(!canEdit)
                        Divider().padding(.vertical, 4)
                        file
                    }
                    if let xmp = tab.xmpText, !removesEverything {
                        DisclosureGroup("XMP meta verisi", isExpanded: $showsXMP) {
                            ScrollView([.vertical, .horizontal]) {
                                Text(verbatim: xmp)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .fixedSize()
                                    .padding(8)
                            }
                            .frame(maxWidth: .infinity, minHeight: 140, maxHeight: 140, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
                        }
                    }
                }
                .padding(.trailing, 10)
            }
            .frame(height: 430)

            note
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Tümünü Sil", role: .destructive) {
                    info = DocumentInfo()
                    removesEverything = true
                }
                .disabled(!canEdit || removesEverything && info.isEmpty)
                Spacer()
                Button("İptal") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Uygula") {
                    tab.setDocumentInfo(info, removingEverything: removesEverything)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canEdit || info == original && !removesEverything)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear {
            info = tab.documentInfo
            original = info
        }
    }

    @ViewBuilder private var note: some View {
        if !canEdit {
            Label("Bu PDF'in izinleri bilgilerinin değiştirilmesine kapalı.", systemImage: "lock")
        } else if removesEverything {
            Label("Uygulayıp kaydettiğinizde bütün alanlar, XMP verisi ve resimlerin içindeki XMP dosyadan çıkar.",
                  systemImage: "exclamationmark.triangle")
        } else {
            Text("Boş bırakılan alanlar dosyaya yazılmaz. Değişiklikler ⌘S ile kaydedilir; o zamana kadar ⌘Z ile geri alınabilir.")
        }
    }

    private var fields: some View {
        Group {
            field("Başlık", $info.title)
            field("Yazar", $info.author)
            field("Konu", $info.subject)
            field("Anahtar kelimeler", $info.keywords)
            field("Hazırlayan uygulama", $info.creator)
            field("PDF'i üreten", $info.producer)
            date("Oluşturulma", $info.created)
            date("Değiştirilme", $info.modified)
            ForEach($info.custom) { $item in
                GridRow {
                    Text(verbatim: item.key).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    HStack(spacing: 6) {
                        TextField("", text: $item.value).textFieldStyle(.roundedBorder)
                        clearButton { info.custom.removeAll { $0.id == item.id } }
                    }
                }
            }
        }
    }

    private func field(_ title: LocalizedStringKey, _ value: Binding<String>) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            HStack(spacing: 6) {
                TextField("", text: value).textFieldStyle(.roundedBorder)
                clearButton { value.wrappedValue = "" }
                    .opacity(value.wrappedValue.isEmpty ? 0 : 1)
            }
        }
    }

    private func date(_ title: LocalizedStringKey, _ value: Binding<Date?>) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            HStack(spacing: 6) {
                if let current = value.wrappedValue {
                    DatePicker("", selection: Binding(get: { current }, set: { value.wrappedValue = $0 }))
                        .labelsHidden()
                    Spacer()
                    clearButton { value.wrappedValue = nil }
                } else {
                    Text("Yok").foregroundStyle(.tertiary)
                    Button("Ekle") { value.wrappedValue = Date() }.controlSize(.small)
                    Spacer()
                }
            }
        }
    }

    private func clearButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .help("Bu alanı sil")
    }

    private var file: some View {
        Group {
            fact("Sayfa sayısı", "\(tab.pageCount)")
            if let page = tab.document.page(at: tab.currentPageIndex) {
                fact("Bu sayfanın boyutu", Self.size(of: page))
            }
            if let bytes = try? tab.url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                fact("Dosya boyutu", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            }
            fact("PDF sürümü", "\(tab.document.majorVersion).\(tab.document.minorVersion)")
            GridRow {
                Text("Güvenlik").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                if !tab.document.isEncrypted {
                    Text("Şifresiz")
                } else if tab.canChangeContent {
                    Text("Şifreli")
                } else {
                    Text("Şifreli; düzenleme kısıtlı")
                }
            }
        }
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(verbatim: value).textSelection(.enabled)
        }
    }

    private static func size(of page: PDFPage) -> String {
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let mm = [turned ? box.height : box.width, turned ? box.width : box.height].map { Int(($0 / 72 * 25.4).rounded()) }
        return "\(mm[0]) × \(mm[1]) mm"
    }
}
