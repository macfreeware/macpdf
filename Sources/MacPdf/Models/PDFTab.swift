import AppKit
import Combine
import PDFKit
import SwiftUI

enum SidebarMode: String, CaseIterable, Identifiable {
    case bookmarks, pages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bookmarks: return String(localized: "Yer İmleri")
        case .pages: return String(localized: "Sayfalar")
        }
    }
}

/// What the note / text box editor hands back.
struct NoteEditResult {
    var text: String
    var noteColor: NoteColor
    var textColor: TextBoxColor
    var fontSize: CGFloat
}

@MainActor
final class PDFTab: ObservableObject, Identifiable {
    let id = UUID()
    @Published var url: URL
    @Published var title: String
    let document: PDFDocument
    let pdfView: InteractivePDFView
    /// A second view of the same document, for the right side of the split view; made on first use.
    private(set) var secondaryView: InteractivePDFView?

    @Published var hasUnsavedChanges: Bool = false
    @Published var currentPageIndex: Int = 0
    @Published var pageCount: Int = 0
    @Published var scaleFactor: CGFloat = 1.0
    /// Changes when pages are rotated, added or removed, so thumbnails redraw.
    @Published var pagesRevision: Int = 0
    /// Page thumbnails for the sidebar, keyed by page, revision and width.
    let thumbnailCache = NSCache<NSString, NSImage>()

    // Sidebar
    @Published var bookmarks: [BookmarkItem] = []
    @Published var showSidebar: Bool = false
    @Published var sidebarMode: SidebarMode = .pages
    var hasBookmarks: Bool { !bookmarks.isEmpty }

    // Search (always visible in toolbar)
    @Published var searchQuery: String = ""
    @Published var searchResults: [PDFSelection] = []
    @Published var currentSearchIndex: Int = -1
    @Published var searchFocusTrigger: Int = 0
    @Published var highlightAllSearchMatches: Bool = true {
        didSet {
            applySearchHighlights()
        }
    }

    // Annotation tools
    @Published var activeTool: AnnotationTool = .pan {
        didSet { allViews.forEach { $0.activeTool = activeTool } }
    }
    @Published var highlightColor: HighlightColor = .yellow {
        didSet { allViews.forEach { $0.highlightColor = highlightColor } }
    }
    @Published var markupStyle: MarkupStyle = .highlight {
        didSet { allViews.forEach { $0.markupStyle = markupStyle } }
    }
    @Published var activeNoteSession: NoteEditSession?
    @Published var annotationsRevision: Int = 0

    // Undo/Redo
    let undoManager = UndoManager()
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    /// Steps of recorded changes from the opened file; `savedChangeLevel` is where the last save was.
    private var changeLevel = 0
    private var savedChangeLevel = 0

    // Back / forward after jumps
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    private var backStack: [ReadingPosition] = []
    private var forwardStack: [ReadingPosition] = []
    private static let historyLimit = 100

    // Status callback wired by AppState
    var onStatusMessage: ((String) -> Void)?
    /// The secondary view was clicked: the split view's right side becomes the active pane.
    var onSecondaryViewActivated: (() -> Void)?
    var onPrimaryViewActivated: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    var onDropTargetChanged: ((Bool) -> Void)?

    private var searchTask: Task<Void, Never>?

    private var allViews: [InteractivePDFView] { [pdfView] + (secondaryView.map { [$0] } ?? []) }

    /// True while the dual view's right pane shows this same document and is the active pane.
    /// Set by AppState; the toolbar, menus and keys then act on the second view.
    private(set) var secondaryIsActive = false

    /// The view that commands act on: the second view when its pane is active, else the main one.
    var activeView: InteractivePDFView {
        if secondaryIsActive, let secondary = secondaryView, secondary.window != nil { return secondary }
        return pdfView
    }

    func setSecondaryActive(_ active: Bool) {
        guard active != secondaryIsActive else { return }
        secondaryIsActive = active
        // The toolbar shows the zoom and page of the view it now acts on.
        let view = activeView
        scaleFactor = view.scaleFactor
        if let page = view.currentPage {
            let idx = document.index(for: page)
            if idx != NSNotFound { currentPageIndex = idx }
        }
    }

    init?(url: URL) {
        guard let doc = PDFDocument(url: url) else {
            return nil
        }
        TextBoxAnnotation.adopt(in: (0..<doc.pageCount).compactMap { doc.page(at: $0) })
        let settings = AppSettings.shared

        self.url = url
        self.title = url.deletingPathExtension().lastPathComponent
        self.document = doc
        self.pdfView = InteractivePDFView()
        self.pageCount = doc.pageCount

        self.activeTool = settings.defaultTool
        self.highlightColor = settings.defaultHighlightColor
        self.markupStyle = settings.defaultMarkupStyle
        self.highlightAllSearchMatches = settings.defaultHighlightAllSearch

        let parsedBookmarks = BookmarkItem.buildTree(from: doc.outlineRoot, document: doc)
        self.bookmarks = parsedBookmarks
        self.sidebarMode = parsedBookmarks.isEmpty ? .pages : .bookmarks
        self.showSidebar = !parsedBookmarks.isEmpty && settings.autoOpenSidebar

        configure(pdfView, primary: true, settings: settings)
        applyInitialZoom(settings)

        if settings.rememberPositions, let position = SessionStore.position(for: url),
           position.pageIndex < doc.pageCount {
            pdfView.pendingInitialZoomMode = nil
            pdfView.pendingRestorePosition = position
            currentPageIndex = position.pageIndex
        }
    }

    private func applyInitialZoom(_ settings: AppSettings) {
        pdfView.pendingCustomZoomPercent = settings.customZoomPercent
        switch settings.defaultZoomMode {
        case .actualSize:
            pdfView.autoScales = false
            pdfView.scaleFactor = 1.0
            scaleFactor = 1.0
        case .custom:
            let s = CGFloat(settings.customZoomPercent) / 100.0
            pdfView.autoScales = false
            pdfView.scaleFactor = s
            scaleFactor = s
        case .fitPage, .fitWidth:
            pdfView.pendingInitialZoomMode = settings.defaultZoomMode
        }
    }

