import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var tabs: [PDFTab] = []
    @Published var selectedTabID: UUID? { didSet { syncActiveViews() } }
    @Published var recentFiles: [URL] = []
    @Published var statusToast: String?
    @Published var isFullScreen: Bool = false
    @Published var isFileDropTargeted: Bool = false
    @Published var draggingTabID: UUID?

    // Dual pane (as in MacExplorer): each side shows one of the open tabs; commands act on the
    // active side. `selectedTabID` is the left side's tab, `rightTabID` the right side's.
    @Published var isSplit: Bool = false { didSet { syncActiveViews() } }
    @Published var rightTabID: UUID? { didSet { syncActiveViews() } }
    @Published var activePane: Pane = .left { didSet { syncActiveViews() } }
    @Published var showSettings = false

    enum Pane { case left, right }

    /// Pages export sheet for this tab.
    @Published var exportingTabID: UUID?
    @Published var infoTabID: UUID?

    // Updates
    @Published var availableUpdate: UpdateChecker.Release?
    /// The new app is in place; relaunch as soon as the update sheet has closed.
    var updateInstalled = false

    private let recentFilesKey = "MacPdf.recentFilePaths"
    private var toastTask: Task<Void, Never>?

    /// The tab in the left (or only) pane.
    var leftTab: PDFTab? {
        guard let id = selectedTabID else { return tabs.first }
        return tabs.first(where: { $0.id == id }) ?? tabs.first
    }

    /// The tab in the right pane of the dual view.
    var rightTab: PDFTab? {
        guard isSplit else { return nil }
        if let id = rightTabID, let tab = tabs.first(where: { $0.id == id }) { return tab }
        return leftTab
    }

    /// The tab that the toolbar, the menus and the keyboard act on: the active pane's.
    var selectedTab: PDFTab? {
        if isSplit && activePane == .right { return rightTab }
        return leftTab
    }

    /// The right pane shows the same tab as the left one through a second view of the document.
    var rightUsesSecondaryView: Bool { rightTab != nil && rightTab?.id == leftTab?.id }

    /// When both panes show one document, the toolbar and menus must act on the active pane's view.
    private func syncActiveViews() {
        let secondaryTabID = (isSplit && activePane == .right && rightUsesSecondaryView) ? rightTab?.id : nil
        for tab in tabs { tab.setSecondaryActive(tab.id == secondaryTabID) }
    }

    init() {
        loadRecentFiles()
        NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isFullScreen = true
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isFullScreen = false
            }
        }
    }

    func toggleFullScreen() {
        let targetWindow = selectedTab?.activeView.window ?? NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first
        targetWindow?.toggleFullScreen(nil)
    }

    func applySettingsToOpenTabs(applyZoom: Bool) {
        let settings = AppSettings.shared
        for tab in tabs {
            tab.applySettings(settings, applyZoom: applyZoom)
        }
        if applyZoom {
            showToast(String(localized: "Görünüm ayarları açık sekmelere uygulandı"))
        }
    }

    func setReadingMode(_ mode: ReadingMode) {
        AppSettings.shared.readingMode = mode
        tabs.forEach { $0.reapplyReadingMode() }
    }

    // MARK: - Opening PDFs

    func openFilePanel() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "PDF Dosyası Aç")
        panel.prompt = String(localized: "Aç")
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK {
            openPDFs(urls: panel.urls)
        }
    }

    func openPDFs(urls: [URL], select: Bool = true, quietly: Bool = false) {
        let pdfURLs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        guard !pdfURLs.isEmpty else {
            if !quietly { showToast(String(localized: "Sadece PDF dosyaları açılabilir")) }
            return
        }

        var lastOpenedID: UUID?
        var failedNames: [String] = []

        for url in pdfURLs {
            let standardized = url.standardizedFileURL
            if let existing = tabs.first(where: { $0.url.standardizedFileURL == standardized }) {
                lastOpenedID = existing.id
                continue
            }

            if let tab = PDFTab(url: standardized) {
                wire(tab)
                tabs.append(tab)
                lastOpenedID = tab.id
                addRecentFile(standardized)
            } else {
                failedNames.append(url.lastPathComponent)
            }
        }

        if select, let id = lastOpenedID {
            selectTab(id)
            NSApp.activate(ignoringOtherApps: true)
        }

        if !failedNames.isEmpty && !quietly {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "PDF Açılamadı")
            alert.informativeText = String(localized: "Şu dosyalar açılamadı: \(failedNames.joined(separator: ", "))")
            alert.addButton(withTitle: String(localized: "Tamam"))
            alert.runModal()
        }
    }

    private func wire(_ tab: PDFTab) {
        tab.onStatusMessage = { [weak self] msg in
            self?.showToast(msg)
        }
        tab.onDropTargetChanged = { [weak self] targeted in
            Task { @MainActor in self?.isFileDropTargeted = targeted }
        }
        tab.onFilesDropped = { [weak self] droppedURLs in
            Task { @MainActor in self?.openPDFs(urls: droppedURLs) }
        }
        tab.onPrimaryViewActivated = { [weak self, weak tab] in
            guard let self, let tab, self.isSplit else { return }
            // The main view of a tab is on the right only when the left shows another tab.
            self.activate(tab.id == self.leftTab?.id ? .left : .right)
        }
        tab.onSecondaryViewActivated = { [weak self] in
            self?.activate(.right)
        }
    }

    func activate(_ pane: Pane) {
        if activePane != pane { activePane = pane }
    }

    // MARK: - Session

    /// Reopens the tabs of the last run, each at the place it was left.
    func restoreSessionIfNeeded() {
        guard AppSettings.shared.restoreSession, tabs.isEmpty,
              let session = SessionStore.loadSession() else { return }
        let urls = session.paths.map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        openPDFs(urls: urls, select: false, quietly: true)
        if let selected = session.selectedPath,
           let tab = tabs.first(where: { $0.url.path == selected }) {
            selectedTabID = tab.id
        } else {
            selectedTabID = tabs.first?.id
        }
        if let right = session.rightPath, let tab = tabs.first(where: { $0.url.path == right }) {
            rightTabID = tab.id
            isSplit = true
        }
    }

    /// Stores open tabs and every tab's position; called when quitting.
    func saveSession() {
        tabs.forEach { $0.rememberPosition() }
        if AppSettings.shared.restoreSession && !tabs.isEmpty {
            SessionStore.saveSession(.init(paths: tabs.map(\.url.path), selectedPath: leftTab?.url.path,
                                           rightPath: isSplit ? rightTab?.url.path : nil))
        } else {
            SessionStore.clearSession()
        }
    }

    // MARK: - Tab Management

    /// Shows the tab in the active pane (or in `pane`, which then becomes active).
    func selectTab(_ id: UUID, in pane: Pane? = nil) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        let target = isSplit ? (pane ?? activePane) : .left
        if target == .right { rightTabID = id } else { selectedTabID = id }
        activate(target)
    }

    func selectTabAtIndex(_ index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        selectTab(tabs[index].id)
    }

    func selectNextTab() {
        guard tabs.count > 1, let current = selectedTab,
              let idx = tabs.firstIndex(where: { $0.id == current.id }) else { return }
        selectTab(tabs[(idx + 1) % tabs.count].id)
    }

    func selectPreviousTab() {
        guard tabs.count > 1, let current = selectedTab,
              let idx = tabs.firstIndex(where: { $0.id == current.id }) else { return }
        selectTab(tabs[(idx - 1 + tabs.count) % tabs.count].id)
    }

    @discardableResult
    func closeTab(_ id: UUID) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return true }
        let tab = tabs[idx]
        tab.commitPendingEdits()

        if tab.hasUnsavedChanges {
            if leftTab?.id != id && rightTab?.id != id { selectTab(id) }
            switch confirmUnsavedChanges(for: tab) {
            case .save:
                guard tab.save() else { return false }
            case .discard:
                break
            case .cancel:
                return false
            }
        }

        tab.rememberPosition()
        let wasLeft = leftTab?.id == id
        tabs.remove(at: idx)
        let neighbour = tabs.isEmpty ? nil : tabs[min(idx, tabs.count - 1)].id
        if rightTabID == id { rightTabID = neighbour }
        if wasLeft { selectedTabID = neighbour }
        if tabs.isEmpty { isSplit = false; activePane = .left }
        return true
    }

    func closeCurrentTab() {
        guard let id = selectedTab?.id else { return }
        closeTab(id)
    }

    func closeOtherTabs(keeping keepID: UUID) {
        selectTab(keepID)
        let otherIDs = tabs.map(\.id).filter { $0 != keepID }
        for id in otherIDs {
            if !closeTab(id) { break }
        }
    }

    func closeTabsToTheRight(of targetID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == targetID }),
              idx + 1 < tabs.count else { return }
        let rightIDs = tabs[(idx + 1)...].map(\.id)
        for id in rightIDs {
            if !closeTab(id) { break }
        }
    }

    func closeTabsToTheLeft(of targetID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == targetID }),
              idx > 0 else { return }
        let leftIDs = tabs[..<idx].map(\.id)
        for id in leftIDs {
            if !closeTab(id) { break }
        }
    }

    func closeAllTabs() {
        let allIDs = tabs.map(\.id)
        for id in allIDs {
            if !closeTab(id) { break }
        }
    }

    func moveTab(fromID: UUID, toID: UUID, animated: Bool = true) {
        guard fromID != toID,
              let fromIdx = tabs.firstIndex(where: { $0.id == fromID }),
              let toIdx = tabs.firstIndex(where: { $0.id == toID }) else { return }
        if animated {
            withAnimation(.snappy(duration: 0.18)) {
                let moved = tabs.remove(at: fromIdx)
                tabs.insert(moved, at: toIdx)
            }
        } else {
            let moved = tabs.remove(at: fromIdx)
            tabs.insert(moved, at: toIdx)
        }
    }

    func moveTabLeft(_ id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        withAnimation(.snappy(duration: 0.18)) {
            tabs.swapAt(idx, idx - 1)
        }
    }

    func moveTabRight(_ id: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }), idx + 1 < tabs.count else { return }
        withAnimation(.snappy(duration: 0.18)) {
            tabs.swapAt(idx, idx + 1)
        }
    }

    // MARK: - Split view

    /// Opens or closes the dual pane. On opening, the right side shows the next tab (or the same
    /// document, at the same place, when only one is open) and becomes active.
    func toggleSplit() {
        guard let left = leftTab else { return }
        if isSplit {
            // The active pane's tab stays on screen.
            if activePane == .right, let right = rightTab { selectedTabID = right.id }
            withAnimation(.easeInOut(duration: 0.18)) { isSplit = false }
            activePane = .left
            return
        }
        if rightTabID == nil || !tabs.contains(where: { $0.id == rightTabID }) || rightTabID == left.id {
            let idx = tabs.firstIndex(where: { $0.id == left.id }) ?? 0
            rightTabID = tabs.count > 1 ? tabs[(idx + 1) % tabs.count].id : left.id
        }
        // Set before the panes are built, so the left one is not drawn as the active one.
        activePane = .right
        withAnimation(.easeInOut(duration: 0.18)) { isSplit = true }
    }

    /// Shows the tab in the right pane, opening the dual view if needed.
    func showInSplit(_ id: UUID) {
        rightTabID = id
        activate(.right)
        if !isSplit {
            withAnimation(.easeInOut(duration: 0.18)) { isSplit = true }
        }
    }

    func switchActivePane() {
        guard isSplit else { return }
        activePane = activePane == .left ? .right : .left
        let view = activePane == .left ? leftTab?.pdfView : (rightUsesSecondaryView ? rightTab?.secondaryView : rightTab?.pdfView)
        if let view { view.window?.makeFirstResponder(view) }
    }

    // MARK: - Files

    func revealInFinder(_ url: URL) {
        FileRevealer.revealInFinder(url)
    }

    func revealInMacExplorer(_ url: URL) {
        FileRevealer.revealInMacExplorer(url)
    }

    func copyFilePath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
        showToast(String(localized: "Dosya yolu kopyalandı"))
    }

    func appendPDFToCurrentTab() {
        guard let tab = selectedTab else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Sona Eklenecek PDF")
        panel.message = String(localized: "Seçilen PDF'in tüm sayfaları \"\(tab.title)\" belgesinin sonuna eklenir. Kaydedene kadar dosya değişmez.")
        panel.prompt = String(localized: "Ekle")
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            tab.appendDocument(from: url)
        }
    }

    func showInfoOfCurrentTab() {
        infoTabID = selectedTab?.id
    }

    func exportPagesOfCurrentTab() {
        exportingTabID = selectedTab?.id
    }

    // MARK: - Quit

    func confirmBeforeQuit() -> Bool {
        tabs.forEach { $0.commitPendingEdits() }
        let dirtyTabs = tabs.filter { $0.hasUnsavedChanges }
        for tab in dirtyTabs {
            if leftTab?.id != tab.id && rightTab?.id != tab.id { selectTab(tab.id) }
            switch confirmUnsavedChanges(for: tab) {
            case .save:
                if !tab.save() { return false }
            case .discard:
                continue
            case .cancel:
                return false
            }
        }
        saveSession()
        return true
    }

    private enum UnsavedDecision {
        case save, discard, cancel
    }

    private func confirmUnsavedChanges(for tab: PDFTab) -> UnsavedDecision {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "\"\(tab.url.lastPathComponent)\" dosyasında kaydedilmemiş değişiklikler var.")
        alert.informativeText = String(localized: "Kapatmadan önce yaptığınız değişiklikleri kaydetmek ister misiniz?")
        alert.addButton(withTitle: String(localized: "Kaydet"))
        alert.addButton(withTitle: String(localized: "Kaydetme"))
        alert.addButton(withTitle: String(localized: "İptal"))

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    // MARK: - Save / Print

    func saveCurrentTab() {
        selectedTab?.save()
    }

    func saveCurrentTabAs() {
        guard let tab = selectedTab else { return }
        let panel = NSSavePanel()
        panel.title = String(localized: "Farklı Kaydet")
        panel.prompt = String(localized: "Kaydet")
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = tab.url.lastPathComponent
        panel.directoryURL = tab.url.deletingLastPathComponent()

        if panel.runModal() == .OK, let dest = panel.url {
            if tab.saveAs(to: dest) {
                addRecentFile(dest)
            }
        }
    }

    func printCurrentTab() {
        selectedTab?.printDocument()
    }

    // MARK: - Updates

    /// Daily automatic check, or a manual one from the menu. A skipped version is offered again only when asked.
    func checkForUpdates(manual: Bool) async {
        let settings = AppSettings.shared
        let defaults = UserDefaults.standard
        if !manual {
            guard settings.checkUpdates, Updater.canReplaceApp else { return }
            if let last = defaults.object(forKey: AppSettings.Keys.lastUpdateCheck) as? Date,
               Date().timeIntervalSince(last) < 86_400 { return }
        }
        defaults.set(Date(), forKey: AppSettings.Keys.lastUpdateCheck)
        switch await UpdateChecker.check() {
        case .newer(let release):
            if !manual, defaults.string(forKey: AppSettings.Keys.skippedUpdateVersion) == release.version { return }
            availableUpdate = release
        case .upToDate(let version):
            if manual { showInfo(String(localized: "MacPdf güncel"), String(localized: "Kullandığınız \(version) sürümü en yeni sürüm.")) }
        case .failed(let reason):
            if manual { showInfo(String(localized: "Güncellemeler denetlenemedi"), reason) }
        }
    }

    private func showInfo(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Tamam"))
        alert.runModal()
    }

    // MARK: - Recent Files

    private func loadRecentFiles() {
        let paths = UserDefaults.standard.stringArray(forKey: recentFilesKey) ?? []
        recentFiles = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func addRecentFile(_ url: URL) {
        let standardized = url.standardizedFileURL
        recentFiles.removeAll { $0.standardizedFileURL == standardized }
        recentFiles.insert(standardized, at: 0)
        trimRecentFilesToLimit()
        NSDocumentController.shared.noteNewRecentDocumentURL(standardized)
    }

    func trimRecentFilesToLimit() {
        let limit = max(1, AppSettings.shared.maxRecentFiles)
        if recentFiles.count > limit {
            recentFiles = Array(recentFiles.prefix(limit))
        }
        UserDefaults.standard.set(recentFiles.map(\.path), forKey: recentFilesKey)
    }

    func clearRecentFiles() {
        recentFiles = []
        UserDefaults.standard.removeObject(forKey: recentFilesKey)
        NSDocumentController.shared.clearRecentDocuments(nil)
        showToast(String(localized: "Son açılan dosyalar listesi temizlendi"))
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            statusToast = message
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                self?.statusToast = nil
            }
        }
    }
}
