import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var appState: AppState
    @ObservedObject var settings: AppSettings
    @State private var isDropTargeted: Bool = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let activeTab = appState.selectedTab {
                    ToolbarView(appState: appState, settings: settings, tab: activeTab)

                    // Always shown (even for one PDF) so the last tab can be closed back to the start screen.
                    // In the dual view each pane has its own tab strip.
                    if !appState.isSplit {
                        TabBarView(appState: appState)
                    }

                    ActiveTabContentView(appState: appState, settings: settings, tab: activeTab)
                } else {
                    WelcomeView(appState: appState)
                }
            }

            // Drag & Drop highlight border
            if isDropTargeted || appState.isFileDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(8)
                    .allowsHitTesting(false)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.badge.plus")
                                .font(.system(size: 38))
                                .foregroundStyle(Color.accentColor)
                            Text("PDF dosyalarını açmak için bırakın")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .padding(20)
                        .background(.ultraThickMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(radius: 12)
                    }
            }

            // Subtle floating toast feedback
            if let toast = appState.statusToast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThickMaterial)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                        )
                        .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 3)
                        .padding(.bottom, 34)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(WindowFrameAutosave(name: "MacPdfMainWindow"))
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
        .sheet(item: Binding(
            get: { appState.exportingTabID.flatMap { id in appState.tabs.first { $0.id == id } } },
            set: { appState.exportingTabID = $0?.id }
        )) { tab in
            ExportPagesSheet(tab: tab)
        }
        .sheet(item: Binding(
            get: { appState.infoTabID.flatMap { id in appState.tabs.first { $0.id == id } } },
            set: { appState.infoTabID = $0?.id }
        )) { tab in
            DocumentInfoSheet(tab: tab)
        }
        .background {
            if let tab = appState.selectedTab { RepeatedContentPresenter(tab: tab) }
        }
        .sheet(isPresented: $appState.showSettings) {
            SettingsView(settings: settings, appState: appState)
        }
        .sheet(item: $appState.availableUpdate, onDismiss: {
            if appState.updateInstalled { Updater.relaunch() }
        }) { release in
            UpdateSheet(appState: appState, release: release)
        }
        .task {
            #if DEBUG
            DebugHarness.runIfRequested(openWindow: openWindow)
            #endif
            // Let the window settle before a possible update sheet appears.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await appState.checkForUpdates(manual: false)
        }
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        if accepted {
            group.notify(queue: .main) {
                if !urls.isEmpty {
                    appState.openPDFs(urls: urls)
                }
            }
        }
        return accepted
    }
}

private struct ActiveTabContentView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settings: AppSettings
    @ObservedObject var tab: PDFTab

    /// Live width while the divider is dragged; saved to the settings when released.
    @State private var dragWidth: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if tab.showSidebar {
                    SidebarView(tab: tab, width: dragWidth ?? settings.sidebarWidth)
                        .frame(width: dragWidth ?? settings.sidebarWidth)
                        .transition(.move(edge: .leading))
                    SidebarResizeHandle(width: Binding(
                        get: { dragWidth ?? settings.sidebarWidth },
                        set: { dragWidth = $0 }
                    )) {
                        if let dragWidth { settings.sidebarWidth = dragWidth }
                        dragWidth = nil
                    }
                }

                ZStack {
                    if appState.isSplit, let left = appState.leftTab, let right = appState.rightTab {
                        HSplitView {
                            DualPaneView(appState: appState, tab: left, pane: .left,
                                         view: left.pdfView)
                                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                            DualPaneView(appState: appState, tab: right, pane: .right,
                                         view: appState.rightUsesSecondaryView ? right.makeSecondaryView() : right.pdfView)
                                .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else if let left = appState.leftTab {
                        PDFViewHost(pdfView: left.pdfView)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    if let noteSession = tab.activeNoteSession {
                        Color.black.opacity(0.18)
                            .ignoresSafeArea()
                            .onTapGesture {
                                tab.cancelNoteEdit(session: noteSession)
                            }

                        NoteEditorView(
                            session: noteSession,
                            onSave: { result in
                                tab.saveNoteEdit(session: noteSession, result: result)
                            },
                            onDelete: {
                                tab.deleteNote(session: noteSession)
                            },
                            onCancel: {
                                tab.cancelNoteEdit(session: noteSession)
                            }
                        )
                        .id(noteSession.id)
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                    }
                }
            }

            StatusBarView(tab: tab)
        }
    }
}

