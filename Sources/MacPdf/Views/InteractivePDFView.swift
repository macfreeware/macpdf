import AppKit
import PDFKit
import SwiftUI

final class InteractivePDFView: PDFView {
    var activeTool: AnnotationTool = .pan {
        didSet {
            if activeTool != .snapshot && activeTool != .zoom && activeTool != .erase { cancelMarquee() }
            if activeTool != .erase { objectSelection.clear() }
            window?.invalidateCursorRects(for: self)
        }
    }
    var highlightColor: HighlightColor = .yellow
    var markupStyle: MarkupStyle = .highlight

    var onScaleChanged: ((CGFloat) -> Void)?
    var onPageChanged: ((Int) -> Void)?
    var onAnnotationsAdded: (([(PDFAnnotation, PDFPage)]) -> Void)?
    var onAnnotationRemoved: ((PDFAnnotation, PDFPage) -> Void)?
    var onAnnotationColorChanged: ((PDFAnnotation, PDFPage, NSColor, NSColor) -> Void)?
    var onAnnotationMoved: ((PDFAnnotation, PDFPage, NSRect, NSRect) -> Void)?
    var onOpenNote: ((PDFAnnotation, PDFPage, Bool) -> Void)?
    var onSearchText: ((String) -> Void)?
    var onPrintRequested: (() -> Void)?
    var onStatusMessage: ((String) -> Void)?
    var onDropTargetChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    /// Called just before a jump (link, bookmark, page number), so the place being left can be remembered.
    var onWillJump: (() -> Void)?
    var onGoBack: (() -> Void)?
    var onGoForward: (() -> Void)?
    var onRotatePage: ((PDFPage, Int) -> Void)?
    var onBecameActive: (() -> Void)?
    /// Text, pictures, shapes or annotations are to be deleted from the pages.
    var onDelete: (([PageDeletion]) -> Void)?
    /// What is picked is to be deleted from every page it comes back on.
    var onDeleteEverywhere: (() -> Void)?
    private(set) lazy var objectSelection = ObjectSelection(in: self)
    /// A text box edited in place has been finished (saved, emptied or deleted).
    var onTextBoxEditFinished: ((PDFAnnotation, PDFPage, Bool, TextBoxEditor.Outcome) -> Void)?
    private(set) var textBoxEditor: TextBoxEditor?

    /// Jumps made by history navigation and position restore are not recorded again.
    var suppressJumpRecording = false

    private var contextClickPoint: NSPoint = .zero
    private var contextTargetAnnotation: (PDFAnnotation, PDFPage)?

    // Initial zoom and position, applied once the view has real bounds
    var pendingInitialZoomMode: DefaultZoomMode?
    var pendingCustomZoomPercent: Double = 100.0
    var pendingRestorePosition: ReadingPosition?

    // Left-click drag panning state
    private var panEventMonitor: Any?
    private var isLeftPanning: Bool = false
    private var didLeftPanDrag: Bool = false
    private var isSpaceKeyHeld: Bool = false
    private var didPanWhileSpaceHeld: Bool = false
    private var panStartPoint: NSPoint = .zero
    private var panLastPoint: NSPoint = .zero
    // Pressing the wheel (middle button) and dragging pans with any tool
    private var isMiddlePanning = false
    // Right button: dragging pans, a click without movement opens the context menu
    private var rightDownEvent: NSEvent?
    private var isRightPanning = false

    // Region snapshot
    private var marqueeView: NSView?
    private var marqueeStart: NSPoint?
    /// Where a text-selection drag began; MacPdf works out the selection itself while dragging.
    private var selectDragStart: (page: PDFPage, point: NSPoint)?
    private var didSelectDrag = false
    /// A double or triple click was handled here; its button release is not PDFKit's either.
    private var swallowSelectMouseUp = false

    // Moving a text box
    private var movingTextBox: (annotation: PDFAnnotation, page: PDFPage, original: NSRect, grab: NSPoint)?
    private var didMoveTextBox = false

