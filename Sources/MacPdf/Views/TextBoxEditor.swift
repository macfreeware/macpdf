import AppKit
import PDFKit
import SwiftUI

/// Edits a text box where it is on the page: the text is typed in place at the page's zoom, and
/// a small bar above it picks the size and color. Clicking elsewhere, Esc, ⌘↩ or Done finish.
@MainActor
final class TextBoxEditor: NSObject, NSTextViewDelegate {
    enum Outcome {
        case save(NoteEditResult)
        case delete
    }

    let annotation: PDFAnnotation
    let page: PDFPage
    let isNew: Bool
    var onFinish: ((Outcome) -> Void)?

    private weak var pdfView: PDFView?
    private let frameView = TextBoxFrameView()
    private let textView = TextBoxTextView()
    private let model: TextBoxBarModel
    private let bar: NSHostingView<TextBoxBar>
    private var finished = false
    private var scrollObserver: NSObjectProtocol?
    private var scaleObserver: NSObjectProtocol?

    init(annotation: PDFAnnotation, page: PDFPage, isNew: Bool, in pdfView: PDFView) {
        self.annotation = annotation
        self.page = page
        self.isNew = isNew
        self.pdfView = pdfView
        model = TextBoxBarModel(fontSize: annotation.font?.pointSize ?? TextBoxLayout.defaultFontSize,
                                color: TextBoxColor.closest(to: annotation.fontColor),
                                canDelete: !isNew)
        bar = NSHostingView(rootView: TextBoxBar(model: model))
        super.init()

        model.onChange = { [weak self] in self?.applyStyle() }
        model.onDone = { [weak self] in self?.finish() }
        model.onDelete = { [weak self] in self?.finish(delete: true) }

        textView.string = annotation.contents ?? ""
        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.onCommit = { [weak self] in self?.finish() }
        frameView.addSubview(textView)

        // The annotation is drawn by the editor while it is open.
        annotation.shouldDisplay = false
        pdfView.annotationsChanged(on: page)

        pdfView.addSubview(frameView)
        pdfView.addSubview(bar)
        applyStyle()
        pdfView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))

        if let clip = pdfView.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.layout() } }
        }
        scaleObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewScaleChanged, object: pdfView, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.applyStyle() } }
    }

    #if DEBUG
    func debugType(_ text: String) { textView.insertText(text, replacementRange: textView.selectedRange()) }
    func debugSetSize(_ size: CGFloat) { model.fontSize = size }
    #endif

    /// True when the click at `windowPoint` belongs to the editor itself.
    func contains(windowPoint: NSPoint) -> Bool {
        for view in [frameView, bar] as [NSView] {
            if view.bounds.contains(view.convert(windowPoint, from: nil)) { return true }
        }
        return false
    }

    func finish(delete: Bool = false) {
        guard !finished else { return }
        finished = true
        [scrollObserver, scaleObserver].compactMap { $0 }.forEach(NotificationCenter.default.removeObserver)
        frameView.removeFromSuperview()
        bar.removeFromSuperview()
        annotation.shouldDisplay = true
        pdfView?.annotationsChanged(on: page)
        if let pdfView, pdfView.window?.firstResponder === textView { pdfView.window?.makeFirstResponder(pdfView) }
        onFinish?(delete ? .delete : .save(NoteEditResult(text: textView.string, noteColor: .yellow,
                                                          textColor: model.color, fontSize: model.fontSize)))
    }

    // MARK: Layout

    func textDidChange(_ notification: Notification) { layout() }

    private func applyStyle() {
        guard let pdfView else { return }
        textView.font = NSFont.systemFont(ofSize: model.fontSize * pdfView.scaleFactor)
        textView.textColor = model.color.nsColor
        textView.insertionPointColor = model.color.nsColor
        layout()
    }

    private func layout() {
        guard let pdfView else { return }
        let scale = pdfView.scaleFactor
        let pageFont = NSFont.systemFont(ofSize: model.fontSize)
        // Leave room for the next character so the text does not wrap while typing.
        var pageRect = TextBoxLayout.bounds(for: textView.string + "W", font: pageFont,
                                            topLeft: NSPoint(x: annotation.bounds.minX, y: annotation.bounds.maxY),
                                            in: page.bounds(for: pdfView.displayBox))
        pageRect.size.width = max(pageRect.width, 60)
        let rect = pdfView.convert(pageRect, from: page).integral
        frameView.frame = rect.insetBy(dx: -2, dy: -2)
        let inset = TextBoxLayout.padding * scale
        textView.frame = frameView.bounds.insetBy(dx: 2 + inset, dy: 2 + inset * 0.5)

        let size = bar.fittingSize
        var origin = NSPoint(x: rect.minX - 8, y: 0)
        let above = pdfView.isFlipped ? rect.minY - size.height : rect.maxY
        let below = pdfView.isFlipped ? rect.maxY : rect.minY - size.height
        let fitsAbove = pdfView.isFlipped ? above >= 0 : above + size.height <= pdfView.bounds.maxY
        origin.y = fitsAbove ? above : below
        origin.x = min(max(4, origin.x), pdfView.bounds.maxX - size.width - 4)
        bar.frame = NSRect(origin: origin, size: size)
    }
}