/// One side of the dual view (as in MacExplorer): its own tab strip, and an accent line when active.
private struct DualPaneView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var tab: PDFTab
    let pane: AppState.Pane
    let view: InteractivePDFView

    private var isActive: Bool { appState.activePane == pane }

    var body: some View {
        VStack(spacing: 0) {
            PaneTabStrip(appState: appState, pane: pane, shownTabID: tab.id, isActive: isActive)
            PDFViewHost(pdfView: view)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(isActive ? Color.accentColor : Color.clear)
                        .frame(height: 2)
                        .allowsHitTesting(false)
                }
        }
    }
}

/// The tabs of one pane: every open PDF, with this pane's one selected.
private struct PaneTabStrip: View {
    @ObservedObject var appState: AppState
    let pane: AppState.Pane
    let shownTabID: UUID
    let isActive: Bool

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(appState.tabs) { tab in
                        PaneTabChip(appState: appState, tab: tab, pane: pane,
                                    isShown: tab.id == shownTabID, isActivePane: isActive)
                    }
                }
                .padding(.horizontal, 6)
            }

            if pane == .right {
                Button(action: { appState.toggleSplit() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("İkili Görünümü Kapat (⌥⌘S)")
                .padding(.trailing, 6)
            }
        }
        .frame(height: 30)
        .background(isActive ? AnyShapeStyle(Color.accentColor.opacity(0.07)) : AnyShapeStyle(.bar))
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture { appState.activate(pane) }
    }
}

private struct PaneTabChip: View {
    @ObservedObject var appState: AppState
    @ObservedObject var tab: PDFTab
    let pane: AppState.Pane
    let isShown: Bool
    let isActivePane: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isShown ? "doc.richtext.fill" : "doc.richtext")
                .font(.system(size: 10.5))
                .foregroundStyle(isShown ? Color.accentColor : Color.secondary)
            Text(tab.title)
                .font(.system(size: 11.5, weight: isShown ? .semibold : .regular))
                .foregroundStyle(isShown ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
            if tab.hasUnsavedChanges {
                Circle().fill(Color.orange).frame(width: 5, height: 5)
            }
            if isShown || isHovering {
                Button(action: { appState.closeTab(tab.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .help("Sekmeyi Kapat")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isShown ? Color(nsColor: .controlBackgroundColor) : (isHovering ? Color.primary.opacity(0.07) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isShown && isActivePane ? Color.accentColor.opacity(0.8) : Color.primary.opacity(isShown ? 0.15 : 0),
                              lineWidth: isShown && isActivePane ? 1.2 : 0.6)
        )
        .contentShape(Rectangle())
        .onTapGesture { appState.selectTab(tab.id, in: pane) }
        .onMiddleClick { appState.closeTab(tab.id) }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(pane == .left ? String(localized: "Sağ Panelde Aç") : String(localized: "Sol Panelde Aç")) {
                appState.selectTab(tab.id, in: pane == .left ? .right : .left)
            }
            Divider()
            TabFileMenuItems(appState: appState, url: tab.url)
        }
        .help(tab.url.path)
    }
}

/// The edge between the sidebar and the document; drag to change the sidebar's width.
private struct SidebarResizeHandle: View {
    @Binding var width: Double
    let onEnd: () -> Void
    @State private var startWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let base = startWidth ?? width
                                if startWidth == nil { startWidth = width }
                                let range = AppSettings.sidebarWidthRange
                                width = min(range.upperBound, max(range.lowerBound, base + value.translation.width))
                            }
                            .onEnded { _ in
                                startWidth = nil
                                onEnd()
                            }
                    )
            }
            .zIndex(1)
    }
}