    private var needsDragTypeCleanup = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    private func configureDefaults() {
        displayMode = .singlePageContinuous
        displayDirection = .vertical
        displaysPageBreaks = true
        pageBreakMargins = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        backgroundColor = NSColor.windowBackgroundColor
        interpolationQuality = .high
        minScaleFactor = 0.25
        maxScaleFactor = 6.0
        autoScales = false
        registerForDraggedTypes([.fileURL])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFPageChanged),
            name: .PDFViewPageChanged,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePDFScaleChanged),
            name: .PDFViewScaleChanged,
            object: self
        )
    }

    deinit {
        removePanEventMonitor()
        NotificationCenter.default.removeObserver(self)
    }

    override var document: PDFDocument? {
        didSet { needsDragTypeCleanup = true }
    }

    override var displayMode: PDFDisplayMode {
        didSet { needsDragTypeCleanup = true }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installPanEventMonitor()
        } else {
            finishTextBoxEditing()
            removePanEventMonitor()
        }
    }

    // MARK: - Text box editing in place

    func beginTextBoxEditing(_ annotation: PDFAnnotation, on page: PDFPage, isNew: Bool) {
        finishTextBoxEditing()
        let editor = TextBoxEditor(annotation: annotation, page: page, isNew: isNew, in: self)
        editor.onFinish = { [weak self, weak editor] outcome in
            guard let self, let editor else { return }
            if self.textBoxEditor === editor { self.textBoxEditor = nil }
            self.onTextBoxEditFinished?(editor.annotation, editor.page, editor.isNew, outcome)
        }
        textBoxEditor = editor
    }

    func finishTextBoxEditing() {
        textBoxEditor?.finish()
    }

    // MARK: - Reading mode

    /// Applies the night or sepia filter to the pages only; the file is never changed.
    func applyReadingMode(_ mode: ReadingMode, backdrop: NSColor) {
        // The grey around and between the pages is drawn by the scroll view, outside the filtered
        // document view, so night mode simply uses a dark grey there.
        switch mode {
        case .normal: backgroundColor = backdrop
        case .night: backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 1)
        case .sepia: backgroundColor = Self.sepiaBackdrop
        }
        guard let target = documentView else { return }
        target.wantsLayer = true
        target.layerUsesCoreImageFilters = true
        target.contentFilters = mode.filters
    }

    /// A warm grey that goes with the sepia pages, darker in dark appearance.
    private static let sepiaBackdrop = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.22, green: 0.19, blue: 0.15, alpha: 1)
            : NSColor(srgbRed: 0.80, green: 0.75, blue: 0.66, alpha: 1)
    }

    // MARK: - Event monitor (panning, ⌘ + wheel, space, mouse buttons)

    private func installPanEventMonitor() {
        guard panEventMonitor == nil else { return }
        panEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel, .keyDown, .keyUp,
                       .otherMouseDown, .otherMouseDragged, .otherMouseUp,
                       .rightMouseDown, .rightMouseDragged, .rightMouseUp]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handlePanMonitorEvent(event)
        }
    }

    private func removePanEventMonitor() {
        if let monitor = panEventMonitor {
            NSEvent.removeMonitor(monitor)
            panEventMonitor = nil
        }
        isLeftPanning = false
        didLeftPanDrag = false
        isSpaceKeyHeld = false
        isMiddlePanning = false
        rightDownEvent = nil
        isRightPanning = false
    }

    private var isMouseInside: Bool {
        guard let win = window else { return false }
        let viewPoint = convert(win.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return bounds.contains(viewPoint)
    }

    private var hasKeyFocus: Bool {
        guard let responder = window?.firstResponder as? NSView else { return false }
        return responder === self || responder.isDescendant(of: self)
    }

    /// The view (of the one or two on screen) that keyboard space and the mouse belong to.
    private func ownsEvent(_ event: NSEvent) -> Bool {
        guard let win = window, event.window === win, !isHiddenOrHasHiddenAncestor else { return false }
        return isMouseInside || hasKeyFocus
    }

    private func handlePanMonitorEvent(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .scrollWheel:
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.command),
                  let win = self.window,
                  (event.window === win || (event.window == nil && win.isKeyWindow)),
                  !self.isHiddenOrHasHiddenAncestor else {
                return event
            }
            let winPoint = win.convertPoint(fromScreen: NSEvent.mouseLocation)
            let viewPoint = self.convert(winPoint, from: nil)
            guard self.bounds.contains(viewPoint) else {
                return event
            }
            handleCommandScrollZoom(with: event, anchoredAt: viewPoint)
            return nil

        case .keyDown:
            if handleDeletionKey(event) { return nil }
            guard event.keyCode == 49, // Spacebar
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  !TextEditingUndo.isEditingText,
                  ownsEvent(event) else {
                return event
            }
            if !isSpaceKeyHeld {
                isSpaceKeyHeld = true
                didPanWhileSpaceHeld = false
                NSCursor.openHand.set()
            }
            return nil

        case .keyUp:
            guard event.keyCode == 49 && isSpaceKeyHeld else { return event }
            isSpaceKeyHeld = false
            if !didPanWhileSpaceHeld {
                // A plain press of space turns the page, as in other PDF readers.
                scrollByScreen(up: event.modifierFlags.contains(.shift))
            }
            if !isLeftPanning {
                updateCursorForCurrentTool()
            }
            return nil

        case .otherMouseDown:
            guard let win = window, event.window === win, !isHiddenOrHasHiddenAncestor,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return event }
            switch event.buttonNumber {
            case 2:
                guard let hit = win.contentView?.hitTest(event.locationInWindow),
                      hit.isDescendant(of: self), !(hit is NSScroller) else { return event }
                onBecameActive?()
                isMiddlePanning = true
                panLastPoint = event.locationInWindow
                NSCursor.closedHand.set()
                return nil
            case 3: onGoBack?(); return nil
            case 4: onGoForward?(); return nil
            default: return event
            }

        case .rightMouseDown:
            guard textBoxEditor == nil, let win = window, event.window === win, !isHiddenOrHasHiddenAncestor,
                  let hit = win.contentView?.hitTest(event.locationInWindow),
                  hit.isDescendant(of: self), !(hit is NSScroller) else { return event }
            onBecameActive?()
            rightDownEvent = event
            isRightPanning = false
            panLastPoint = event.locationInWindow
            return nil

        case .rightMouseDragged:
            guard let down = rightDownEvent else { return event }
            let here = event.locationInWindow
            if !isRightPanning {
                let start = down.locationInWindow
                guard hypot(here.x - start.x, here.y - start.y) >= 4 else { return nil }
                isRightPanning = true
            }
            panContent(fromWindowPoint: panLastPoint, toWindowPoint: here)
            panLastPoint = here
            NSCursor.closedHand.set()
            return nil

        case .rightMouseUp:
            guard let down = rightDownEvent else { return event }
            rightDownEvent = nil
            if isRightPanning {
                isRightPanning = false
                updateCursorForCurrentTool()
            } else if let menu = menu(for: down) {
                NSMenu.popUpContextMenu(menu, with: down, for: self)
            }
            return nil

        case .otherMouseDragged:
            guard isMiddlePanning else { return event }
            panContent(fromWindowPoint: panLastPoint, toWindowPoint: event.locationInWindow)
            panLastPoint = event.locationInWindow
            NSCursor.closedHand.set()
            return nil

        case .otherMouseUp:
            guard isMiddlePanning, event.buttonNumber == 2 else { return event }
            isMiddlePanning = false
            updateCursorForCurrentTool()
            return nil

        case .leftMouseDown:
            if let editor = textBoxEditor, let win = window, event.window === win {
                if editor.contains(windowPoint: event.locationInWindow) { return event }
                editor.finish()
                // A click on the page only ends the editing; elsewhere (toolbar, other pane) it goes on.
                if let hit = win.contentView?.hitTest(event.locationInWindow), hit.isDescendant(of: self) { return nil }
                return event
            }
            guard let win = self.window,
                  event.window === win,
                  !self.isHiddenOrHasHiddenAncestor,
                  let contentView = win.contentView,
                  let hitView = contentView.hitTest(event.locationInWindow),
                  hitView.isDescendant(of: self),
                  !(hitView is NSScroller) else {
                return event
            }
            onBecameActive?()

            let viewPoint = convert(event.locationInWindow, from: nil)
            let hitPage = page(for: viewPoint, nearest: false)
            let hitPagePoint = hitPage.map { convert(viewPoint, to: $0) }

            if (activeTool == .snapshot || activeTool == .zoom || activeTool == .erase) && !isSpaceKeyHeld {
                if activeTool == .erase, win.firstResponder !== self { win.makeFirstResponder(self) }
                beginMarquee(at: viewPoint)
                return nil
            }

            // Notes and text boxes are dragged to a new place; a click without dragging opens them.
            if activeTool != .markup && !isSpaceKeyHeld,
               let page = hitPage, let pt = hitPagePoint,
               let box = findMovableAnnotation(at: pt, on: page) {
                movingTextBox = (box, page, box.bounds, NSPoint(x: pt.x - box.bounds.minX, y: pt.y - box.bounds.minY))
                didMoveTextBox = false
                return nil
            }

            let shouldPan: Bool
            if activeTool == .pan || isSpaceKeyHeld {
                shouldPan = true
            } else if activeTool == .select {
                // In Select mode, clicking on text selects it; dragging on an empty area pans.
                if let page = hitPage, let pt = hitPagePoint {
                    if findEditableAnnotation(at: pt, on: page) != nil || findLinkAnnotation(at: pt, on: page) != nil {
                        shouldPan = false
                    } else {
                        // Gaps between words, lines and table cells select too; only the margins pan.
                        shouldPan = !Self.isInTextArea(pt, on: page)
                    }
                } else {
                    shouldPan = true
                }
            } else {
                shouldPan = false
            }

            // Text selection is worked out here rather than by PDFKit: its own drag stops short in some
            // tables and drags an existing selection away. A double click selects the word, a triple
            // click the line; shift-click (extend) stays with PDFKit.
            if !shouldPan, activeTool == .select || activeTool == .markup, event.clickCount >= 2,
               event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
               let page = hitPage, let pt = hitPagePoint,
               findEditableAnnotation(at: pt, on: page) == nil, findLinkAnnotation(at: pt, on: page) == nil {
                if win.firstResponder !== self { win.makeFirstResponder(self) }
                selectDragStart = nil
                let picked = Self.clickSelection(at: pt, on: page, line: event.clickCount > 2)
                setCurrentSelection(picked, animate: false)
                if activeTool == .markup { markCurrentSelectionIfAny() }
                swallowSelectMouseUp = true
                return nil
            }
            if !shouldPan, activeTool == .select || activeTool == .markup,
               event.clickCount == 1,
               event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
               let page = hitPage, let pt = hitPagePoint,
               findEditableAnnotation(at: pt, on: page) == nil, findLinkAnnotation(at: pt, on: page) == nil {
                if win.firstResponder !== self { win.makeFirstResponder(self) }
                selectDragStart = (page, pt)
                didSelectDrag = false
                clearSelection()
                return nil
            }

            guard shouldPan else { return event }

            // Make PDFView first responder so keyboard shortcuts work smoothly
            if win.firstResponder !== self {
                win.makeFirstResponder(self)
            }

            isLeftPanning = true
            didLeftPanDrag = false
            panStartPoint = event.locationInWindow
            panLastPoint = event.locationInWindow
            NSCursor.closedHand.set()
            return nil

        case .leftMouseDragged:
            if let start = selectDragStart {
                let viewPoint = convert(event.locationInWindow, from: nil)
                if let page = page(for: viewPoint, nearest: true) {
                    didSelectDrag = true
                    setCurrentSelection(Self.dragSelection(from: start.page, at: start.point,
                                                           to: page, at: convert(viewPoint, to: page)),
                                        animate: false)
                }
                documentView?.autoscroll(with: event)
                return nil
            }
            if marqueeStart != nil {
                updateMarquee(to: convert(event.locationInWindow, from: nil))
                return nil
            }
            if movingTextBox != nil {
                dragTextBox(to: convert(event.locationInWindow, from: nil))
                return nil
            }
            guard isLeftPanning else { return event }
            let curr = event.locationInWindow
            if !didLeftPanDrag {
                let dist = hypot(curr.x - panStartPoint.x, curr.y - panStartPoint.y)
                if dist >= 2.0 {
                    didLeftPanDrag = true
                }
            }
            if isSpaceKeyHeld { didPanWhileSpaceHeld = true }
            panContent(fromWindowPoint: panLastPoint, toWindowPoint: curr)
            panLastPoint = curr
            NSCursor.closedHand.set()
            return nil

        case .leftMouseUp:
            if swallowSelectMouseUp {
                swallowSelectMouseUp = false
                return nil
            }
            if selectDragStart != nil {
                selectDragStart = nil
                if didSelectDrag, activeTool == .markup { markCurrentSelectionIfAny() }
                didSelectDrag = false
                return nil
            }
            if marqueeStart != nil {
                finishMarquee(at: convert(event.locationInWindow, from: nil))
                return nil
            }
            if let moving = movingTextBox {
                movingTextBox = nil
                if didMoveTextBox {
                    onAnnotationMoved?(moving.annotation, moving.page, moving.original, moving.annotation.bounds)
                } else {
                    onOpenNote?(moving.annotation, moving.page, false)
                }
                return nil
            }
            guard isLeftPanning else { return event }
            isLeftPanning = false
            let wasClick = !didLeftPanDrag
            didLeftPanDrag = false
            updateCursorForCurrentTool()

            if wasClick {
                let viewPoint = convert(event.locationInWindow, from: nil)
                if let page = page(for: viewPoint, nearest: false) {
                    let pagePoint = convert(viewPoint, to: page)
                    if let editable = findEditableAnnotation(at: pagePoint, on: page) {
                        onOpenNote?(editable, page, false)
                    } else if let link = findLinkAnnotation(at: pagePoint, on: page) {
                        followLinkAnnotation(link)
                    }
                }
            }
            return nil

        default:
            return event
        }
    }

    /// The area a page's text covers (in page space), kept per page; nil when it has no text.
    private static let textAreaCache = NSMapTable<PDFPage, NSValue>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    /// True when a drag that starts at this point should select text rather than pan:
    /// on a character, or anywhere inside the block of text, gaps and table cells included.
    static func isInTextArea(_ pagePoint: NSPoint, on page: PDFPage) -> Bool {
        if page.characterIndex(at: pagePoint) != NSNotFound { return true }
        let area: NSRect
        if let cached = textAreaCache.object(forKey: page) {
            area = cached.rectValue
        } else {
            let box = page.bounds(for: .cropBox)
            var found = NSRect.null
            if page.numberOfCharacters > 0, let all = page.selection(for: box) {
                found = all.bounds(for: page)
            }
            area = found
            textAreaCache.setObject(NSValue(rect: found), forKey: page)
        }
        guard !area.isNull, !area.isEmpty else { return false }
        return area.insetBy(dx: -8, dy: -8).contains(pagePoint)
    }

    private func updateCursorForCurrentTool() {
        if activeTool == .pan || isSpaceKeyHeld {
            NSCursor.openHand.set()
        } else if activeTool == .zoom {
            Self.zoomCursor.set()
        } else if activeTool == .note || activeTool == .snapshot || activeTool == .textBox || activeTool == .erase {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
        window?.invalidateCursorRects(for: self)
    }

    private func findLinkAnnotation(at pagePoint: NSPoint, on page: PDFPage) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            let type = annotation.type ?? ""
            if (type == PDFAnnotationSubtype.link.rawValue || type == "Link" || type == "/Link"),
               annotation.bounds.contains(pagePoint) {
                return annotation
            }
        }
        return nil
    }

    private func followLinkAnnotation(_ annotation: PDFAnnotation) {
        if let dest = annotation.destination {
            go(to: dest)
        } else if let action = annotation.action as? PDFActionGoTo {
            go(to: action.destination)
        } else if let action = annotation.action as? PDFActionURL, let url = action.url {
            NSWorkspace.shared.open(url)
        } else if let url = annotation.url {
            NSWorkspace.shared.open(url)
        }
    }

    /// Every jump to a destination (links, bookmarks, the annotation list) goes through here.
    override func go(to destination: PDFDestination) {
        if !suppressJumpRecording { onWillJump?() }
        super.go(to: destination)
    }

    private func panContent(fromWindowPoint prev: NSPoint, toWindowPoint curr: NSPoint) {
        guard let scrollView = enclosingPDFScrollView else { return }
        let clipView = scrollView.contentView
        let pPrev = clipView.convert(prev, from: nil)
        let pCurr = clipView.convert(curr, from: nil)

        let currentOrigin = clipView.bounds.origin
        let desiredOrigin = NSPoint(
            x: currentOrigin.x + (pPrev.x - pCurr.x),
            y: currentOrigin.y + (pPrev.y - pCurr.y)
        )
        let constrainedRect = clipView.constrainBoundsRect(
            NSRect(origin: desiredOrigin, size: clipView.bounds.size)
        )
        clipView.scroll(to: constrainedRect.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    /// Scrolls by nine tenths of the visible height; in single-page layouts turns the page.
    private func scrollByScreen(up: Bool) {
        guard displayMode == .singlePageContinuous || displayMode == .twoUpContinuous,
              let scrollView = enclosingPDFScrollView else {
            if up { goToPreviousPage(nil) } else { goToNextPage(nil) }
            return
        }
        let clipView = scrollView.contentView
        let step = clipView.bounds.height * 0.9 * (up ? -1 : 1) * (clipView.isFlipped ? 1 : -1)
        let target = NSRect(origin: NSPoint(x: clipView.bounds.minX, y: clipView.bounds.minY + step), size: clipView.bounds.size)
        clipView.scroll(to: clipView.constrainBoundsRect(target).origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    @objc private func handlePDFPageChanged() {
        scheduleAnnotationSharpening()
        guard let doc = document, let page = currentPage else { return }
        let idx = doc.index(for: page)
        if idx != NSNotFound {
            onPageChanged?(idx)
        }
    }

    @objc private func handlePDFScaleChanged() {
        onScaleChanged?(scaleFactor)
        scheduleAnnotationSharpening()
    }

    // MARK: - Sharp annotations at any zoom

    /// PDFKit draws annotations added or changed after opening (text boxes, notes, markups) in
    /// layers of their own, at 1× and never again when zooming, so they blur while the page stays
    /// sharp. These layers are redrawn at the zoom shown.
    private var sharpeningScheduled = false

    func scheduleAnnotationSharpening() {
        guard !sharpeningScheduled else { return }
        sharpeningScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.sharpeningScheduled = false
            self.sharpenAnnotationLayers()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        scheduleAnnotationSharpening()
    }

    override func annotationsChanged(on page: PDFPage) {
        super.annotationsChanged(on: page)
        scheduleAnnotationSharpening()
    }

    private func sharpenAnnotationLayers() {
        guard let root = documentView?.layer else { return }
        let target = min(16, max(1, scaleFactor * (window?.backingScaleFactor ?? 2)))
        func visit(_ layer: CALayer) {
            if String(describing: type(of: layer)) == "PDFPageLayerAnnotationEffect" {
                if abs(layer.contentsScale - target) > 0.01 {
                    layer.contentsScale = target
                    layer.setNeedsDisplay()
                }
                return
            }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
    }

    /// Page layers ease to a new size by default, so after a rotation a white block shrinks
    /// into place behind the already turned content. Turns those size/position animations off
    /// and drops any that already started.
    func stopPageGeometryAnimations() {
        guard let root = documentView?.layer else { return }
        let keys = ["bounds", "position", "frame", "anchorPoint"]
        let none = Dictionary(uniqueKeysWithValues: keys.map { ($0, NSNull() as CAAction) })
        func visit(_ layer: CALayer) {
            var actions = layer.actions ?? [:]
            if actions["bounds"] == nil { actions.merge(none) { a, _ in a }; layer.actions = actions }
            keys.forEach { layer.removeAnimation(forKey: $0) }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
    }

    // MARK: - Position (session restore)

    /// The page and the point at the top-left of the view, with the zoom.
    var readingPosition: ReadingPosition? {
        guard let doc = document, let dest = currentDestination, let page = dest.page else { return nil }
        let idx = doc.index(for: page)
        guard idx != NSNotFound else { return nil }
        return ReadingPosition(pageIndex: idx, x: Double(dest.point.x), y: Double(dest.point.y), scale: Double(scaleFactor))
    }

    func restore(_ position: ReadingPosition) {
        guard let doc = document, position.pageIndex >= 0, position.pageIndex < doc.pageCount,
              let page = doc.page(at: position.pageIndex) else { return }
        autoScales = false
        scaleFactor = min(maxScaleFactor, max(minScaleFactor, CGFloat(position.scale)))
        suppressJumpRecording = true
        super.go(to: PDFDestination(page: page, at: NSPoint(x: position.x, y: position.y)))
        suppressJumpRecording = false
        onScaleChanged?(scaleFactor)
    }

    // MARK: - Cursor

    override func resetCursorRects() {
        if activeTool == .pan || isSpaceKeyHeld {
            addCursorRect(bounds, cursor: isLeftPanning ? .closedHand : .openHand)
        } else if activeTool == .zoom {
            addCursorRect(bounds, cursor: NSEvent.modifierFlags.contains(.option) ? Self.zoomOutCursor : Self.zoomCursor)
        } else if activeTool == .note || activeTool == .snapshot || activeTool == .textBox || activeTool == .erase {
            addCursorRect(bounds, cursor: .crosshair)
        } else {
            super.resetCursorRects()
        }
    }

    // MARK: - Scroll & Cmd+Wheel Zoom

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            let viewPoint = convert(event.locationInWindow, from: nil)
            handleCommandScrollZoom(with: event, anchoredAt: viewPoint)
            return
        }
        super.scrollWheel(with: event)
    }

    private func handleCommandScrollZoom(with event: NSEvent, anchoredAt viewPoint: NSPoint) {
        let rawY = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        let raw = rawY != 0 ? rawY : (event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.deltaX)
        guard abs(raw) > 0.0001 else { return }

        // Normalize so rolling wheel forward / pushing up = zoom in, rolling back = zoom out
        let normalized = event.isDirectionInvertedFromDevice ? -raw : raw

        let step: CGFloat
        if event.hasPreciseScrollingDeltas {
            step = normalized * 0.012
        } else {
            // Standard notched mouse wheel: macOS often reports 0.1 for a single gentle tick
            let dir: CGFloat = normalized > 0 ? 1.0 : -1.0
            let mag = min(0.35, max(0.14, abs(normalized) * 0.14))
            step = dir * mag
        }

        guard abs(step) > 0.0005 else { return }

        let factor = min(1.35, max(0.74, exp(step)))
        let targetScale = min(maxScaleFactor, max(minScaleFactor, scaleFactor * factor))
        guard abs(targetScale - scaleFactor) > 0.0005 else { return }

        zoomToScale(targetScale, anchoredAt: viewPoint)
    }

    func zoomToScale(_ newScale: CGFloat, anchoredAt viewPoint: NSPoint? = nil) {
        let clamped = min(maxScaleFactor, max(minScaleFactor, newScale))
        autoScales = false

        guard let anchorViewPoint = viewPoint,
              let anchorPage = page(for: anchorViewPoint, nearest: true),
              let scrollView = enclosingPDFScrollView else {
            scaleFactor = clamped
            onScaleChanged?(scaleFactor)
            return
        }

        let pagePoint = convert(anchorViewPoint, to: anchorPage)
        scaleFactor = clamped

        let newViewPoint = convert(pagePoint, from: anchorPage)
        let clipView = scrollView.contentView
        let pOld = clipView.convert(anchorViewPoint, from: self)
        let pNew = clipView.convert(newViewPoint, from: self)

        let currentOrigin = clipView.bounds.origin
        let desiredOrigin = NSPoint(
            x: currentOrigin.x + (pNew.x - pOld.x),
            y: currentOrigin.y + (pNew.y - pOld.y)
        )
        let constrainedRect = clipView.constrainBoundsRect(
            NSRect(origin: desiredOrigin, size: clipView.bounds.size)
        )
        clipView.scroll(to: constrainedRect.origin)
        scrollView.reflectScrolledClipView(clipView)
        onScaleChanged?(scaleFactor)
    }

    override func layout() {
        super.layout()
        // PDFKit's inner views register for drags themselves and would swallow dropped files.
        // They are recreated when the document or the layout changes, so the cleanup runs then.
        if needsDragTypeCleanup {
            needsDragTypeCleanup = false
            Self.unregisterSubviewDraggedTypes(in: self)
        }
        if bounds.width > 50, bounds.height > 50 {
            if let mode = pendingInitialZoomMode {
                pendingInitialZoomMode = nil
                applyZoomMode(mode, customPercent: pendingCustomZoomPercent)
            }
            if let position = pendingRestorePosition {
                pendingRestorePosition = nil
                // Once more on the next turn: PDFKit finishes sizing the document view after layout.
                restore(position)
                DispatchQueue.main.async { [weak self] in self?.restore(position) }
            }
        }
    }

    private static func unregisterSubviewDraggedTypes(in root: NSView) {
        for sub in root.subviews {
            if !sub.registeredDraggedTypes.isEmpty {
                sub.unregisterDraggedTypes()
            }
            unregisterSubviewDraggedTypes(in: sub)
        }
    }

    // MARK: - Drag & Drop PDF Files Anywhere Over PDF Area

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractDraggedPDFURLs(from: sender).isEmpty else {
            return []
        }
        onDropTargetChanged?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !extractDraggedPDFURLs(from: sender).isEmpty else {
            onDropTargetChanged?(false)
            return []
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargetChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropTargetChanged?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return !extractDraggedPDFURLs(from: sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargetChanged?(false)
        let urls = extractDraggedPDFURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func extractDraggedPDFURLs(from sender: NSDraggingInfo) -> [URL] {
        let pb = sender.draggingPasteboard
        guard let urls = pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return urls.filter { $0.pathExtension.lowercased() == "pdf" }
    }

    func applyZoomMode(_ mode: DefaultZoomMode, customPercent: Double = 100.0) {
        switch mode {
        case .actualSize:
            zoomToScale(1.0)
        case .fitPage:
            if bounds.width > 50, bounds.height > 50 {
                fitToPage()
            } else {
                pendingInitialZoomMode = .fitPage
            }
        case .fitWidth:
            if bounds.width > 50 {
                fitToWidth()
            } else {
                pendingInitialZoomMode = .fitWidth
            }
        case .custom:
            zoomToScale(CGFloat(customPercent) / 100.0)
        }
    }

    /// The page's size as shown, with its rotation.
    private func displayedSize(of page: PDFPage) -> NSSize {
        let rect = page.bounds(for: displayBox)
        return page.rotation % 180 == 0 ? rect.size : NSSize(width: rect.height, height: rect.width)
    }

    func fitToPage() {
        guard let page = currentPage ?? document?.page(at: 0) else { return }
        let size = displayedSize(of: page)
        let isTwoUp = (displayMode == .twoUp || displayMode == .twoUpContinuous)
        let effectiveWidth = isTwoUp ? (size.width * 2 + 20) : size.width
        let availW = max(200, bounds.width - 40)
        let availH = max(200, bounds.height - 40)
        let target = min(availW / max(1, effectiveWidth), availH / max(1, size.height))
        autoScales = false
        scaleFactor = min(maxScaleFactor, max(minScaleFactor, target))
        onScaleChanged?(scaleFactor)
    }

    func fitToWidth() {
        guard let page = currentPage ?? document?.page(at: 0) else { return }
        let size = displayedSize(of: page)
        let isTwoUp = (displayMode == .twoUp || displayMode == .twoUpContinuous)
        let effectiveWidth = isTwoUp ? (size.width * 2 + 20) : size.width
        let availableWidth = max(200, bounds.width - 48)
        let target = availableWidth / max(1, effectiveWidth)
        autoScales = false
        scaleFactor = min(maxScaleFactor, max(minScaleFactor, target))
        onScaleChanged?(scaleFactor)
    }

    private var enclosingPDFScrollView: NSScrollView? {
        return Self.findScrollView(in: self)
    }

    private static func findScrollView(in view: NSView) -> NSScrollView? {
        for subview in view.subviews {
            if let sv = subview as? NSScrollView {
                return sv
            }
            if let found = findScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    // MARK: - Mouse Interaction (Notes, Text Boxes, Markup)

    override func mouseDown(with event: NSEvent) {
        onBecameActive?()
        let viewPoint = convert(event.locationInWindow, from: nil)

        if let page = page(for: viewPoint, nearest: false) {
            let pagePoint = convert(viewPoint, to: page)

            // Clicking an existing note or text box opens its editor
            if let existing = findEditableAnnotation(at: pagePoint, on: page) {
                onOpenNote?(existing, page, false)
                return
            }

            switch activeTool {
            case .note:
                createNote(at: pagePoint, on: page)
                return
            case .textBox:
                createTextBox(at: pagePoint, on: page)
                return
            default:
                break
            }
        }

        super.mouseDown(with: event)
    }

    // PDFKit shows the I-beam over text; with the hand tool (or space held) the hand stays.
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if (activeTool == .pan || isSpaceKeyHeld) && !isLeftPanning {
            NSCursor.openHand.set()
        } else if activeTool == .erase, marqueeStart == nil {
            NSCursor.crosshair.set()
            objectSelection.hover(at: convert(event.locationInWindow, from: nil))
        }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)

        if activeTool == .markup { markCurrentSelectionIfAny() }
    }

    private func markCurrentSelectionIfAny() {
        if let selection = currentSelection,
           let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            markSelection(selection, color: highlightColor, style: markupStyle)
        }
    }

    // MARK: - Deleting text and objects

    /// ⌫ deletes what the Delete tool has picked, or else the selected text; Esc lets go of the picked things.
    private func handleDeletionKey(_ event: NSEvent) -> Bool {
        guard [51, 117, 53].contains(event.keyCode),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              textBoxEditor == nil, !TextEditingUndo.isEditingText, ownsEvent(event) else { return false }
        if event.keyCode == 53 {
            guard !objectSelection.isEmpty else { return false }
            objectSelection.clear()
            return true
        }
        guard !objectSelection.isEmpty || (hasKeyFocus && hasSelectedText) else { return false }
        deleteSelection()
        return true
    }

    private var hasSelectedText: Bool {
        !(currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
    }

    /// Deletes the picked things, or the selected text. Returns false when nothing is selected.
    @discardableResult
    func deleteSelection() -> Bool {
        if !objectSelection.isEmpty {
            onDelete?(objectSelection.deletions)
            return true
        }
        guard hasSelectedText, let selection = currentSelection else { return false }
        var lines: [(page: PDFPage, boxes: [NSRect])] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let box = line.bounds(for: page)
                guard !box.isEmpty, box.minX.isFinite, box.minY.isFinite else { continue }
                if let i = lines.firstIndex(where: { $0.page === page }) { lines[i].boxes.append(box) } else { lines.append((page, [box])) }
            }
        }
        let deletions = lines.compactMap { page, boxes -> PageDeletion? in
            guard let content = ObjectSelection.content(of: page) else { return nil }
            let found = content.characters(in: boxes)
            return found.isEmpty ? nil : PageDeletion(page: page, content: content, elements: found, annotations: [])
        }
        onDelete?(deletions)
        return true
    }

    // MARK: - Text selection geometry
    //
    // PDFKit keeps two numberings of a page's characters. The one behind characterIndex(at:) and
    // characterBounds(at:) follows the glyphs on the page and is reliable. The one behind
    // selection(for: NSRange) and page.string can lose the places of most characters, for example
    // in tables once an accessibility client (VoiceOver, automation tools) has read the page;
    // PDFKit's own drag, word and line selection then stop short. So characters are found by
    // their places, and selections are made from rectangles, which work either way.

    /// A character's box on the page, by the glyph numbering; nil when it has no visible place.
    private static func glyphBox(_ index: Int, on page: PDFPage) -> NSRect? {
        let r = page.characterBounds(at: index)
        guard r.width > 0, r.height > 0, r.origin.x.isFinite, r.origin.y.isFinite else { return nil }
        return r
    }

    private final class GlyphBoxes {
        let boxes: [NSRect?]
        let lineHeight: CGFloat
        init(_ boxes: [NSRect?]) {
            self.boxes = boxes
            let heights = boxes.compactMap { $0?.height }.sorted()
            lineHeight = heights.isEmpty ? 10 : heights[heights.count / 2]
        }
    }
    private static let glyphBoxCache = NSMapTable<PDFPage, GlyphBoxes>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

    private static func glyphBoxes(on page: PDFPage) -> GlyphBoxes {
        if let cached = glyphBoxCache.object(forKey: page) { return cached }
        let boxes = GlyphBoxes((0..<page.numberOfCharacters).map { glyphBox($0, on: page) })
        glyphBoxCache.setObject(boxes, forKey: page)
        return boxes
    }

    /// The character under the point, or else the nearest one, preferring the same line
    /// (glyph numbering).
    static func nearestCharacterIndex(to point: NSPoint, on page: PDFPage) -> Int? {
        let hit = page.characterIndex(at: point)
        if hit != NSNotFound, glyphBox(hit, on: page) != nil { return hit }
        let glyphs = glyphBoxes(on: page)
        var best: Int?
        var bestScore = CGFloat.greatestFiniteMagnitude
        for (i, box) in glyphs.boxes.enumerated() {
            guard let r = box, r.height <= 2 * glyphs.lineHeight else { continue }
            let dx = max(0, r.minX - point.x, point.x - r.maxX)
            let dy = max(0, r.minY - point.y, point.y - r.maxY)
            let score = dx + 4 * dy
            if score < bestScore { bestScore = score; best = i }
        }
        return best
    }

    /// The line band (bottom and top) and the character box at a point.
    private static func lineBox(at point: NSPoint, on page: PDFPage) -> NSRect {
        if let i = nearestCharacterIndex(to: point, on: page), let r = glyphBox(i, on: page) { return r }
        let h = glyphBoxes(on: page).lineHeight
        return NSRect(x: point.x, y: point.y - h / 2, width: 0, height: h)
    }

    private static func rectSelection(_ rect: NSRect, on page: PDFPage) -> PDFSelection? {
        guard rect.width > 0, rect.height > 0, let sel = page.selection(for: rect),
              let text = sel.string, !text.isEmpty else { return nil }
        return sel
    }

    /// The text between two points, whichever comes first. PDFKit's reading-order selection is
    /// used when it reaches both ends; otherwise the lines between are taken whole, as Skim does
    /// in tables: the rest of the first line, the lines between, and the start of the last one.
    static func dragSelection(from startPage: PDFPage, at startPoint: NSPoint,
                              to endPage: PDFPage, at endPoint: NSPoint) -> PDFSelection? {
        guard let doc = startPage.document else { return nil }
        var (pageA, ptA, pageB, ptB) = (startPage, startPoint, endPage, endPoint)
        let ia = doc.index(for: pageA), ib = doc.index(for: pageB)
        let boxA0 = lineBox(at: ptA, on: pageA), boxB0 = lineBox(at: ptB, on: pageB)
        // Top-to-bottom order: earlier page first; on one page the higher line (PDF y grows up).
        let swap = ia > ib || (ia == ib && (boxB0.midY > boxA0.maxY || (boxB0.midY >= boxA0.minY && ptB.x < ptA.x)))
        if swap { (pageA, ptA, pageB, ptB) = (pageB, ptB, pageA, ptA) }
        let boxA = swap ? boxB0 : boxA0, boxB = swap ? boxA0 : boxB0

        let flow = pageA === pageB
            ? pageA.selection(from: ptA, to: ptB)
            : doc.selection(from: pageA, at: ptA, to: pageB, at: ptB)
        if let flow, reaches(flow, boxA, on: pageA), reaches(flow, boxB, on: pageB) { return flow }

        // Line bands (rectangles work in every case).
        let result = PDFSelection(document: doc)
        var any = false
        func take(_ rect: NSRect, _ page: PDFPage) {
            if let sel = rectSelection(rect, on: page) { result.add(sel); any = true }
        }
        let pad: CGFloat = 1
        if pageA === pageB {
            let page = pageA, box = page.bounds(for: .cropBox)
            if boxB.maxY > boxA.minY + boxA.height / 2 {   // one line
                take(NSRect(x: min(boxA.minX, boxB.minX), y: min(boxA.minY, boxB.minY) + pad,
                            width: abs(max(boxA.maxX, boxB.maxX) - min(boxA.minX, boxB.minX)),
                            height: max(boxA.maxY, boxB.maxY) - min(boxA.minY, boxB.minY) - 2 * pad), page)
            } else {
                take(NSRect(x: boxA.minX, y: boxA.minY + pad, width: box.maxX - boxA.minX, height: boxA.height - 2 * pad), page)
                take(NSRect(x: box.minX, y: boxB.maxY, width: box.width, height: max(0, boxA.minY - boxB.maxY)), page)
                take(NSRect(x: box.minX, y: boxB.minY + pad, width: boxB.maxX - box.minX, height: boxB.height - 2 * pad), page)
            }
        } else {
            let first = pageA.bounds(for: .cropBox), last = pageB.bounds(for: .cropBox)
            take(NSRect(x: boxA.minX, y: boxA.minY + pad, width: first.maxX - boxA.minX, height: boxA.height - 2 * pad), pageA)
            take(NSRect(x: first.minX, y: first.minY, width: first.width, height: boxA.minY - first.minY), pageA)
            let from = doc.index(for: pageA) + 1, to = doc.index(for: pageB)
            if from < to {
                for i in from..<to { if let p = doc.page(at: i) { take(p.bounds(for: .cropBox), p) } }
            }
            take(NSRect(x: last.minX, y: boxB.maxY, width: last.width, height: last.maxY - boxB.maxY), pageB)
            take(NSRect(x: last.minX, y: boxB.minY + pad, width: boxB.maxX - last.minX, height: boxB.height - 2 * pad), pageB)
        }
        return any ? result : flow
    }

    /// Whether a selection covers the line of a character box on that page.
    private static func reaches(_ selection: PDFSelection, _ box: NSRect, on page: PDFPage) -> Bool {
        guard selection.pages.contains(where: { $0 === page }) else { return false }
        let b = selection.bounds(for: page)
        guard b.origin.x.isFinite, b.origin.y.isFinite, !b.isEmpty else { return false }
        return b.minY <= box.midY + 1 && b.maxY >= box.midY - 1
    }

    /// The word (or line) at a double (or triple) click, found from the characters' places and
    /// selected as a rectangle.
    static func clickSelection(at point: NSPoint, on page: PDFPage, line: Bool) -> PDFSelection? {
        guard let idx = nearestCharacterIndex(to: point, on: page), let anchor = glyphBox(idx, on: page) else { return nil }
        func onLine(_ r: NSRect) -> Bool {
            let overlap = min(r.maxY, anchor.maxY) - max(r.minY, anchor.minY)
            return overlap > 0.5 * min(r.height, anchor.height)
        }
        // The glyphs of this line, left to right (their numbering need not follow the line).
        let row = glyphBoxes(on: page).boxes.compactMap { $0 }.filter(onLine).sorted { $0.minX < $1.minX }
        guard let at = row.firstIndex(where: { $0 == anchor }) ?? row.firstIndex(where: { $0.intersects(anchor) }) else { return nil }
        // A glyph's text, read through its own box (works in every case); blanks read as "".
        func glyphText(_ r: NSRect) -> String {
            if let t = rectSelection(r.insetBy(dx: r.width * 0.1, dy: r.height * 0.1), on: page)?.string, !t.isEmpty { return t }
            // Small marks (a full stop) can miss the narrowed box; the whole box finds them.
            let t = rectSelection(r, on: page)?.string ?? ""
            return t.count == 1 ? t : ""
        }
        let wordBreaks = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:!?()[]{}\"'“”‘’<>/|"))
        func isBlank(_ r: NSRect) -> Bool { glyphText(r).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // A word ends at a blank or punctuation; a line (in a table: a cell) at a wide blank,
        // which is how column gaps come out, or at a gap with no glyph in it.
        func breaks(_ r: NSRect) -> Bool {
            if line { return r.width > 1.2 * anchor.height && isBlank(r) }
            let t = glyphText(r)
            // An unreadable very narrow glyph is a small mark such as the dot in "3.3VD", not a space.
            if t.isEmpty { return r.width >= 0.3 * anchor.height }
            return t.unicodeScalars.allSatisfy { wordBreaks.contains($0) }
        }
        if !line, breaks(anchor) { return nil }
        let maxGap = line ? anchor.height : 0.15 * anchor.height
        var lo = at, hi = at
        while lo > 0, row[lo].minX - row[lo - 1].maxX < maxGap, !breaks(row[lo - 1]) { lo -= 1 }
        while hi + 1 < row.count, row[hi + 1].minX - row[hi].maxX < maxGap, !breaks(row[hi + 1]) { hi += 1 }
        let area = row[lo...hi].reduce(NSRect.null) { $0.union($1) }
        guard let sel = rectSelection(area.insetBy(dx: 0.5, dy: area.height * 0.25), on: page) else { return nil }
        return sel
    }

    private func findEditableAnnotation(at pagePoint: NSPoint, on page: PDFPage) -> PDFAnnotation? {
        for annotation in page.annotations.reversed() {
            switch AnnotationKind(annotation) {
            case .note:
                if annotation.bounds.insetBy(dx: -4, dy: -4).contains(pagePoint) { return annotation }
            case .textBox:
                if annotation.bounds.contains(pagePoint) { return annotation }
            default:
                continue
            }
        }
        return nil
    }

    private func findMovableAnnotation(at pagePoint: NSPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first {
            let kind = AnnotationKind($0)
            return (kind == .textBox || kind == .note) && $0.shouldDisplay && $0.bounds.contains(pagePoint)
        }
    }

    private func findMarkupAnnotation(at pagePoint: NSPoint, on page: PDFPage) -> PDFAnnotation? {
        page.annotations.reversed().first {
            (AnnotationKind($0)?.isMarkup ?? false) && $0.bounds.insetBy(dx: 0, dy: -2).contains(pagePoint)
        }
    }

    // MARK: - Markup, Note and Text Box Creation

    @discardableResult
    func highlightCurrentSelection(color: HighlightColor? = nil, style: MarkupStyle? = nil) -> Bool {
        guard let selection = currentSelection,
              let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return false
        }
        markSelection(selection, color: color ?? highlightColor, style: style ?? markupStyle)
        return true
    }

    func markSelection(_ selection: PDFSelection, color: HighlightColor, style: MarkupStyle) {
        let lines = selection.selectionsByLine()
        var created: [(PDFAnnotation, PDFPage)] = []

        for lineSelection in lines {
            for page in lineSelection.pages {
                let bounds = lineSelection.bounds(for: page)
                guard bounds.width > 0.5 && bounds.height > 0.5 else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: style.subtype, withProperties: nil)
                annotation.color = color.color(for: style)
                annotation.contents = lineSelection.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                // Quad points make other PDF readers draw the mark exactly over the text.
                annotation.quadrilateralPoints = [
                    NSValue(point: NSPoint(x: 0, y: bounds.height)),
                    NSValue(point: NSPoint(x: bounds.width, y: bounds.height)),
                    NSValue(point: NSPoint(x: 0, y: 0)),
                    NSValue(point: NSPoint(x: bounds.width, y: 0))
                ]
                annotation.userName = NSFullUserName()
                annotation.modificationDate = Date()
                page.addAnnotation(annotation)
                created.append((annotation, page))
            }
        }

        if !created.isEmpty {
            clearSelection()
            onAnnotationsAdded?(created)
            switch style {
            case .highlight: onStatusMessage?(String(localized: "Metin fosforlu kalemle işaretlendi"))
            case .underline: onStatusMessage?(String(localized: "Metnin altı çizildi"))
            case .strikeOut: onStatusMessage?(String(localized: "Metnin üstü çizildi"))
            }
        }
    }

    func createNote(at pagePoint: NSPoint, on page: PDFPage, initialText: String = "") {
        let noteSize: CGFloat = 24
        let pageBounds = page.bounds(for: displayBox)
        let clampedX = min(max(pageBounds.minX + 4, pagePoint.x - noteSize / 2), pageBounds.maxX - noteSize - 4)
        let clampedY = min(max(pageBounds.minY + 4, pagePoint.y - noteSize / 2), pageBounds.maxY - noteSize - 4)
        let rect = NSRect(x: clampedX, y: clampedY, width: noteSize, height: noteSize)

        let annotation = PDFAnnotation(bounds: rect, forType: .text, withProperties: nil)
        annotation.color = NoteColor.yellow.nsColor
        annotation.iconType = .note
        annotation.contents = initialText
        annotation.userName = NSFullUserName()
        annotation.modificationDate = Date()

        // Recorded for undo only once the note is saved with text (see PDFTab.saveNoteEdit),
        // so a new note left empty disappears without a trace.
        page.addAnnotation(annotation)
        onOpenNote?(annotation, page, true)
    }

    /// A text box starts where the user clicked (its top-left corner); its size follows the text when saved.
    func createTextBox(at pagePoint: NSPoint, on page: PDFPage) {
        let font = NSFont.systemFont(ofSize: TextBoxLayout.defaultFontSize)
        let rect = TextBoxLayout.bounds(for: " ", font: font, topLeft: pagePoint, in: page.bounds(for: displayBox))
        let annotation = TextBoxAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
        annotation.font = font
        annotation.fontColor = TextBoxColor.black.nsColor
        annotation.color = .clear
        annotation.alignment = .left
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        annotation.contents = ""
        annotation.userName = NSFullUserName()
        annotation.modificationDate = Date()
        page.addAnnotation(annotation)
        onOpenNote?(annotation, page, true)
    }

    private func dragTextBox(to viewPoint: NSPoint) {
        guard let moving = movingTextBox else { return }
        let pagePoint = convert(viewPoint, to: moving.page)
        let pageBounds = moving.page.bounds(for: displayBox)
        var origin = NSPoint(x: pagePoint.x - moving.grab.x, y: pagePoint.y - moving.grab.y)
        origin.x = min(max(pageBounds.minX, origin.x), pageBounds.maxX - moving.original.width)
        origin.y = min(max(pageBounds.minY, origin.y), pageBounds.maxY - moving.original.height)
        let newRect = NSRect(origin: origin, size: moving.original.size)
        if !didMoveTextBox, hypot(newRect.minX - moving.original.minX, newRect.minY - moving.original.minY) < 2 { return }
        didMoveTextBox = true
        moving.annotation.bounds = newRect
        annotationsChanged(on: moving.page)
    }

    // MARK: - Zoom to a rectangle

    private static func magnifierCursor(_ symbol: String) -> NSCursor {
        let config = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return .crosshair }
        // The hot spot is the centre of the lens (the symbol's upper left part).
        return NSCursor(image: image, hotSpot: NSPoint(x: image.size.width * 0.42, y: image.size.height * 0.42))
    }
    static let zoomCursor = magnifierCursor("plus.magnifyingglass")
    static let zoomOutCursor = magnifierCursor("minus.magnifyingglass")

    /// Fits the framed part of the view into the window; a plain click zooms 2× (⌥: out) around the point.
    func zoom(into viewRect: NSRect, clickedAt point: NSPoint, zoomOut: Bool) {
        guard viewRect.width > 6, viewRect.height > 6 else {
            zoomToScale(scaleFactor * (zoomOut ? 0.5 : 2.0), anchoredAt: point)
            return
        }
        guard let page = page(for: NSPoint(x: viewRect.midX, y: viewRect.midY), nearest: true),
              let scrollView = enclosingPDFScrollView else { return }
        let center = convert(NSPoint(x: viewRect.midX, y: viewRect.midY), to: page)
        let visible = scrollView.contentView.bounds.size
        let factor = min(visible.width / viewRect.width, visible.height / viewRect.height)
        zoomToScale(scaleFactor * factor)
        // Bring the middle of the framed area to the middle of the window.
        let clipView = scrollView.contentView
        let target = clipView.convert(convert(center, from: page), from: self)
        let origin = NSPoint(x: target.x - clipView.bounds.width / 2, y: target.y - clipView.bounds.height / 2)
        clipView.scroll(to: clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clipView)
        onScaleChanged?(scaleFactor)
    }

    // MARK: - Region snapshot

    private func beginMarquee(at viewPoint: NSPoint) {
        cancelMarquee()
        marqueeStart = viewPoint
        let box = NSView(frame: NSRect(origin: viewPoint, size: .zero))
        box.wantsLayer = true
        box.layer?.borderColor = NSColor.controlAccentColor.cgColor
        box.layer?.borderWidth = 1.5
        box.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        addSubview(box)
        marqueeView = box
    }

    private func updateMarquee(to viewPoint: NSPoint) {
        guard let start = marqueeStart else { return }
        marqueeView?.frame = NSRect(x: min(start.x, viewPoint.x), y: min(start.y, viewPoint.y),
                                    width: abs(viewPoint.x - start.x), height: abs(viewPoint.y - start.y))
    }

    private func cancelMarquee() {
        marqueeView?.removeFromSuperview()
        marqueeView = nil
        marqueeStart = nil
    }

    private func finishMarquee(at viewPoint: NSPoint) {
        updateMarquee(to: viewPoint)
        let rect = marqueeView?.frame ?? .zero
        let start = marqueeStart ?? viewPoint
        cancelMarquee()
        if activeTool == .erase {
            let extend = !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
            if rect.width > 4 || rect.height > 4 {
                objectSelection.pick(in: rect, extend: extend)
            } else {
                objectSelection.pick(at: viewPoint, extend: extend)
            }
            if !objectSelection.isEmpty { onStatusMessage?(String(localized: "Seçileni silmek için ⌫, vazgeçmek için Esc")) }
            return
        }
        if activeTool == .zoom {
            zoom(into: rect, clickedAt: viewPoint, zoomOut: NSEvent.modifierFlags.contains(.option))
            return
        }
        guard rect.width > 4, rect.height > 4 else { return }
        guard let page = page(for: start, nearest: true),
              let image = snapshot(of: rect, on: page) else {
            onStatusMessage?(String(localized: "Seçilen alan bir sayfanın üzerinde değil"))
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            pasteboard.setData(png, forType: .png)
        }
        let px = image.representations.first.map { "\($0.pixelsWide)×\($0.pixelsHigh)" } ?? ""
        onStatusMessage?(String(localized: "Seçilen bölge panoya kopyalandı (\(px) piksel)"))
    }

    /// Renders the part of `page` under `viewRect` at 300 dpi (capped), with annotations and rotation as shown.
    func snapshot(of viewRect: NSRect, on page: PDFPage) -> NSImage? {
        let pageInView = convert(page.bounds(for: displayBox), from: page)
        let visible = viewRect.intersection(pageInView)
        guard !visible.isEmpty, pageInView.width > 0, pageInView.height > 0 else { return nil }

        let shown = displayedSize(of: page)
        let dpiScale = min(300.0 / 72.0, 9000.0 / max(shown.width, shown.height))
        let full = page.thumbnail(of: NSSize(width: shown.width * dpiScale, height: shown.height * dpiScale), for: displayBox)
        guard let cg = full.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }

        // Fractions of the page as shown; the thumbnail has the same orientation.
        let fx = (visible.minX - pageInView.minX) / pageInView.width
        let fw = visible.width / pageInView.width
        let fh = visible.height / pageInView.height
        let fyTop = isFlipped ? (visible.minY - pageInView.minY) / pageInView.height
                              : (pageInView.maxY - visible.maxY) / pageInView.height
        let crop = CGRect(x: fx * CGFloat(cg.width), y: fyTop * CGFloat(cg.height),
                          width: fw * CGFloat(cg.width), height: fh * CGFloat(cg.height)).integral
        guard let piece = cg.cropping(to: crop) else { return nil }
        let rep = NSBitmapImageRep(cgImage: piece)
        // Point size at 72 dpi keeps the image at the page's real size when pasted.
        rep.size = NSSize(width: CGFloat(piece.width) / dpiScale, height: CGFloat(piece.height) / dpiScale)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - Context Menu

    private func menuItem(_ title: String, _ action: Selector, image: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let image {
            item.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
        }
        return item
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let viewPoint = convert(event.locationInWindow, from: nil)
        contextClickPoint = viewPoint
        contextTargetAnnotation = nil

        let menu = NSMenu()
        if activeTool == .erase {
            // A right click on something not yet selected selects it.
            if !objectSelection.contains(viewPoint) { objectSelection.pick(at: viewPoint, extend: false) }
            if !objectSelection.isEmpty {
                menu.addItem(menuItem(String(localized: "Seçilenleri Sil"), #selector(contextDeleteSelection(_:)), image: "eraser"))
                if (document?.pageCount ?? 0) > 1 {
                    menu.addItem(menuItem(String(localized: "Seçilenleri Tüm Sayfalardan Sil…"), #selector(contextDeleteEverywhere(_:)), image: "eraser.line.dashed"))
                }
                menu.addItem(.separator())
            }
        }
        let selectedText = currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !selectedText.isEmpty {
            menu.addItem(menuItem(String(localized: "Kopyala"), #selector(contextCopy(_:)), image: "doc.on.doc"))

            let quickHighlight = menuItem(String(localized: "Fosforlu İşaretle (\(highlightColor.title))"),
                                          #selector(contextQuickHighlight(_:)), image: "highlighter")
            menu.addItem(quickHighlight)

            let colorMenuItem = NSMenuItem(title: String(localized: "Renk Seçerek İşaretle"), action: nil, keyEquivalent: "")
            let colorSubmenu = NSMenu()
            for color in HighlightColor.allCases {
                let item = menuItem(color.title, #selector(contextHighlightWithColor(_:)))
                item.representedObject = color.rawValue
                colorSubmenu.addItem(item)
            }
            colorMenuItem.submenu = colorSubmenu
            menu.addItem(colorMenuItem)

            menu.addItem(menuItem(String(localized: "Altını Çiz"), #selector(contextUnderline(_:)), image: "underline"))
            menu.addItem(menuItem(String(localized: "Üstünü Çiz"), #selector(contextStrikeOut(_:)), image: "strikethrough"))
            menu.addItem(menuItem(String(localized: "Seçime Not Ekle"), #selector(contextAddNoteForSelection(_:)), image: "note.text.badge.plus"))
            menu.addItem(menuItem(String(localized: "Belgede Ara"), #selector(contextSearchSelection(_:)), image: "magnifyingglass"))
            if activeTool != .erase {
                menu.addItem(menuItem(String(localized: "Seçili Metni Sil"), #selector(contextDeleteSelection(_:)), image: "eraser"))
            }
            menu.addItem(.separator())
        }

        if let page = page(for: viewPoint, nearest: false) {
            let pagePoint = convert(viewPoint, to: page)
            if let editable = findEditableAnnotation(at: pagePoint, on: page) {
                contextTargetAnnotation = (editable, page)
                let isTextBox = AnnotationKind(editable) == .textBox
                menu.addItem(menuItem(isTextBox ? String(localized: "Metin Kutusunu Düzenle") : String(localized: "Notu Düzenle"),
                                      #selector(contextEditNote(_:)), image: "pencil"))
                menu.addItem(menuItem(isTextBox ? String(localized: "Metin Kutusunu Sil") : String(localized: "Notu Sil"),
                                      #selector(contextDeleteAnnotation(_:)), image: "trash"))
                menu.addItem(.separator())
            } else if let mark = findMarkupAnnotation(at: pagePoint, on: page) {
                contextTargetAnnotation = (mark, page)

                let recolorItem = NSMenuItem(title: String(localized: "İşaret Rengini Değiştir"), action: nil, keyEquivalent: "")
                let recolorSubmenu = NSMenu()
                for color in HighlightColor.allCases {
                    let item = menuItem(color.title, #selector(contextRecolorHighlight(_:)))
                    item.representedObject = color.rawValue
                    recolorSubmenu.addItem(item)
                }
                recolorItem.submenu = recolorSubmenu
                menu.addItem(recolorItem)

                menu.addItem(menuItem(String(localized: "İşareti Kaldır"), #selector(contextDeleteAnnotation(_:)), image: "eraser"))
                menu.addItem(.separator())
            }

            menu.addItem(menuItem(String(localized: "Buraya Not Ekle"), #selector(contextAddNoteHere(_:)), image: "note.text.badge.plus"))
            menu.addItem(menuItem(String(localized: "Buraya Metin Kutusu Ekle"), #selector(contextAddTextBoxHere(_:)), image: "character.textbox"))
            menu.addItem(.separator())
            menu.addItem(menuItem(String(localized: "Sayfayı Sola Döndür"), #selector(contextRotateLeft(_:)), image: "rotate.left"))
            menu.addItem(menuItem(String(localized: "Sayfayı Sağa Döndür"), #selector(contextRotateRight(_:)), image: "rotate.right"))
            menu.addItem(.separator())
        }

        menu.addItem(menuItem(String(localized: "Yakınlaştır"), #selector(contextZoomIn(_:)), image: "plus.magnifyingglass"))
        menu.addItem(menuItem(String(localized: "Uzaklaştır"), #selector(contextZoomOut(_:)), image: "minus.magnifyingglass"))
        menu.addItem(menuItem(String(localized: "Tam Sayfayı Sığdır"), #selector(contextFitPage(_:))))
        menu.addItem(menuItem(String(localized: "Genişliğe Sığdır"), #selector(contextFitWidth(_:))))
        menu.addItem(menuItem(String(localized: "Gerçek Boyut (%100)"), #selector(contextActualSize(_:))))
        menu.addItem(.separator())
        menu.addItem(menuItem(String(localized: "Yazdır…"), #selector(contextPrint(_:)), image: "printer"))

        MenuSymbols.showAll(in: menu)
        return menu
    }

    @objc private func contextCopy(_ sender: Any?) {
        copy(sender)
        onStatusMessage?(String(localized: "Seçilen metin kopyalandı"))
    }

    @objc private func contextQuickHighlight(_ sender: Any?) {
        highlightCurrentSelection(color: highlightColor, style: .highlight)
    }

    @objc private func contextHighlightWithColor(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let color = HighlightColor(rawValue: raw) {
            highlightCurrentSelection(color: color, style: .highlight)
        }
    }

    @objc private func contextUnderline(_ sender: Any?) {
        highlightCurrentSelection(color: highlightColor, style: .underline)
    }

    @objc private func contextStrikeOut(_ sender: Any?) {
        highlightCurrentSelection(color: highlightColor, style: .strikeOut)
    }

    @objc private func contextAddNoteForSelection(_ sender: Any?) {
        guard let selection = currentSelection,
              let page = selection.pages.first else { return }
        let bounds = selection.bounds(for: page)
        let anchor = NSPoint(x: bounds.maxX + 12, y: bounds.maxY)
        let snippet = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initial = snippet.isEmpty ? "" : "\"\(snippet.prefix(120))\"\n\n"
        createNote(at: anchor, on: page, initialText: initial)
    }

    @objc private func contextSearchSelection(_ sender: Any?) {
        guard let text = currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return }
        onSearchText?(text)
    }

    @objc private func contextDeleteSelection(_ sender: Any?) { deleteSelection() }
    @objc private func contextDeleteEverywhere(_ sender: Any?) { onDeleteEverywhere?() }

    @objc private func contextAddNoteHere(_ sender: Any?) {
        guard let page = page(for: contextClickPoint, nearest: false) else { return }
        createNote(at: convert(contextClickPoint, to: page), on: page)
    }

    @objc private func contextAddTextBoxHere(_ sender: Any?) {
        guard let page = page(for: contextClickPoint, nearest: false) else { return }
        createTextBox(at: convert(contextClickPoint, to: page), on: page)
    }

    @objc private func contextRotateLeft(_ sender: Any?) {
        guard let page = page(for: contextClickPoint, nearest: true) else { return }
        onRotatePage?(page, -90)
    }

    @objc private func contextRotateRight(_ sender: Any?) {
        guard let page = page(for: contextClickPoint, nearest: true) else { return }
        onRotatePage?(page, 90)
    }

    @objc private func contextEditNote(_ sender: Any?) {
        guard let (annotation, page) = contextTargetAnnotation else { return }
        onOpenNote?(annotation, page, false)
    }

    @objc private func contextDeleteAnnotation(_ sender: Any?) {
        guard let (annotation, page) = contextTargetAnnotation else { return }
        page.removeAnnotation(annotation)
        onAnnotationRemoved?(annotation, page)
        onStatusMessage?(String(localized: "İşaret kaldırıldı"))
    }

    @objc private func contextRecolorHighlight(_ sender: NSMenuItem) {
        guard let (annotation, page) = contextTargetAnnotation,
              let raw = sender.representedObject as? String,
              let newColor = HighlightColor(rawValue: raw),
              let kind = AnnotationKind(annotation) else { return }
        let style: MarkupStyle = kind == .underline ? .underline : (kind == .strikeOut ? .strikeOut : .highlight)
        let oldColor = annotation.color
        annotation.color = newColor.color(for: style)
        onAnnotationColorChanged?(annotation, page, oldColor, annotation.color)
    }

    @objc private func contextZoomIn(_ sender: Any?) {
        zoomToScale(scaleFactor * 1.2, anchoredAt: contextClickPoint)
    }

    @objc private func contextZoomOut(_ sender: Any?) {
        zoomToScale(scaleFactor / 1.2, anchoredAt: contextClickPoint)
    }

    @objc private func contextFitPage(_ sender: Any?) {
        fitToPage()
    }

    @objc private func contextFitWidth(_ sender: Any?) {
        fitToWidth()
    }

    @objc private func contextActualSize(_ sender: Any?) {
        zoomToScale(1.0, anchoredAt: nil)
    }

    @objc private func contextPrint(_ sender: Any?) {
        onPrintRequested?()
    }
}

/// Sizes a text box to its text: up to 320 points wide, then wrapping.
enum TextBoxLayout {
    static let defaultFontSize: CGFloat = 14
    static let maxWidth: CGFloat = 320
    static let padding: CGFloat = 4

    static func bounds(for text: String, font: NSFont, topLeft: NSPoint, in pageBounds: NSRect) -> NSRect {
        let measured = (text.isEmpty ? " " : text as NSString).boundingRect(
            with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let width = ceil(max(24, measured.width) + padding * 2 + 2)
        let height = ceil(max(font.pointSize * 1.3, measured.height) + padding * 2)
        var rect = NSRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height)
        rect.origin.x = min(max(pageBounds.minX, rect.minX), pageBounds.maxX - width)
        rect.origin.y = min(max(pageBounds.minY, rect.minY), pageBounds.maxY - height)
        return rect
    }
}

/// macOS 27 hides SF Symbols in menus by default; MacPdf's context menus show them.
/// `preferredImageVisibility` (macOS 27) is not in this SDK's interface, so it is set at run time
/// where it exists (1 = visible); older systems show the images anyway.
enum MenuSymbols {
    static func showAll(in menu: NSMenu) {
        for item in menu.items {
            if item.image != nil, item.responds(to: Selector(("setPreferredImageVisibility:"))) {
                item.setValue(1, forKey: "preferredImageVisibility")
            }
            if let sub = item.submenu { showAll(in: sub) }
        }
    }
}

/// Hosts a tab's persistent `InteractivePDFView` without recreating it on tab switches.
///
/// One PDF view can be asked for by two hosts at once, for example while the dual view closes and
/// the old pane is still animating out. The host that took the view last owns it; an older host
/// never takes it back, otherwise the view would leave the window with the old pane.
struct PDFViewHost: NSViewRepresentable {
    let pdfView: InteractivePDFView

    @MainActor fileprivate static let owners = NSMapTable<InteractivePDFView, NSView>.weakToWeakObjects()

    final class Coordinator {
        weak var shown: InteractivePDFView?
    }

    /// Takes its view back when it reaches the window, in case an older host held it meanwhile.
    final class Container: NSView {
        weak var pdfView: InteractivePDFView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let pdfView, pdfView.superview !== self,
                  PDFViewHost.owners.object(forKey: pdfView) === self else { return }
            PDFViewHost.embed(pdfView, in: self)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Container {
        let container = Container()
        container.wantsLayer = true
        claim(in: container, context: context)
        return container
    }

    func updateNSView(_ container: Container, context: Context) {
        let isNewRequest = context.coordinator.shown !== pdfView
        let owner = Self.owners.object(forKey: pdfView)
        if isNewRequest || owner === container || owner == nil {
            if pdfView.superview !== container { claim(in: container, context: context) }
        }
    }

    private func claim(in container: Container, context: Context) {
        for sub in container.subviews where sub !== pdfView { sub.removeFromSuperview() }
        Self.owners.setObject(container, forKey: pdfView)
        context.coordinator.shown = pdfView
        container.pdfView = pdfView
        Self.embed(pdfView, in: container)
    }

    @MainActor static func embed(_ view: InteractivePDFView, in container: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}