/// Dashed outline around the text being typed.
private final class TextBoxFrameView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.55).setFill()
        bounds.fill()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}

private final class TextBoxTextView: NSTextView {
    var onCommit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let returnKey = event.keyCode == 36 || event.keyCode == 76
        if returnKey && event.modifierFlags.contains(.command) { onCommit?(); return }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCommit?() }
}

@MainActor
final class TextBoxBarModel: ObservableObject {
    @Published var fontSize: CGFloat { didSet { onChange?() } }
    @Published var color: TextBoxColor { didSet { onChange?() } }
    let canDelete: Bool
    var onChange: (() -> Void)?
    var onDone: (() -> Void)?
    var onDelete: (() -> Void)?

    init(fontSize: CGFloat, color: TextBoxColor, canDelete: Bool) {
        self.fontSize = fontSize
        self.color = color
        self.canDelete = canDelete
    }
}

struct TextBoxBar: View {
    @ObservedObject var model: TextBoxBarModel

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { model.fontSize = max(8, model.fontSize - 1) } label: {
                    Image(systemName: "textformat.size.smaller").frame(width: 20, height: 18)
                }
                Text(verbatim: "\(Int(model.fontSize))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .frame(width: 22)
                Button { model.fontSize = min(48, model.fontSize + 1) } label: {
                    Image(systemName: "textformat.size.larger").frame(width: 20, height: 18)
                }
            }
            .help("Yazı boyutu")

            Divider().frame(height: 16)

            ForEach(TextBoxColor.allCases) { color in
                Button { model.color = color } label: {
                    Circle()
                        .fill(color.swatchColor)
                        .frame(width: 13, height: 13)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(model.color == color ? 0.7 : 0.15),
                                                       lineWidth: model.color == color ? 1.8 : 0.7))
                        .padding(2)
                }
                .help(color.title)
            }

            Divider().frame(height: 16)

            if model.canDelete {
                Button { model.onDelete?() } label: {
                    Image(systemName: "trash").foregroundStyle(.red).frame(width: 20, height: 18)
                }
                .help("Metin Kutusunu Sil")
            }
            Button { model.onDone?() } label: {
                Text("Bitti").font(.system(size: 11.5, weight: .semibold))
            }
            .help("Bitti (⌘↩ ya da Esc)")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.2), radius: 5, y: 2)
        .padding(6)   // room for the shadow inside the hosting view
        .fixedSize()
    }
}

/// A text box that draws its own text as vector glyphs, so it stays sharp at any zoom
/// (PDFKit's own drawing of a FreeText annotation added at run time could blur when zoomed in).
/// It is written to the file as an ordinary FreeText annotation.
final class TextBoxAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard shouldDisplay else { return }
        let text = contents ?? ""
        guard !text.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: TextBoxLayout.defaultFontSize),
            .foregroundColor: fontColor ?? NSColor.black,
            .paragraphStyle: style,
        ]
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        if let fill = color.usingColorSpace(.sRGB), fill.alphaComponent > 0 {
            fill.setFill()
            bounds.fill()
        }
        let inner = bounds.insetBy(dx: TextBoxLayout.padding, dy: TextBoxLayout.padding)
        (text as NSString).draw(with: inner, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The same box as a `TextBoxAnnotation`; nil for boxes with rich text or a custom look from other apps.
    static func replacement(for annotation: PDFAnnotation) -> TextBoxAnnotation? {
        guard !(annotation is TextBoxAnnotation), AnnotationKind(annotation) == .textBox,
              annotation.value(forAnnotationKey: PDFAnnotationKey(rawValue: "/RC")) == nil else { return nil }
        let copy = TextBoxAnnotation(bounds: annotation.bounds, forType: .freeText, withProperties: nil)
        copy.contents = annotation.contents
        copy.font = annotation.font
        copy.fontColor = annotation.fontColor
        copy.color = annotation.color
        copy.alignment = annotation.alignment
        copy.border = annotation.border
        copy.userName = annotation.userName
        copy.modificationDate = annotation.modificationDate
        return copy
    }

    /// Swaps plain text boxes for sharp-drawing ones; the file itself is not changed.
    static func adopt(in pages: [PDFPage]) {
        for page in pages {
            for annotation in page.annotations {
                guard let copy = replacement(for: annotation) else { continue }
                page.removeAnnotation(annotation)
                page.addAnnotation(copy)
            }
        }
    }
}
