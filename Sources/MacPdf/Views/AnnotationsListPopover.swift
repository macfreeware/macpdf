import SwiftUI

struct AnnotationsListPopover: View {
    @ObservedObject var tab: PDFTab
    let onDismiss: () -> Void

    var body: some View {
        let items = tab.collectAnnotations()
        // Touch revision to ensure SwiftUI updates immediately on edits
        let _ = tab.annotationsRevision

        VStack(spacing: 0) {
            HStack {
                Label("Notlar ve İşaretler (\(items.count))", systemImage: "highlighter")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "note.text")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text("Henüz not veya işaret yok")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                    Text("Araç çubuğundan İşaretle, Not veya Metin aracını seçerek belgeye ekleme yapabilirsiniz.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(22)
                .frame(width: 280)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            AnnotationSummaryRow(
                                item: item,
                                onJump: {
                                    tab.jumpToAnnotation(item)
                                    onDismiss()
                                },
                                onDelete: {
                                    tab.deleteAnnotation(item)
                                }
                            )
                        }
                    }
                    .padding(10)
                }
                .frame(width: 300, height: min(360, max(120, CGFloat(items.count) * 62 + 16)))
            }
        }
    }
}

private struct AnnotationSummaryRow: View {
    let item: AnnotationSummaryItem
    let onJump: () -> Void
    let onDelete: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color(nsColor: item.color).opacity(0.9))
                .frame(width: 5)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: item.kind.systemImage)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Text(item.kind.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Sayfa \(item.pageIndex + 1)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                Text(item.text)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            if isHovering {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Kaldır")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor).opacity(0.6))
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onJump)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
