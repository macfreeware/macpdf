import SwiftUI

/// Editor for a sticky note or a text box written on the page.
struct NoteEditorView: View {
    let session: NoteEditSession
    let onSave: (NoteEditResult) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    @State private var noteText: String
    @State private var noteColor: NoteColor
    @State private var textColor: TextBoxColor
    @State private var fontSize: CGFloat
    @FocusState private var isEditorFocused: Bool

    init(
        session: NoteEditSession,
        onSave: @escaping (NoteEditResult) -> Void,
        onDelete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.session = session
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _noteText = State(initialValue: session.annotation.contents ?? "")
        _noteColor = State(initialValue: NoteColor.closest(to: session.annotation.color))
        _textColor = State(initialValue: TextBoxColor.closest(to: session.annotation.fontColor))
        _fontSize = State(initialValue: session.annotation.font?.pointSize ?? TextBoxLayout.defaultFontSize)
    }

    private var isTextBox: Bool { session.isTextBox }

    private var headerTint: Color {
        isTextBox ? Color.accentColor.opacity(0.14) : noteColor.swatchColor.opacity(0.28)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(headerTint)

            Divider()

            TextEditor(text: $noteText)
                .font(.system(size: isTextBox ? min(max(fontSize, 11), 22) : 13.5))
                .foregroundStyle(isTextBox ? textColor.swatchColor : Color.black.opacity(0.88))
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: 180)
                .background(isTextBox ? Color.white : noteColor.cardBackground)
                .focused($isEditorFocused)

            Divider()

            HStack {
                if !session.isNew {
                    Button(role: .destructive, action: onDelete) {
                        Label("Sil", systemImage: "trash")
                            .font(.system(size: 12.5))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                }

                Spacer()

                Text("⌘↩ ile kaydet")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Button("İptal", action: onCancel)
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Tamam") {
                    onSave(NoteEditResult(text: noteText, noteColor: noteColor, textColor: textColor, fontSize: fontSize))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 384)
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.24), radius: 18, x: 0, y: 8)
        .onAppear {
            isEditorFocused = true
        }
    }

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: isTextBox ? "character.textbox" : "note.text")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isTextBox ? Color.primary : Color.black.opacity(0.75))

            Group {
                if isTextBox {
                    Text("Metin Kutusu • Sayfa \(session.pageIndex + 1)")
                } else {
                    Text("Not • Sayfa \(session.pageIndex + 1)")
                }
            }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isTextBox ? Color.primary : Color.black.opacity(0.8))

            Spacer()

            if isTextBox {
                HStack(spacing: 4) {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Stepper(value: $fontSize, in: 8...48, step: 1) {
                        Text("\(Int(fontSize)) pt")
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 38, alignment: .trailing)
                    }
                    .controlSize(.small)
                    .help("Yazı boyutu")
                }
                swatches(TextBoxColor.allCases, selected: textColor, color: \.swatchColor, title: \.title) { textColor = $0 }
            } else {
                swatches(NoteColor.allCases, selected: noteColor, color: \.swatchColor, title: \.title) { noteColor = $0 }
            }
        }
    }

    private func swatches<T: Identifiable & Equatable>(_ items: [T], selected: T, color: KeyPath<T, Color>,
                                                       title: KeyPath<T, String>, pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                Button(action: { pick(item) }) {
                    Circle()
                        .fill(item[keyPath: color])
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(selected == item ? 0.65 : 0.15),
                                              lineWidth: selected == item ? 1.8 : 0.75)
                        )
                }
                .buttonStyle(.plain)
                .help(item[keyPath: title])
            }
        }
    }
}
