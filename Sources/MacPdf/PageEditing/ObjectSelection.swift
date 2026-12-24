import AppKit
import PDFKit

/// What is about to be deleted from one page.
struct PageDeletion {
    let page: PDFPage
    let content: PageContent?
    let elements: Set<Int>
    let annotations: [PDFAnnotation]
}

/// The things picked with the Delete tool: outlined over the pages, on any number of pages.
@MainActor
final class ObjectSelection {
    private weak var pdfView: PDFView?
    private let overlay = OutlineView()
    private var observers: [NSObjectProtocol] = []

    private struct Picked {
        var elements: Set<Int> = []
        var annotations: [PDFAnnotation] = []
        var isEmpty: Bool { elements.isEmpty && annotations.isEmpty }
    }
    private var picked: [(page: PDFPage, items: Picked)] = []
    private var hovered: (page: PDFPage, items: Picked)?

    /// Pages already read, kept as long as the page itself.
    private static let contents = NSMapTable<PDFPage, PageContent>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    init(in pdfView: PDFView) {
        self.pdfView = pdfView
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    static func content(of page: PDFPage) -> PageContent? {
        if let known = contents.object(forKey: page) { return known }
        guard let made = PageContent(page: page) else { return nil }
        contents.setObject(made, forKey: page)
        return made
    }

    var isEmpty: Bool { picked.isEmpty }

    var deletions: [PageDeletion] {
        picked.map { PageDeletion(page: $0.page, content: Self.content(of: $0.page),
                                  elements: $0.items.elements, annotations: $0.items.annotations) }
    }

    func clear() {
        picked = []
        hovered = nil
        overlay.removeFromSuperview()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    // MARK: Picking

    /// Selects what is under the point. With `extend`, adds it, or takes it out when it is selected.
    func pick(at viewPoint: NSPoint, extend: Bool) {
        hovered = nil
        let found = things(at: viewPoint)
        if !extend { picked = [] }
        if let (page, items) = found {
            let index = picked.firstIndex { $0.page === page }
            var all = index.map { picked[$0].items } ?? Picked()
            if !items.elements.isEmpty, items.elements.isSubset(of: all.elements) {
                all.elements.subtract(items.elements)
            } else {
                all.elements.formUnion(items.elements)
            }
            for annotation in items.annotations {
                if let at = all.annotations.firstIndex(of: annotation) { all.annotations.remove(at: at) } else { all.annotations.append(annotation) }
            }
            if let index { picked[index].items = all } else { picked.append((page, all)) }
            picked.removeAll { $0.items.isEmpty }
        }
        refresh()
    }

    /// Selects everything inside a frame, on every page it touches.
    func pick(in viewRect: NSRect, extend: Bool) {
        guard let pdfView else { return }
        hovered = nil
        if !extend { picked = [] }
        for page in pdfView.visiblePages {
            let rect = pdfView.convert(viewRect, to: page)
            guard rect.intersects(page.bounds(for: pdfView.displayBox)) else { continue }
            let elements = Self.content(of: page)?.elements(in: rect) ?? []
            let annotations = page.annotations.filter { Self.isDeletable($0) && rect.contains($0.bounds) }
            guard !elements.isEmpty || !annotations.isEmpty else { continue }
            if let index = picked.firstIndex(where: { $0.page === page }) {
                picked[index].items.elements.formUnion(elements)
                picked[index].items.annotations += annotations.filter { !picked[index].items.annotations.contains($0) }
            } else {
                picked.append((page, Picked(elements: elements, annotations: annotations)))
            }
        }
        refresh()
    }

    /// Selects the given things on a page.
    func pick(_ elements: Set<Int>, on page: PDFPage) {
        hovered = nil
        picked = [(page, Picked(elements: elements))]
        refresh()
    }

    /// Shows what a click here would select.
    func hover(at viewPoint: NSPoint) {
        let found = things(at: viewPoint)
        if found == nil, hovered == nil { return }
        if let found, let hovered, found.page === hovered.page, found.items.elements == hovered.items.elements,
           found.items.annotations == hovered.items.annotations { return }
        hovered = found
        refresh()
    }

    func contains(_ viewPoint: NSPoint) -> Bool {
        guard let pdfView else { return false }
        return picked.contains { entry in
            boxes(entry.page, entry.items).contains { pdfView.convert($0, from: entry.page).insetBy(dx: -3, dy: -3).contains(viewPoint) }
        }
    }

    private func things(at viewPoint: NSPoint) -> (page: PDFPage, items: Picked)? {
        guard let pdfView, let page = pdfView.page(for: viewPoint, nearest: false) else { return nil }
        let point = pdfView.convert(viewPoint, to: page)
        if let annotation = page.annotations.last(where: { Self.isDeletable($0) && $0.bounds.insetBy(dx: -1, dy: -1).contains(point) }) {
            return (page, Picked(annotations: [annotation]))
        }
        let elements = Self.content(of: page)?.elements(at: point, tolerance: 3 / max(pdfView.scaleFactor, 0.1)) ?? []
        return elements.isEmpty ? nil : (page, Picked(elements: elements))
    }

    /// Links and form fields are not things one sees as drawn on the page.
    private static func isDeletable(_ annotation: PDFAnnotation) -> Bool {
        let type = (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return annotation.shouldDisplay && !["Link", "Widget", "Popup"].contains(type)
    }

    // MARK: Drawing

    private func boxes(_ page: PDFPage, _ items: Picked) -> [CGRect] {
        (items.elements.isEmpty ? [] : Self.content(of: page)?.outlines(of: items.elements) ?? []) + items.annotations.map(\.bounds)
    }

    private func refresh() {
        guard let pdfView else { return }
        guard !picked.isEmpty || hovered != nil else { clear(); return }
        if overlay.superview !== pdfView {
            pdfView.addSubview(overlay)
            let center = NotificationCenter.default
            if let clip = pdfView.documentView?.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.layout() }
                })
            }
            observers.append(center.addObserver(forName: .PDFViewScaleChanged, object: pdfView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.layout() }
            })
        }
        layout()
    }

    private func layout() {
        guard let pdfView else { return }
        overlay.frame = pdfView.bounds
        func rects(_ page: PDFPage, _ items: Picked) -> [CGRect] {
            boxes(page, items).map { overlay.convert(pdfView.convert($0, from: page), from: pdfView).insetBy(dx: -1.5, dy: -1.5) }
                .filter { $0.intersects(overlay.bounds) }
        }
        overlay.selected = picked.flatMap { rects($0.page, $0.items) }
        overlay.hovered = hovered.map { rects($0.page, $0.items) } ?? []
        overlay.needsDisplay = true
    }

    #if DEBUG
    var debugDescription: String {
        picked.map { entry in
            let c = Self.content(of: entry.page)
            let kinds = Dictionary(grouping: entry.items.elements) { "\(c!.elements[$0].kind)" }.mapValues(\.count)
            return "\(kinds) annots \(entry.items.annotations.count) boxes \(boxes(entry.page, entry.items).map(\.integral))"
        }.joined(separator: "; ")
    }
    #endif
}

/// Draws the outlines and lets every click through to the page.
private final class OutlineView: NSView {
    var selected: [CGRect] = []
    var hovered: [CGRect] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for rect in hovered {
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            NSColor.systemRed.withAlphaComponent(0.55).setStroke()
            path.setLineDash([4, 3], count: 2, phase: 0)
            path.stroke()
        }
        // Filled as one shape, so boxes inside boxes do not add up to a solid red.
        let all = NSBezierPath()
        selected.forEach { all.appendRoundedRect($0, xRadius: 2, yRadius: 2) }
        NSColor.systemRed.withAlphaComponent(0.16).setFill()
        NSColor.systemRed.setStroke()
        all.fill()
        all.stroke()
    }
}