    /// Wires a view of this document. The secondary view shares the document, the tools and
    /// the undo history, but keeps its own page and zoom.
    private func configure(_ view: InteractivePDFView, primary: Bool, settings: AppSettings) {
        view.document = document
        view.activeTool = activeTool
        view.highlightColor = highlightColor
        view.markupStyle = markupStyle
        view.displayMode = settings.displayLayout.pdfDisplayMode
        view.displaysPageBreaks = settings.showPageBreaks
        view.applyReadingMode(settings.readingMode, backdrop: settings.backdropStyle.nsColor)

        // Only the view that commands act on drives the zoom and page shown in the toolbar.
        // Layout can report these mid-update; publish them on the next turn.
        view.onScaleChanged = { [weak self, weak view] newScale in
            Task { @MainActor in
                guard let self, let view, view === self.activeView else { return }
                self.scaleFactor = newScale
            }
        }
        view.onPageChanged = { [weak self, weak view] newIndex in
            Task { @MainActor in
                guard let self, let view, view === self.activeView else { return }
                self.currentPageIndex = newIndex
            }
        }
        if primary {
            view.onBecameActive = { [weak self] in
                MainActor.assumeIsolated { self?.onPrimaryViewActivated?() }
            }
        } else {
            view.onBecameActive = { [weak self] in
                MainActor.assumeIsolated { self?.onSecondaryViewActivated?() }
            }
        }

        view.onAnnotationsAdded = { [weak self] items in
            MainActor.assumeIsolated { self?.registerAddedAnnotations(items) }
        }
        view.onAnnotationRemoved = { [weak self] annotation, page in
            MainActor.assumeIsolated { self?.registerRemovedAnnotation(annotation, on: page) }
        }
        view.onAnnotationColorChanged = { [weak self] annotation, page, oldColor, newColor in
            MainActor.assumeIsolated { self?.registerColorChange(annotation, on: page, oldColor: oldColor, newColor: newColor) }
        }
        view.onAnnotationMoved = { [weak self] annotation, page, oldRect, newRect in
            MainActor.assumeIsolated { self?.registerMove(annotation, on: page, from: oldRect, to: newRect) }
        }
        view.onOpenNote = { [weak self, weak view] annotation, page, isNew in
            MainActor.assumeIsolated {
                guard let self else { return }
                if AnnotationKind(annotation) == .textBox, let view {
                    view.beginTextBoxEditing(annotation, on: page, isNew: isNew)
                    return
                }
                let pIdx = self.document.index(for: page)
                self.activeNoteSession = NoteEditSession(
                    annotation: annotation,
                    page: page,
                    pageIndex: pIdx == NSNotFound ? 0 : pIdx,
                    isNew: isNew
                )
            }
        }
        view.onTextBoxEditFinished = { [weak self] annotation, page, isNew, outcome in
            MainActor.assumeIsolated {
                guard let self else { return }
                let pIdx = self.document.index(for: page)
                let session = NoteEditSession(annotation: annotation, page: page,
                                              pageIndex: pIdx == NSNotFound ? 0 : pIdx, isNew: isNew)
                switch outcome {
                case .save(let result): self.saveNoteEdit(session: session, result: result)
                case .delete: self.deleteNote(session: session)
                }
            }
        }
        view.onSearchText = { [weak self] query in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.searchQuery = query
                self.searchFocusTrigger += 1
                self.performSearch(query: query)
            }
        }
        view.onPrintRequested = { [weak self] in
            MainActor.assumeIsolated { self?.printDocument() }
        }
        view.onStatusMessage = { [weak self] message in
            MainActor.assumeIsolated { self?.onStatusMessage?(message) }
        }
        view.onRotatePage = { [weak self] page, degrees in
            MainActor.assumeIsolated { self?.rotate(page, by: degrees) }
        }
        view.onDelete = { [weak self] deletions in
            MainActor.assumeIsolated { self?.delete(deletions) }
        }
        view.onDeleteEverywhere = { [weak self] in
            MainActor.assumeIsolated { self?.deleteRepeatedContent() }
        }
        view.onWillJump = { [weak self, weak view] in
            MainActor.assumeIsolated {
                guard let self, let view, view === self.activeView else { return }
                self.recordJump()
            }
        }
        view.onGoBack = { [weak self] in MainActor.assumeIsolated { self?.goBack() } }
        view.onGoForward = { [weak self] in MainActor.assumeIsolated { self?.goForward() } }
        view.onDropTargetChanged = { [weak self] targeted in
            MainActor.assumeIsolated { self?.onDropTargetChanged?(targeted) }
        }
        view.onFilesDropped = { [weak self] urls in
            MainActor.assumeIsolated { self?.onFilesDropped?(urls) }
        }
    }

    /// The view for the right side of the split view, opened at the same page as the main one.
    func makeSecondaryView() -> InteractivePDFView {
        if let existing = secondaryView { return existing }
        let view = InteractivePDFView()
        secondaryView = view
        configure(view, primary: false, settings: AppSettings.shared)
        if let position = pdfView.readingPosition {
            view.pendingRestorePosition = position
        }
        return view
    }

    // MARK: - Navigation & Zoom

    /// Goes to a page and remembers where the reader was, for ⌘[.
    func goToPage(_ index: Int, recordHistory: Bool = true) {
        guard index >= 0 && index < document.pageCount,
              let page = document.page(at: index) else { return }
        if recordHistory && index != currentPageIndex { recordJump() }
        activeView.go(to: page)
        currentPageIndex = index
    }

    func nextPage() {
        goToPage(currentPageIndex + 1, recordHistory: false)
    }

    func previousPage() {
        goToPage(currentPageIndex - 1, recordHistory: false)
    }

    func goToBookmark(_ item: BookmarkItem) {
        if let dest = item.outline.destination {
            activeView.go(to: dest)
        } else if let action = item.outline.action as? PDFActionGoTo {
            activeView.go(to: action.destination)
        } else if let pageNum = item.pageNumber {
            goToPage(pageNum - 1)
        }
    }

    /// Remembers the current place before a jump; the forward list is dropped.
    func recordJump() {
        guard AppSettings.shared.keepJumpHistory, let here = activeView.readingPosition else { return }
        if let last = backStack.last, Self.isSamePlace(last, here) { return }
        backStack.append(here)
        if backStack.count > Self.historyLimit { backStack.removeFirst() }
        forwardStack.removeAll()
        syncHistoryState()
    }

    func goBack() {
        guard let target = backStack.popLast() else { return }
        if let here = activeView.readingPosition { forwardStack.append(here) }
        jump(to: target)
    }

    func goForward() {
        guard let target = forwardStack.popLast() else { return }
        if let here = activeView.readingPosition { backStack.append(here) }
        jump(to: target)
    }

    private func jump(to position: ReadingPosition) {
        guard position.pageIndex < document.pageCount, let page = document.page(at: position.pageIndex) else {
            syncHistoryState()
            return
        }
        activeView.suppressJumpRecording = true
        activeView.go(to: PDFDestination(page: page, at: NSPoint(x: position.x, y: position.y)))
        activeView.suppressJumpRecording = false
        currentPageIndex = position.pageIndex
        syncHistoryState()
    }

    func clearJumpHistory() {
        backStack.removeAll()
        forwardStack.removeAll()
        syncHistoryState()
    }

    private func syncHistoryState() {
        canGoBack = !backStack.isEmpty
        canGoForward = !forwardStack.isEmpty
    }

    private static func isSamePlace(_ a: ReadingPosition, _ b: ReadingPosition) -> Bool {
        a.pageIndex == b.pageIndex && abs(a.y - b.y) < 60
    }

    func zoomIn() {
        activeView.zoomToScale(activeView.scaleFactor * 1.2)
    }

    func zoomOut() {
        activeView.zoomToScale(activeView.scaleFactor / 1.2)
    }

    func zoomActualSize() {
        activeView.zoomToScale(1.0)
    }

    func fitPage() {
        activeView.fitToPage()
    }

    func fitWidth() {
        activeView.fitToWidth()
    }

    func applySettings(_ settings: AppSettings, applyZoom: Bool) {
        for view in allViews {
            view.displayMode = settings.displayLayout.pdfDisplayMode
            view.displaysPageBreaks = settings.showPageBreaks
            view.applyReadingMode(settings.readingMode, backdrop: settings.backdropStyle.nsColor)
        }
        if applyZoom {
            pdfView.pendingCustomZoomPercent = settings.customZoomPercent
            pdfView.applyZoomMode(settings.defaultZoomMode, customPercent: settings.customZoomPercent)
            scaleFactor = activeView.scaleFactor
        }
    }

    /// The document view is replaced when the layout changes; the reading filter goes with it.
    func reapplyReadingMode() {
        let settings = AppSettings.shared
        allViews.forEach { $0.applyReadingMode(settings.readingMode, backdrop: settings.backdropStyle.nsColor) }
    }

    func toggleSidebar() {
        showSidebar.toggle()
    }

    func showSidebar(_ mode: SidebarMode) {
        sidebarMode = mode
        showSidebar = true
    }

    /// Saved for the next visit to this file.
    var readingPosition: ReadingPosition? { pdfView.readingPosition }

    func rememberPosition() {
        guard AppSettings.shared.rememberPositions, let position = readingPosition else { return }
        SessionStore.savePosition(position, for: url)
    }

    // MARK: - Search

    func openSearch() {
        searchFocusTrigger += 1
        if !searchQuery.isEmpty {
            performSearch(query: searchQuery)
        }
    }

    func clearSearch() {
        searchQuery = ""
        clearSearchHighlights()
        allViews.forEach { $0.clearSelection() }
    }

    func clearSearchHighlights() {
        searchTask?.cancel()
        stopDocumentFind()
        searchResults = []
        currentSearchIndex = -1
        allViews.forEach { $0.highlightedSelections = nil }
    }

    /// Searches in the background with PDFKit's own find, so large documents never freeze the window.
    /// Matches arrive one by one; the list is published in batches.
    func performSearch(query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearchHighlights()
            return
        }

        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self else { return }
            self.startDocumentFind(trimmed)
        }
    }

    private var findObservers: [NSObjectProtocol] = []
    private var pendingMatches: [PDFSelection] = []
    private var findFlushScheduled = false

    private func startDocumentFind(_ text: String) {
        stopDocumentFind()
        searchResults = []
        currentSearchIndex = -1
        allViews.forEach { $0.highlightedSelections = nil }

        let center = NotificationCenter.default
        findObservers.append(center.addObserver(forName: .PDFDocumentDidFindMatch, object: document, queue: .main) { [weak self] note in
            guard let match = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection else { return }
            MainActor.assumeIsolated { self?.collectMatch(match) }
        })
        findObservers.append(center.addObserver(forName: .PDFDocumentDidEndFind, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushMatches()
                self?.removeFindObservers()
            }
        })
        document.beginFindString(text, withOptions: [.caseInsensitive, .diacriticInsensitive])
    }

    private func collectMatch(_ match: PDFSelection) {
        pendingMatches.append(match)
        // Show the first hit at once, then refresh the list a few times a second.
        if searchResults.isEmpty {
            flushMatches()
        } else if !findFlushScheduled {
            findFlushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated { self?.flushMatches() }
            }
        }
    }

    private func flushMatches() {
        findFlushScheduled = false
        guard !pendingMatches.isEmpty else { return }
        let wasEmpty = searchResults.isEmpty
        searchResults.append(contentsOf: pendingMatches)
        pendingMatches.removeAll()
        if wasEmpty {
            currentSearchIndex = 0
            focusCurrentSearchMatch()
        } else {
            applySearchHighlights()
        }
    }

    private func stopDocumentFind() {
        if document.isFinding { document.cancelFindString() }
        removeFindObservers()
        pendingMatches.removeAll()
        findFlushScheduled = false
    }

    private func removeFindObservers() {
        findObservers.forEach(NotificationCenter.default.removeObserver)
        findObservers.removeAll()
    }

    func applySearchHighlights() {
        guard !searchResults.isEmpty else {
            allViews.forEach { $0.highlightedSelections = nil }
            return
        }
        if highlightAllSearchMatches {
            for (idx, match) in searchResults.enumerated() {
                if idx == currentSearchIndex {
                    match.color = NSColor.systemOrange.withAlphaComponent(0.65)
                } else {
                    match.color = NSColor.systemYellow.withAlphaComponent(0.50)
                }
            }
            allViews.forEach { $0.highlightedSelections = searchResults }
        } else {
            allViews.forEach { $0.highlightedSelections = nil }
        }
    }

    func nextSearchResult() {
        guard !searchResults.isEmpty else { return }
        currentSearchIndex = (currentSearchIndex + 1) % searchResults.count
        focusCurrentSearchMatch()
    }

    func previousSearchResult() {
        guard !searchResults.isEmpty else { return }
        currentSearchIndex = (currentSearchIndex - 1 + searchResults.count) % searchResults.count
        focusCurrentSearchMatch()
    }

    private func focusCurrentSearchMatch() {
        guard currentSearchIndex >= 0 && currentSearchIndex < searchResults.count else { return }
        applySearchHighlights()
        let match = searchResults[currentSearchIndex]
        activeView.setCurrentSelection(match, animate: true)
        activeView.go(to: match)
    }

    // MARK: - Pages: rotate, export, append

    func rotateCurrentPage(by degrees: Int) {
        guard let page = document.page(at: currentPageIndex) else { return }
        rotate(page, by: degrees)
    }

    /// Turns a page by ±90°; undoable, and kept in the file when saved.
    func rotate(_ page: PDFPage, by degrees: Int) {
        // Without this, Core Animation eases the page layers to their new size and a white
        // block shrinks into place for a moment after the content has already turned.
        allViews.forEach { $0.stopPageGeometryAnimations() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
        allViews.forEach {
            $0.layoutDocumentView()
            $0.documentView?.layoutSubtreeIfNeeded()
        }
        CATransaction.commit()
        // PDFKit may finish the layout on the next pass, with layers it has just made.
        DispatchQueue.main.async { [weak self] in
            self?.allViews.forEach { $0.stopPageGeometryAnimations() }
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.rotate(page, by: -degrees)
        }
        pagesRevision += 1
        refreshAnnotationsState(markDirty: true)
        if !undoManager.isUndoing && !undoManager.isRedoing {
            let number = document.index(for: page) + 1
            onStatusMessage?(degrees < 0 ? String(localized: "\(number). sayfa sola döndürüldü")
                                         : String(localized: "\(number). sayfa sağa döndürüldü"))
        }
    }

    /// Writes the given pages (0-based) to a new PDF file, with their annotations and rotation.
    func exportPages(_ indices: [Int], to destination: URL) -> Bool {
        let output = PDFDocument()
        for (n, index) in indices.enumerated() {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
            output.insert(page, at: n)
        }
        guard output.pageCount > 0 else { return false }
        if let info = document.documentAttributes {
            output.documentAttributes = info
        }
        guard output.write(to: destination) else {
            presentError(message: String(localized: "Sayfalar dışa aktarılamadı."), detail: destination.path)
            return false
        }
        _ = writeInfo(to: destination)
        onStatusMessage?(String(localized: "\(output.pageCount) sayfa kaydedildi: \(destination.lastPathComponent)"))
        return true
    }

    /// Adds every page of another PDF at the end of this one. Undoable; saved with ⌘S.
    func appendDocument(from source: URL) {
        guard let other = PDFDocument(url: source) else {
            presentError(message: String(localized: "PDF açılamadı."), detail: source.path)
            return
        }
        if other.isLocked {
            presentError(message: String(localized: "Bu PDF parola korumalı; eklenemedi."), detail: source.path)
            return
        }
        var added: [PDFPage] = []
        for i in 0..<other.pageCount {
            guard let page = other.page(at: i)?.copy() as? PDFPage else { continue }
            added.append(page)
        }
        guard !added.isEmpty else { return }
        TextBoxAnnotation.adopt(in: added)
        insertPages(added, at: document.pageCount)
        onStatusMessage?(String(localized: "\(added.count) sayfa eklendi: \(source.lastPathComponent)"))
    }

    private func insertPages(_ pages: [PDFPage], at start: Int) {
        for (n, page) in pages.enumerated() {
            document.insert(page, at: start + n)
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.removePages(pages)
        }
        pagesChanged()
    }

    private func removePages(_ pages: [PDFPage]) {
        guard let first = pages.first else { return }
        let start = document.index(for: first)
        guard start != NSNotFound else { return }
        for page in pages.reversed() {
            let idx = document.index(for: page)
            if idx != NSNotFound { document.removePage(at: idx) }
        }
        undoManager.registerUndo(withTarget: self) { target in
            target.insertPages(pages, at: start)
        }
        pagesChanged()
    }

    // MARK: - Document information

    private var xmpPolicy = XMPPolicy.keep

    var canChangeContent: Bool { document.allowsDocumentChanges && document.allowsDocumentAssembly }

    /// The XMP packet as it will be saved: none once the information was edited.
    var xmpText: String? {
        guard xmpPolicy == .keep, let data = DocumentInfo.xmp(of: document) else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var documentInfo: DocumentInfo {
        var info = DocumentInfo(attributes: document.documentAttributes ?? [:])
        if xmpPolicy == .keep, let xmp = DocumentInfo.xmp(of: document) { info.fill(fromXMP: xmp) }
        return info
    }

    /// Changes the document's information; undoable, written with the next save.
    func setDocumentInfo(_ info: DocumentInfo, removingEverything: Bool) {
        let policy: XMPPolicy = removingEverything || xmpPolicy == .dropAll ? .dropAll : .dropDocument
        apply(attributes: info.attributes, xmp: policy)
        onStatusMessage?(info.isEmpty ? String(localized: "Belge bilgileri silindi • Dosyaya yazmak için ⌘S")
                                      : String(localized: "Belge bilgileri değişti • Dosyaya yazmak için ⌘S"))
    }

    private func apply(attributes: [AnyHashable: Any], xmp: XMPPolicy) {
        let oldAttributes = document.documentAttributes ?? [:], oldPolicy = xmpPolicy
        document.documentAttributes = attributes
        xmpPolicy = xmp
        undoManager.registerUndo(withTarget: self) { target in
            target.apply(attributes: oldAttributes, xmp: oldPolicy)
        }
        refreshAnnotationsState(markDirty: true)
    }

    /// Puts the edited information into a file PDFKit has just written.
    private func writeInfo(to url: URL) -> Bool {
        guard xmpPolicy != .keep else { return true }
        guard let data = try? Data(contentsOf: url),
              let clean = PDFObjectFile.rewritingInfo(in: data, attributes: document.documentAttributes ?? [:],
                                                      allXMP: xmpPolicy == .dropAll) else { return false }
        return (try? clean.write(to: url)) != nil
    }

    // MARK: - Deleting text, pictures and shapes

    /// Deletes what is selected in the active view: things picked with the Delete tool, or text.
    func deleteSelection() {
        if !activeSelectionView.deleteSelection() {
            activeTool = .erase
            onStatusMessage?(AnnotationTool.erase.hint)
        }
    }

    /// Opens the sheet that deletes what is picked from every page it comes back on. With nothing
    /// picked, the header and footer of the current page are looked for.
    @Published var repeatedRequest: RepeatedContentRequest?

    func deleteRepeatedContent() {
        commitPendingEdits()
        guard canChangeContent else { presentRestricted(); return }
        let view = activeView
        var varies = false
        if view.objectSelection.isEmpty {
            guard let page = view.currentPage,
                  let found = RepeatedContent.marginContent(of: document.index(for: page), in: document) else {
                activeTool = .erase
                onStatusMessage?(String(localized: "Bu sayfada tekrarlanan üst/alt bilgi bulunamadı • Sil aracıyla seçip yeniden deneyin"))
                return
            }
            activeTool = .erase
            view.objectSelection.pick(found.elements, on: page)
            varies = found.varies
        }
        repeatedRequest = RepeatedContentRequest(picked: view.objectSelection.deletions, varies: varies)
    }

    func applyRepeatedDeletion(_ changes: [PageChange]) {
        guard !changes.isEmpty else { return }
        apply(changes, undoing: false)
        onStatusMessage?(String(localized: "\(changes.count) sayfadan silindi • Geri almak için ⌘Z, dosyaya yazmak için ⌘S"))
    }

    private func presentRestricted() {
        presentError(message: String(localized: "Bu PDF'in izinleri içeriğinin değiştirilmesine kapalı."),
                     detail: String(localized: "Belgeyi hazırlayan kişi düzenlemeyi kısıtlamış; yazı ve resimler silinemez."))
    }

    private func delete(_ deletions: [PageDeletion]) {
        commitPendingEdits()
        let touchesPages = deletions.contains { !$0.elements.isEmpty }
        if touchesPages, !canChangeContent {
            presentRestricted()
            return
        }
        // Text over a scanned page is an unseen layer: deleting it would change nothing in view.
        if touchesPages, deletions.allSatisfy({ d in
            d.annotations.isEmpty && d.elements.allSatisfy { d.content?.elements[$0].isInvisible ?? false }
        }) {
            onStatusMessage?(String(localized: "Bu yazı taranmış bir resmin parçası; ayrı olarak silinemez"))
            return
        }
        var changes: [PageChange] = []
        for deletion in deletions {
            if deletion.elements.isEmpty {
                guard !deletion.annotations.isEmpty else { continue }
                changes.append(PageChange(old: deletion.page, new: deletion.page, removed: deletion.annotations))
            } else if let page = deletion.content?.page(removing: deletion.elements) {
                changes.append(PageChange(old: deletion.page, new: page, removed: deletion.annotations))
            } else {
                changes = []
                break
            }
        }
        guard !changes.isEmpty else {
            onStatusMessage?(String(localized: "Seçilen içerik bu sayfadan silinemedi"))
            return
        }
        apply(changes, undoing: false)
        onStatusMessage?(String(localized: "Silindi • Geri almak için ⌘Z, dosyaya yazmak için ⌘S"))
    }

    private func apply(_ changes: [PageChange], undoing: Bool) {
        allViews.forEach { $0.objectSelection.clear(); $0.clearSelection() }
        // Found matches point at the page that goes away.
        let swapped = changes.filter { $0.old !== $0.new }
        if !swapped.isEmpty { clearSearchHighlights() }
        if !undoing { changes.forEach { $0.removed.forEach($0.old.removeAnnotation) } }
        replace(swapped.map { undoing ? ($0.new, $0.old) : ($0.old, $0.new) })
        if undoing { changes.forEach { $0.removed.forEach($0.old.addAnnotation) } }
        changes.forEach { redraw(undoing ? $0.old : $0.new) }
        undoManager.registerUndo(withTarget: self) { target in
            target.apply(changes, undoing: !undoing)
        }
        if swapped.isEmpty { refreshAnnotationsState(markDirty: true) } else { pagesChanged() }
    }

    /// Puts other versions of pages in their places; annotations, bookmarks, links and the
    /// scroll position stay.
    private func replace(_ pairs: [(old: PDFPage, new: PDFPage)]) {
        guard !pairs.isEmpty else { return }
        let places = allViews.map { view in
            (view: view, scale: view.scaleFactor, auto: view.autoScales, index: view.currentPage.map(document.index(for:)),
             origin: view.documentView?.enclosingScrollView?.contentView.bounds.origin)
        }
        // A view lays its pages out again after every exchange; for many pages it waits outside.
        let detaches = pairs.count > 3
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if detaches { allViews.forEach { $0.document = nil } }

        var successor: [ObjectIdentifier: PDFPage] = [:]
        for (old, new) in pairs {
            let index = document.index(for: old)
            guard index != NSNotFound else { continue }
            for annotation in old.annotations {
                old.removeAnnotation(annotation)
                new.addAnnotation(annotation)
            }
            new.rotation = old.rotation
            document.insert(new, at: index)
            successor[ObjectIdentifier(old)] = new
        }
        func moved(_ destination: PDFDestination?) -> PDFDestination? {
            guard let destination, let page = destination.page, let new = successor[ObjectIdentifier(page)] else { return nil }
            let copy = PDFDestination(page: new, at: destination.point)
            copy.zoom = destination.zoom
            return copy
        }
        func fix(_ outline: PDFOutline) {
            if let there = moved(outline.destination) { outline.destination = there }
            for i in 0..<outline.numberOfChildren { if let child = outline.child(at: i) { fix(child) } }
        }
        if let root = document.outlineRoot { fix(root) }
        for i in 0..<document.pageCount {
            for link in document.page(at: i)?.annotations ?? [] where link.type == "Link" {
                if let there = moved((link.action as? PDFActionGoTo)?.destination ?? link.destination) {
                    link.action = PDFActionGoTo(destination: there)
                }
            }
        }
        for (old, _) in pairs {
            let index = document.index(for: old)
            if index != NSNotFound { document.removePage(at: index) }
        }

        if detaches {
            for place in places {
                place.view.document = document
                place.view.autoScales = place.auto
                place.view.scaleFactor = place.scale
            }
        }
        func scrollBack() {
            for place in places {
                guard let origin = place.origin, let scroll = place.view.documentView?.enclosingScrollView else { continue }
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        allViews.forEach { $0.layoutDocumentView() }
        scrollBack()
        CATransaction.commit()
        DispatchQueue.main.async { [self] in
            // A view that was given its document again starts at the first page.
            if detaches {
                for place in places {
                    if let index = place.index, let page = document.page(at: index) { place.view.go(to: page) }
                }
            }
            scrollBack()
            if detaches, let index = places.first(where: { $0.view === activeView })?.index, index < document.pageCount {
                DispatchQueue.main.async { self.currentPageIndex = index }
            }
        }
    }

    private func pagesChanged() {
        pageCount = document.pageCount
        if currentPageIndex >= pageCount { currentPageIndex = max(0, pageCount - 1) }
        allViews.forEach { $0.layoutDocumentView() }
        pagesRevision += 1
        refreshAnnotationsState(markDirty: true)
    }

    // MARK: - Annotations, Notes & Undo/Redo

    func highlightCurrentSelection(style: MarkupStyle? = nil) {
        let view = activeSelectionView
        if !view.highlightCurrentSelection(color: highlightColor, style: style ?? markupStyle) {
            onStatusMessage?(String(localized: "Önce işaretlemek istediğiniz metni seçin"))
        }
    }

    /// The view that holds a text selection: the split view's right side when it has one.
    var activeSelectionView: InteractivePDFView {
        let active = activeView
        if active.currentSelection != nil { return active }
        return allViews.first { $0.window != nil && $0.currentSelection != nil } ?? active
    }

    func saveNoteEdit(session: NoteEditSession, result: NoteEditResult) {
        let annotation = session.annotation
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if session.isNew {
            if trimmed.isEmpty {
                // A brand new note left empty: it was never recorded, so just take it away.
                session.page.removeAnnotation(annotation)
                redraw(session.page)
            } else {
                apply(state(for: annotation, session: session, result: result), to: annotation)
                registerAddedAnnotations([(annotation, session.page)])
                onStatusMessage?(session.isTextBox ? String(localized: "Metin kutusu eklendi") : String(localized: "Not kaydedildi"))
            }
            activeNoteSession = nil
            return
        }

        if session.isTextBox && trimmed.isEmpty {
            deleteNote(session: session)
            return
        }

        let old = AnnotationState(annotation)
        let new = state(for: annotation, session: session, result: result)
        if old != new {
            applyChange(annotation, on: session.page, from: old, to: new)
            onStatusMessage?(session.isTextBox ? String(localized: "Metin kutusu güncellendi") : String(localized: "Not kaydedildi"))
        }
        activeNoteSession = nil
    }

    private func state(for annotation: PDFAnnotation, session: NoteEditSession, result: NoteEditResult) -> AnnotationState {
        var s = AnnotationState(annotation)
        s.contents = result.text
        if session.isTextBox {
            let font = NSFont.systemFont(ofSize: result.fontSize)
            s.fontSize = result.fontSize
            s.fontColor = result.textColor.nsColor
            s.bounds = TextBoxLayout.bounds(for: result.text, font: font,
                                            topLeft: NSPoint(x: annotation.bounds.minX, y: annotation.bounds.maxY),
                                            in: session.page.bounds(for: pdfView.displayBox))
        } else {
            s.color = result.noteColor.nsColor
        }
        return s
    }

    func cancelNoteEdit(session: NoteEditSession) {
        if session.isNew {
            session.page.removeAnnotation(session.annotation)
            redraw(session.page)
        }
        activeNoteSession = nil
    }

    func deleteNote(session: NoteEditSession) {
        session.page.removeAnnotation(session.annotation)
        if session.isNew {
            redraw(session.page)
        } else {
            registerRemovedAnnotation(session.annotation, on: session.page)
        }
        activeNoteSession = nil
        onStatusMessage?(session.isTextBox ? String(localized: "Metin kutusu silindi") : String(localized: "Not silindi"))
    }

    func deleteAnnotation(_ item: AnnotationSummaryItem) {
        item.page.removeAnnotation(item.annotation)
        registerRemovedAnnotation(item.annotation, on: item.page)
        onStatusMessage?(String(localized: "\(item.kind.title) kaldırıldı"))
    }

    func jumpToAnnotation(_ item: AnnotationSummaryItem) {
        let dest = PDFDestination(page: item.page, at: NSPoint(x: item.annotation.bounds.minX, y: item.annotation.bounds.maxY + 60))
        activeView.go(to: dest)
        if item.kind == .textBox {
            DispatchQueue.main.async { [weak self] in
                self?.activeView.beginTextBoxEditing(item.annotation, on: item.page, isNew: false)
            }
        } else if item.isEditable {
            activeNoteSession = NoteEditSession(
                annotation: item.annotation,
                page: item.page,
                pageIndex: item.pageIndex,
                isNew: false
            )
        }
    }

    func collectAnnotations() -> [AnnotationSummaryItem] {
        var items: [AnnotationSummaryItem] = []
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            for ann in page.annotations {
                guard let kind = AnnotationKind(ann) else { continue }
                let contents = (ann.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let text: String
                switch kind {
                case .note:
                    text = contents.isEmpty ? String(localized: "(Boş not)") : contents
                case .textBox:
                    text = contents.isEmpty ? String(localized: "(Boş metin kutusu)") : contents
                case .highlight, .underline, .strikeOut:
                    if !contents.isEmpty {
                        text = contents
                    } else if let s = page.selection(for: ann.bounds)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        text = s
                    } else {
                        text = kind.title
                    }
                }
                items.append(AnnotationSummaryItem(
                    annotation: ann,
                    page: page,
                    pageIndex: idx,
                    kind: kind,
                    text: text,
                    color: kind == .textBox ? (ann.fontColor ?? .labelColor) : ann.color
                ))
            }
        }
        return items
    }

    private func redraw(_ page: PDFPage) {
        allViews.forEach { $0.annotationsChanged(on: page) }
    }

    private func registerAddedAnnotations(_ items: [(PDFAnnotation, PDFPage)]) {
        undoManager.registerUndo(withTarget: self) { target in
            for (ann, page) in items {
                page.removeAnnotation(ann)
                target.redraw(page)
            }
            target.registerRemovedAnnotationsBatch(items)
            target.refreshAnnotationsState(markDirty: true)
        }
        items.forEach { redraw($0.1) }
        refreshAnnotationsState(markDirty: true)
    }

    private func registerRemovedAnnotationsBatch(_ items: [(PDFAnnotation, PDFPage)]) {
        undoManager.registerUndo(withTarget: self) { target in
            for (ann, page) in items {
                page.addAnnotation(ann)
            }
            target.registerAddedAnnotations(items)
        }
    }

    private func registerRemovedAnnotation(_ annotation: PDFAnnotation, on page: PDFPage) {
        undoManager.registerUndo(withTarget: self) { target in
            page.addAnnotation(annotation)
            target.registerAddedAnnotations([(annotation, page)])
        }
        redraw(page)
        refreshAnnotationsState(markDirty: true)
    }

    private func registerColorChange(_ annotation: PDFAnnotation, on page: PDFPage, oldColor: NSColor, newColor: NSColor) {
        undoManager.registerUndo(withTarget: self) { target in
            annotation.color = oldColor
            target.registerColorChange(annotation, on: page, oldColor: newColor, newColor: oldColor)
        }
        redraw(page)
        refreshAnnotationsState(markDirty: true)
    }

    private func registerMove(_ annotation: PDFAnnotation, on page: PDFPage, from oldRect: NSRect, to newRect: NSRect) {
        undoManager.registerUndo(withTarget: self) { target in
            annotation.bounds = oldRect
            target.registerMove(annotation, on: page, from: newRect, to: oldRect)
        }
        redraw(page)
        refreshAnnotationsState(markDirty: true)
    }

    private func applyChange(_ annotation: PDFAnnotation, on page: PDFPage, from old: AnnotationState, to new: AnnotationState) {
        apply(new, to: annotation)
        undoManager.registerUndo(withTarget: self) { target in
            target.applyChange(annotation, on: page, from: new, to: old)
        }
        redraw(page)
        refreshAnnotationsState(markDirty: true)
    }

    private func apply(_ state: AnnotationState, to annotation: PDFAnnotation) {
        annotation.contents = state.contents
        annotation.color = state.color
        annotation.bounds = state.bounds
        if AnnotationKind(annotation) == .textBox {
            annotation.font = NSFont.systemFont(ofSize: state.fontSize)
            annotation.fontColor = state.fontColor
        }
        annotation.modificationDate = Date()
    }

    func performUndo() {
        guard undoManager.canUndo else { return }
        undoManager.undo()
        changeLevel -= 1
        updateDirtyState()
        syncUndoState()
        onStatusMessage?(String(localized: "Geri alındı"))
    }

    func performRedo() {
        guard undoManager.canRedo else { return }
        undoManager.redo()
        changeLevel += 1
        updateDirtyState()
        syncUndoState()
        onStatusMessage?(String(localized: "Yinelendi"))
    }

    /// Called after every recorded change, including the ones undo and redo make.
    private func refreshAnnotationsState(markDirty: Bool) {
        if markDirty && !undoManager.isUndoing && !undoManager.isRedoing {
            // A new change drops the redo stack: a save point that was only reachable by redo is gone.
            if savedChangeLevel > changeLevel { savedChangeLevel = -1 }
            changeLevel += 1
        }
        updateDirtyState()
        annotationsRevision += 1
        syncUndoState()
    }

    /// Unsaved means "not where the last save left the undo history", so undoing back to it clears the mark.
    private func updateDirtyState() {
        hasUnsavedChanges = changeLevel != savedChangeLevel
    }

    private func syncUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    // MARK: - Save & Save As

    @discardableResult
    func save() -> Bool {
        return writeSafely(to: url)
    }

    @discardableResult
    func saveAs(to destinationURL: URL) -> Bool {
        guard writeSafely(to: destinationURL) else { return false }
        self.url = destinationURL
        self.title = destinationURL.deletingPathExtension().lastPathComponent
        return true
    }

    /// Ends text box editing in either view, so what was typed is part of the document.
    func commitPendingEdits() {
        allViews.forEach { $0.finishTextBoxEditing() }
        secondaryView?.finishTextBoxEditing()
    }

    private func writeSafely(to targetURL: URL) -> Bool {
        commitPendingEdits()
        guard confirmSavingSignedDocument() else { return false }
        let fm = FileManager.default

        // The temporary copy must sit on the same volume as the target, or the final swap
        // fails on external and network drives.
        let tempDir: URL
        do {
            tempDir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: targetURL.deletingLastPathComponent(), create: true)
        } catch {
            tempDir = fm.temporaryDirectory
        }
        defer { if tempDir != fm.temporaryDirectory { try? fm.removeItem(at: tempDir) } }
        let tempURL = tempDir.appendingPathComponent("MacPdf_\(UUID().uuidString).pdf")

        guard document.write(to: tempURL) else {
            presentError(message: String(localized: "PDF dosyası kaydedilemedi."), detail: targetURL.path)
            return false
        }
        guard writeInfo(to: tempURL) else {
            try? fm.removeItem(at: tempURL)
            presentError(message: String(localized: "PDF dosyası kaydedilemedi."),
                         detail: String(localized: "Belge bilgileri dosyadan çıkarılamadı. Bilgi değişikliğini geri alıp (⌘Z) yeniden kaydedebilirsiniz."))
            return false
        }

        do {
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: targetURL)
            }
            savedChangeLevel = changeLevel
            updateDirtyState()
            onStatusMessage?(String(localized: "Kaydedildi: \(targetURL.lastPathComponent)"))
            return true
        } catch {
            try? fm.removeItem(at: tempURL)
            presentError(message: String(localized: "Dosya üzerine yazılamadı."), detail: error.localizedDescription)
            return false
        }
    }

    /// PDFKit rewrites the whole file, which breaks digital signatures. Asks once per tab.
    private var signatureWarningAccepted = false

    private var hasDigitalSignature: Bool {
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            if page.annotations.contains(where: { $0.widgetFieldType == .signature }) { return true }
        }
        return false
    }

    private func confirmSavingSignedDocument() -> Bool {
        guard !signatureWarningAccepted, hasDigitalSignature else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Bu PDF dijital imza içeriyor.")
        alert.informativeText = String(localized: "Kaydettiğinizde dosya yeniden yazılır ve imza geçersiz hâle gelebilir. Özgün dosyayı korumak için Farklı Kaydet ile yeni bir dosyaya kaydetmeniz önerilir.")
        alert.addButton(withTitle: String(localized: "Yine de Kaydet"))
        alert.addButton(withTitle: String(localized: "İptal"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        signatureWarningAccepted = true
        return true
    }

    private func presentError(message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: String(localized: "Tamam"))
        alert.runModal()
    }

    // MARK: - Print

    func printDocument() {
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        // Each sheet is a whole paper-sized slot; PDFPrintView keeps the page inside the
        // printer's imageable area itself, with the scale chosen in the panel.
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.scalingFactor = 1

        let options = PrintScaleOptions()
        let printOp = NSPrintOperation(view: PDFPrintView(document: document, options: options), printInfo: printInfo)
        let panel = printOp.printPanel
        panel.options = [.showsCopies, .showsPageRange, .showsPaperSize, .showsOrientation, .showsPreview]
        panel.addAccessoryController(PrintScaleAccessory(options: options))

        printOp.showsPrintPanel = true
        printOp.showsProgressPanel = true
        printOp.jobTitle = title

        // The print panel opens as a standalone, movable window (not a sheet), and its page
        // previews are clipped to their frames. The panel's views appear after it opens, so
        // new windows are fixed up as they become key or update.
        let existingWindows = Set(NSApp.windows)
        var configuredWindows = Set<ObjectIdentifier>()

        let configurePrintWindow: (NSWindow) -> Void = { win in
            guard !existingWindows.contains(win) else { return }
            let winID = ObjectIdentifier(win)
            if !configuredWindows.contains(winID) {
                configuredWindows.insert(winID)
                win.isMovable = true
                win.isMovableByWindowBackground = true
            }
            if let root = win.contentView {
                Self.enforcePrintPreviewClipping(in: root, isRoot: true)
            }
        }

        let observers = [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                if let win = notification.object as? NSWindow {
                    MainActor.assumeIsolated { configurePrintWindow(win) }
                }
            }
        }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }

        RunLoop.main.perform(inModes: [.common, .modalPanel]) {
            MainActor.assumeIsolated {
                if let modalWin = NSApp.modalWindow {
                    configurePrintWindow(modalWin)
                }
                for win in NSApp.windows where !existingWindows.contains(win) {
                    configurePrintWindow(win)
                }
            }
        }

        printOp.run()
    }

    private static func enforcePrintPreviewClipping(in view: NSView, isRoot: Bool = false) {
        let className = NSStringFromClass(type(of: view))

        if isRoot {
            view.clipsToBounds = true
            view.wantsLayer = true
            view.layer?.masksToBounds = true
        }

        if let scrollView = view as? NSScrollView {
            scrollView.clipsToBounds = true
            scrollView.contentView.clipsToBounds = true
        } else if view is NSClipView
                    || view is NSCollectionView
                    || className.contains("Preview")
                    || className.contains("Thumbnail") {
            view.clipsToBounds = true
        }

        for subview in view.subviews {
            enforcePrintPreviewClipping(in: subview, isRoot: false)
        }
    }
}

/// The parts of a note or text box the editor can change, for undo.
struct AnnotationState: Equatable {
    var contents: String
    var color: NSColor
    var bounds: NSRect
    var fontSize: CGFloat
    var fontColor: NSColor

    init(_ annotation: PDFAnnotation) {
        contents = annotation.contents ?? ""
        color = annotation.color
        bounds = annotation.bounds
        fontSize = annotation.font?.pointSize ?? TextBoxLayout.defaultFontSize
        fontColor = annotation.fontColor ?? TextBoxColor.black.nsColor
    }
}
