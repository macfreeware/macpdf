import AppKit
import SwiftUI

final class MacPdfAppDelegate: NSObject, NSApplicationDelegate {
    /// Files asked for before the window existed (Finder, `open`, the command line).
    private var launchURLs: [URL] = []
    private var finishedLaunching = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppLanguage.atLaunch = AppLanguage.saved
        NSWindow.allowsAutomaticWindowTabbing = false   // MacPdf has its own tabs
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        MainActor.assumeIsolated {
            AppSettings.shared.appearance.apply()
        }

        // PDF paths passed on the command line
        let cliURLs = CommandLine.arguments.dropFirst().compactMap { arg -> URL? in
            guard !arg.hasPrefix("-") else { return nil }
            let url = URL(fileURLWithPath: arg)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }

        MainActor.assumeIsolated {
            let state = AppState.shared
            state.restoreSessionIfNeeded()
            let requested = launchURLs + cliURLs
            if !requested.isEmpty { state.openPDFs(urls: requested) }
        }
        launchURLs.removeAll()
        finishedLaunching = true
        #if DEBUG
        if ProcessInfo.processInfo.environment["MACPDF_SCRIPT"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                print("[harness] windows:", NSApp.windows.map { "\($0.title) visible=\($0.isVisible) \($0.frame)" })
                fflush(stdout)
            }
        }
        #endif

        NSApp.activate(ignoringOtherApps: true)

        // A file path on the command line (`open --args`, or the binary run directly) makes AppKit
        // treat the launch as "open these documents", and SwiftUI then shows no window. A reopen
        // event, the same as clicking the Dock icon, brings the main window up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
            Self.sendReopenEventToSelf()
        }
    }

    private static func sendReopenEventToSelf() {
        let target = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        _ = try? event.sendEvent(options: [.noReply], timeout: 1)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard finishedLaunching else {
            launchURLs.append(contentsOf: urls)
            return
        }
        MainActor.assumeIsolated {
            AppState.shared.openPDFs(urls: urls)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let shouldQuit = MainActor.assumeIsolated {
            AppState.shared.confirmBeforeQuit()
        }
        return shouldQuit ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Routes ⌘Z to the text being edited (search field, note editor) instead of the PDF.
enum TextEditingUndo {
    @MainActor
    static var isEditingText: Bool {
        guard let responder = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        return responder.isEditable
    }

    @MainActor
    static func send(undo: Bool) {
        // NSWindow answers undo:/redo: with the undo manager the field editor records into.
        NSApp.sendAction(Selector((undo ? "undo:" : "redo:")), to: nil, from: nil)
    }
}

@main
struct MacPdfApp: App {
    @NSApplicationDelegateAdaptor(MacPdfAppDelegate.self) var appDelegate
    @StateObject private var appState = AppState.shared
    @StateObject private var appSettings = AppSettings.shared

    init() {
        #if DEBUG
        Updater.runSelfTestIfRequested()
        #endif
    }

    var body: some Scene {
        Window("MacPdf", id: "main") {
            MainWindowView(appState: appState, settings: appSettings)
                .navigationTitle(windowTitle)
        }
        .defaultSize(width: 1180, height: 800)
        .commands { commands }

        Window("MacPdf Hakkında", id: "about") {
            AboutView(appState: appState)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

    }

    private var tab: PDFTab? { appState.selectedTab }
    private var noTab: Bool { appState.selectedTab == nil }

    @CommandsBuilder
    private var commands: some Commands {
        Group {
            CommandGroup(replacing: .appSettings) {
                Button("Ayarlar…") {
                    appState.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .appInfo) { AboutCommand() }
            CommandGroup(after: .appInfo) {
                Button("Güncellemeleri Denetle…") {
                    Task { await appState.checkForUpdates(manual: true) }
                }
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("PDF Aç…") { appState.openFilePanel() }
                .keyboardShortcut("o", modifiers: .command)

            Button("Yeni Sekmede PDF Aç…") { appState.openFilePanel() }
                .keyboardShortcut("t", modifiers: .command)

            Menu("Son Açılanlar") {
                if appState.recentFiles.isEmpty {
                    Text("Son açılan dosya yok")
                } else {
                    ForEach(appState.recentFiles, id: \.self) { url in
                        Button(url.lastPathComponent) { appState.openPDFs(urls: [url]) }
                    }
                }
                Divider()
                Button("Menüyü Temizle") { appState.clearRecentFiles() }
                    .disabled(appState.recentFiles.isEmpty)
            }

            Divider()

            if FileRevealer.isMacExplorerInstalled {
                Button("MacExplorer'da Göster") {
                    if let url = tab?.url { appState.revealInMacExplorer(url) }
                }
                .disabled(noTab)
            }
            Button("Finder'da Göster") {
                if let url = tab?.url { appState.revealInFinder(url) }
            }
            .disabled(noTab)

            Divider()

            // Always enabled: otherwise ⌘W falls through to Close and shuts the main window.
            Button(noTab ? "Pencereyi Kapat" : "Sekmeyi Kapat") {
                if noTab {
                    NSApp.keyWindow?.performClose(nil)
                } else {
                    appState.closeCurrentTab()
                }
            }
            .keyboardShortcut("w", modifiers: .command)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Kaydet") { appState.saveCurrentTab() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(noTab)

            Button("Farklı Kaydet…") { appState.saveCurrentTabAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(noTab)

            Divider()

            Button("Belge Bilgileri…") { appState.showInfoOfCurrentTab() }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(noTab)

            Divider()

            Button("Sayfaları Ayrı PDF Olarak Kaydet…") { appState.exportPagesOfCurrentTab() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(noTab)

            Button("Sonuna Başka PDF Ekle…") { appState.appendPDFToCurrentTab() }
                .disabled(noTab)
        }

        CommandGroup(replacing: .printItem) {
            Button("Yazdır…") { appState.printCurrentTab() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(noTab)
        }

        CommandGroup(replacing: .undoRedo) {
            // While a text field or the note editor has focus, ⌘Z / ⇧⌘Z edit that text;
            // otherwise they undo changes in the current PDF.
            Button("Geri Al") {
                if TextEditingUndo.isEditingText {
                    TextEditingUndo.send(undo: true)
                } else {
                    tab?.performUndo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("Yinele") {
                if TextEditingUndo.isEditingText {
                    TextEditingUndo.send(undo: false)
                } else {
                    tab?.performRedo()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }

        CommandGroup(after: .textEditing) {
            Divider()

            Button("PDF İçinde Ara…") { tab?.openSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(noTab)

            Button("Sonrakini Bul") { tab?.nextSearchResult() }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(tab?.searchResults.isEmpty ?? true)

            Button("Öncekini Bul") { tab?.previousSearchResult() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(tab?.searchResults.isEmpty ?? true)

            Button("Bulunan Tüm Eşleşmeleri Vurgula") { tab?.highlightAllSearchMatches.toggle() }
                .disabled(noTab)
        }

        CommandMenu("Araçlar") {
            ForEach(AnnotationTool.allCases) { tool in
                Button(tool.title) { tab?.activeTool = tool }
                    .keyboardShortcut(KeyEquivalent(tool.shortcutDigit), modifiers: [.command, .option])
                    .disabled(noTab)
            }

            Divider()

            Button("Seçili Metni İşaretle") { tab?.highlightCurrentSelection() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(noTab)
            Button("Seçili Metnin Altını Çiz") { tab?.highlightCurrentSelection(style: .underline) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(noTab)
            Button("Seçili Metnin Üstünü Çiz") { tab?.highlightCurrentSelection(style: .strikeOut) }
                .keyboardShortcut("x", modifiers: [.command, .shift])
                .disabled(noTab)
            // ⌫ does the same on the page; as a menu shortcut it would be taken from text fields.
            Button("Seçili Metni veya Nesneyi Sil") { tab?.deleteSelection() }
                .disabled(noTab)
            Button("Tekrarlanan Üst/Alt Bilgiyi Sil…") { tab?.deleteRepeatedContent() }
                .disabled((tab?.pageCount ?? 0) < 2)

            Divider()

            Picker("İşaretleme Biçimi", selection: Binding(
                get: { tab?.markupStyle ?? .highlight },
                set: { tab?.markupStyle = $0 }
            )) {
                ForEach(MarkupStyle.allCases) { Text($0.title).tag($0) }
            }
            .disabled(noTab)

            Picker("İşaret Rengi", selection: Binding(
                get: { tab?.highlightColor ?? .yellow },
                set: { tab?.highlightColor = $0 }
            )) {
                ForEach(HighlightColor.allCases) { Text($0.title).tag($0) }
            }
            .disabled(noTab)
        }

        CommandMenu("Sayfa") {
            Button("Önceki Konum") { tab?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!(tab?.canGoBack ?? false))
            Button("Sonraki Konum") { tab?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!(tab?.canGoForward ?? false))

            Divider()

            Button("Önceki Sayfa") { tab?.previousPage() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(noTab)
            Button("Sonraki Sayfa") { tab?.nextPage() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(noTab)
            Button("İlk Sayfa") { tab?.goToPage(0) }
                .keyboardShortcut(.home, modifiers: .command)
                .disabled(noTab)
            Button("Son Sayfa") { if let tab { tab.goToPage(tab.pageCount - 1) } }
                .keyboardShortcut(.end, modifiers: .command)
                .disabled(noTab)

            Divider()

            Button("Sayfayı Sola Döndür") { tab?.rotateCurrentPage(by: -90) }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(noTab)
            Button("Sayfayı Sağa Döndür") { tab?.rotateCurrentPage(by: 90) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(noTab)
        }

        CommandMenu("Görünüm") {
            Button("Yakınlaştır") { tab?.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(noTab)
            Button("Uzaklaştır") { tab?.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(noTab)
            Button("Gerçek Boyut (%100)") { tab?.zoomActualSize() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(noTab)
            Button("Tam Sayfayı Sığdır") { tab?.fitPage() }
                .keyboardShortcut("8", modifiers: .command)
                .disabled(noTab)
            Button("Genişliğe Sığdır") { tab?.fitWidth() }
                .keyboardShortcut("9", modifiers: .command)
                .disabled(noTab)

            Divider()

            Picker("Okuma Modu", selection: Binding(
                get: { appSettings.readingMode },
                set: { appState.setReadingMode($0) }
            )) {
                ForEach(ReadingMode.allCases) { Text($0.title).tag($0) }
            }
            Button("Sonraki Okuma Modu") {
                let all = ReadingMode.allCases
                let next = all[((all.firstIndex(of: appSettings.readingMode) ?? 0) + 1) % all.count]
                appState.setReadingMode(next)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Divider()

            Button("Kenar Çubuğunu Göster / Gizle") {
                withAnimation(.easeInOut(duration: 0.18)) { tab?.toggleSidebar() }
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(noTab)
            Button("Sayfa Küçük Resimleri") {
                withAnimation(.easeInOut(duration: 0.18)) { tab?.showSidebar(.pages) }
            }
            .disabled(noTab)
            Button("Yer İmleri") {
                withAnimation(.easeInOut(duration: 0.18)) { tab?.showSidebar(.bookmarks) }
            }
            .disabled(!(tab?.hasBookmarks ?? false))

            Divider()

            Button(appState.isSplit ? "İkili Görünümü Kapat" : "İkili Görünüm") { appState.toggleSplit() }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(noTab)
            Button("Sol Panele Geç") { appState.activate(.left) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!appState.isSplit)
            Button("Sağ Panele Geç") { appState.activate(.right) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!appState.isSplit)

            Divider()

            Button(appState.isFullScreen ? "Tam Ekrandan Çık" : "Tam Ekrana Geç") { appState.toggleFullScreen() }
                .keyboardShortcut("f", modifiers: [.command, .control])

            Divider()

            Button("Sonraki Sekme") { appState.selectNextTab() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(appState.tabs.count < 2)
            Button("Önceki Sekme") { appState.selectPreviousTab() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(appState.tabs.count < 2)
        }

        CommandGroup(replacing: .help) {
            Button("MacPdf Web Sayfası") { NSWorkspace.shared.open(AppInfo.repositoryURL) }
            Button("Hata Bildir ya da Öneride Bulun…") { NSWorkspace.shared.open(AppInfo.issuesURL) }
        }
    }

    private var windowTitle: String {
        guard let tab = appState.selectedTab else { return "MacPdf" }
        let dirtyMark = tab.hasUnsavedChanges ? " •" : ""
        return "\(tab.url.lastPathComponent)\(dirtyMark) — MacPdf"
    }
}

struct AboutCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("MacPdf Hakkında") { openWindow(id: "about") }
    }
}