private struct StatusBarView: View {
    @ObservedObject var tab: PDFTab

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: tab.activeTool == .markup ? tab.markupStyle.systemImage : tab.activeTool.systemImage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tab.activeTool == .select ? Color.secondary : Color.accentColor)
                Text(tab.activeTool.hint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(0)

            Spacer(minLength: 8)

            if tab.hasUnsavedChanges {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                    Text("Kaydedilmemiş")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize()
            }

            Text(tab.url.lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .trailing)
                .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

/// Remembers the main window's size and place between runs.
private struct WindowFrameAutosave: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window, window.frameAutosaveName != name else { return }
            window.setFrameUsingName(name)
            window.setFrameAutosaveName(name)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct WelcomeView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Group {
                if let iconImage = AppIconLoader.loadIcon() {
                    Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 112, height: 112)
                        .shadow(color: Brand.red.opacity(0.25), radius: 16, x: 0, y: 8)
                } else {
                    Image(systemName: "doc.richtext.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Brand.red)
                }
            }

            VStack(spacing: 6) {
                Text(AppInfo.name)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                Text("Hızlı, sade ve ücretsiz PDF okuyucu ve işaretleme aracı")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button(action: { appState.openFilePanel() }) {
                    Label("PDF Dosyası Aç…", systemImage: "folder.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.red)
                .controlSize(.large)

                Button { appState.showSettings = true } label: {
                    Label("Ayarlar…", systemImage: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .controlSize(.large)
            }

            Text("veya bir ya da birden fazla PDF dosyasını bu pencereye sürükleyip bırakın")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)

            HStack(spacing: 12) {
                FeatureHint(icon: "magnifyingglass", text: "⌘F Arama")
                FeatureHint(icon: "highlighter", text: "İşaretle ve Not")
                FeatureHint(icon: "sidebar.left", text: "Sayfalar ve Yer İmleri")
                FeatureHint(icon: "rectangle.split.2x1", text: "İkili Görünüm")
                FeatureHint(icon: "moon", text: "Gece Modu")
            }
            .padding(.top, 4)

            DefaultViewerCard(settings: AppSettings.shared)

            if !appState.recentFiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Son Açılanlar")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Temizle") {
                            appState.clearRecentFiles()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 6)

                    VStack(spacing: 2) {
                        ForEach(appState.recentFiles.prefix(6), id: \.self) { url in
                            RecentFileRow(url: url) {
                                appState.openPDFs(urls: [url])
                            }
                        }
                    }
                }
                .frame(width: 440)
                .padding(10)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            }

            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .top) { BrandStripe() }
    }
}

/// Offers, on the start screen only, to make MacPdf the app that opens PDF files. Hidden once
/// MacPdf is the default, after "Don't show again", and when running from a translocated copy
/// (an app opened straight from Downloads lives at a temporary path macOS would not keep).
private struct DefaultViewerCard: View {
    @ObservedObject var settings: AppSettings
    @State private var isDefault = DefaultPDFViewer.isMacPdf
    @State private var isWorking = false

    private var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    var body: some View {
        if !isDefault && !settings.hideDefaultViewerPrompt && !isTranslocated {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 22))
                    .foregroundStyle(Brand.red)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("PDF dosyaları MacPdf ile açılsın mı?")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Şu an başka bir uygulamayla açılıyorlar. Bunu sonra Ayarlar › Genel'den de değiştirebilirsiniz.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Varsayılan Yap") {
                        isWorking = true
                        DefaultPDFViewer.makeMacPdfDefault {
                            isWorking = false
                            isDefault = DefaultPDFViewer.isMacPdf
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.red)
                    .controlSize(.small)
                    .disabled(isWorking)
                    Button("Bir daha gösterme") { settings.hideDefaultViewerPrompt = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            .frame(width: 440)
            .padding(12)
            .background(Brand.red.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Brand.red.opacity(0.18), lineWidth: 0.75)
            )
            // The choice may have changed elsewhere (Finder's Get Info, another app).
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                isDefault = DefaultPDFViewer.isMacPdf
            }
        }
    }
}

private struct FeatureHint: View {
    let icon: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(Brand.red)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.04))
        .clipShape(Capsule())
    }
}

private struct RecentFileRow: View {
    let url: URL
    let onOpen: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 13))
                    .foregroundStyle(Brand.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovering ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}
