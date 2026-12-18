import SwiftUI

struct ToolbarView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settings: AppSettings
    @ObservedObject var tab: PDFTab

    @State private var pageInput: String = ""
    @State private var isEditingPage: Bool = false
    @State private var showAnnotationsPopover: Bool = false
    @State private var draggedItem: ToolbarItemID?
    /// Button and icon size, from Settings › Toolbar.
    private var s: CGFloat { CGFloat(settings.toolbarIconScale) }
    @State private var dropTarget: ToolbarItemID?
    @FocusState private var isSearchFocused: Bool

    private var searchCounterText: String {
        let trimmed = tab.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if tab.searchResults.isEmpty {
            return "0"
        }
        return "\(tab.currentSearchIndex + 1)/\(tab.searchResults.count)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if settings.isToolbarEditMode { editBanner }
            toolbar
        }
        .environment(\.toolbarScale, s)
    }

    private var editBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3").foregroundStyle(.orange)
            Text("Araç Çubuğu Düzenleme Modu:")
                .font(.system(size: 11, weight: .bold))
            Text("Okları ya da sürükleyip bırakmayı kullanarak sıralayın; gizlemek ya da göstermek için göz simgesine tıklayın.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if !settings.hiddenToolbarItems.isEmpty {
                Button("Tümünü Göster (\(settings.hiddenToolbarItems.count) gizli)") { settings.hiddenToolbarItems = [] }
                    .controlSize(.small)
            }
            Button("Varsayılana Sıfırla") { settings.resetToolbar() }
                .controlSize(.small)
            Button("Bitti") { withAnimation(.easeInOut(duration: 0.15)) { settings.isToolbarEditMode = false } }
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Color.orange.opacity(0.10))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var toolbar: some View {
        HStack(spacing: 0 * s) {
        ViewThatFits(in: .horizontal) {
            toolbarContent(compact: false)
            toolbarContent(compact: true)
            ScrollView(.horizontal, showsIndicators: false) {
                toolbarContent(compact: true)
            }
        }
            Divider().frame(height: 18 * s)
            trailingControls
                .padding(.leading, 6 * s)
                .padding(.trailing, 10 * s)
        }
        .frame(height: 38 * s)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .onChange(of: tab.searchFocusTrigger) { _, _ in
            isSearchFocused = true
        }
    }

    @ViewBuilder
    private func toolbarContent(compact: Bool) -> some View {
        let items = settings.isToolbarEditMode
            ? settings.toolbarOrder
            : settings.toolbarOrder.filter { settings.isToolbarItemVisible($0) }
        HStack(spacing: (compact ? 6 : 8) * s) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index > 0 {
                    Divider().frame(height: 18 * s)
                }
                itemWrapper(item, compact: compact)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10 * s)
        .padding(.trailing, 4 * s)
    }

    /// Customize and Settings stay on the toolbar so a hidden item can always be brought back.
    private var trailingControls: some View {
        HStack(spacing: 3 * s) {
            ToolbarIconButton(
                systemName: "slider.horizontal.3",
                isActive: settings.isToolbarEditMode,
                help: settings.isToolbarEditMode ? String(localized: "Özelleştirmeyi bitir") : String(localized: "Araç çubuğunu özelleştir")
            ) {
                withAnimation(.easeInOut(duration: 0.15)) { settings.isToolbarEditMode.toggle() }
            }

            Button { appState.showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13 * s, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 26 * s, height: 24 * s)
                    .background(
                        RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
            }
            .buttonStyle(.plain)
            .help("Ayarlar (⌘,)")
        }
        .fixedSize()
    }

    // MARK: - Edit mode (as in MacNote++): move with the arrows or by dragging, hide with the eye

    @ViewBuilder
    private func itemWrapper(_ item: ToolbarItemID, compact: Bool) -> some View {
        if settings.isToolbarEditMode {
            let visible = settings.isToolbarItemVisible(item)
            let isTarget = dropTarget == item
            HStack(spacing: 3 * s) {
                Button { settings.moveToolbarItem(item, by: -1) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 8 * s, weight: .bold))
                        .foregroundStyle(.secondary).frame(width: 10 * s, height: 22 * s)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Sola taşı: \(item.title)"))

                itemContent(item, compact: compact)
                    .opacity(visible ? 1 : 0.35)
                    .allowsHitTesting(false)

                Button { settings.toggleToolbarItem(item) } label: {
                    Image(systemName: visible ? "eye.fill" : "eye.slash.fill")
                        .font(.system(size: 10 * s, weight: .bold))
                        .foregroundStyle(visible ? Color.green : Color.red)
                        .frame(width: 18 * s, height: 22 * s)
                }
                .buttonStyle(.plain)
                .help(visible ? String(localized: "Gizle: \(item.title)") : String(localized: "Göster: \(item.title)"))

                Button { settings.moveToolbarItem(item, by: 1) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 8 * s, weight: .bold))
                        .foregroundStyle(.secondary).frame(width: 10 * s, height: 22 * s)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Sağa taşı: \(item.title)"))
            }
            .padding(.horizontal, 4 * s)
            .padding(.vertical, 1 * s)
            .background(
                RoundedRectangle(cornerRadius: 6 * s)
                    .fill(isTarget ? Color.accentColor.opacity(0.25) : (visible ? Color.accentColor.opacity(0.08) : Color.red.opacity(0.08)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6 * s)
                    .strokeBorder(isTarget ? Color.orange : (visible ? Color.accentColor.opacity(0.45) : Color.red.opacity(0.45)),
                                  style: StrokeStyle(lineWidth: isTarget ? 2 : 1, dash: visible ? [] : [3, 2]))
            )
            .fixedSize()
            .onDrag {
                draggedItem = item
                return NSItemProvider(object: item.rawValue as NSString)
            }
            .onDrop(of: [.text], delegate: ToolbarDropDelegate(target: item, dragged: $draggedItem,
                                                               dropTarget: $dropTarget, settings: settings))
        } else {
            itemContent(item, compact: compact)
        }
    }

    @ViewBuilder
    private func itemContent(_ item: ToolbarItemID, compact: Bool) -> some View {
        switch item {
        case .file:
            HStack(spacing: 3 * s) {
                ToolbarIconButton(
                    systemName: "sidebar.left",
                    isActive: tab.showSidebar,
                    help: tab.showSidebar ? String(localized: "Kenar Çubuğunu Gizle (⌥⌘B)") : String(localized: "Sayfaları ve Yer İmlerini Göster (⌥⌘B)")
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        tab.toggleSidebar()
                    }
                }

                ToolbarIconButton(
                    systemName: "folder.badge.plus",
                    help: String(localized: "PDF Aç (⌘O)")
                ) {
                    appState.openFilePanel()
                }

                ToolbarIconButton(
                    systemName: "square.and.arrow.down",
                    badgeDot: tab.hasUnsavedChanges,
                    help: String(localized: "Kaydet (⌘S)")
                ) {
                    appState.saveCurrentTab()
                }

                ToolbarIconButton(
                    systemName: "printer",
                    help: String(localized: "Yazdır (⌘P)")
                ) {
                    appState.printCurrentTab()
                }
            }
            .fixedSize()

        case .history:
            HStack(spacing: 2 * s) {
                ToolbarIconButton(
                    systemName: "arrow.backward",
                    disabled: !tab.canGoBack,
                    help: String(localized: "Önceki Konuma Dön (⌘[)")
                ) {
                    tab.goBack()
                }
                ToolbarIconButton(
                    systemName: "arrow.forward",
                    disabled: !tab.canGoForward,
                    help: String(localized: "Sonraki Konuma Git (⌘])")
                ) {
                    tab.goForward()
                }
            }
            .fixedSize()

        case .pages:
            HStack(spacing: 2 * s) {
                ToolbarIconButton(
                    systemName: "chevron.left",
                    disabled: tab.currentPageIndex <= 0,
                    help: String(localized: "Önceki Sayfa")
                ) {
                    tab.previousPage()
                }

                HStack(spacing: 3 * s) {
                    TextField("", text: Binding(
                        get: { isEditingPage ? pageInput : "\(tab.currentPageIndex + 1)" },
                        set: { pageInput = $0; isEditingPage = true }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5 * s, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .frame(width: 34 * s)
                    .padding(.vertical, 3 * s)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 5 * s, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5 * s, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
                    .onSubmit {
                        commitPageInput()
                    }

                    Text("/\(tab.pageCount)")
                        .font(.system(size: 11.5 * s, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: 34 * s, alignment: .leading)
                }

                ToolbarIconButton(
                    systemName: "chevron.right",
                    disabled: tab.currentPageIndex >= max(0, tab.pageCount - 1),
                    help: String(localized: "Sonraki Sayfa")
                ) {
                    tab.nextPage()
                }
            }
            .fixedSize()

        case .zoom:
            HStack(spacing: 2 * s) {
                ToolbarIconButton(
                    systemName: "minus.magnifyingglass",
                    help: String(localized: "Uzaklaştır (⌘-)")
                ) {
                    tab.zoomOut()
                }

                Menu {
                    Button("Tam Sayfayı Sığdır") { tab.fitPage() }
                    Button("Genişliğe Sığdır") { tab.fitWidth() }
                    Button("Gerçek Boyut (%100)") { tab.zoomActualSize() }
                    Divider()
                    ForEach([50, 75, 100, 125, 150, 200], id: \.self) { pct in
                        Button {
                            tab.activeView.zoomToScale(CGFloat(pct) / 100.0)
                        } label: {
                            Text(verbatim: "%\(pct)")
                        }
                    }
                } label: {
                    Text("%\(Int(round(tab.scaleFactor * 100)))")
                        .font(.system(size: 11.5 * s, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .frame(width: 48 * s)
                        .padding(.vertical, 4 * s)
                        .background(Color.primary.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 6 * s, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .frame(width: 54 * s)
                .help("Yakınlaştırma Oranı (⌘ + Fare Tekerleği)")

                ToolbarIconButton(
                    systemName: "plus.magnifyingglass",
                    help: String(localized: "Yakınlaştır (⌘+)")
                ) {
                    tab.zoomIn()
                }

                // The zoom tool: frame an area to fit it into the window
                ToolbarIconButton(
                    systemName: AnnotationTool.zoom.systemImage,
                    isActive: tab.activeTool == .zoom,
                    help: "\(AnnotationTool.zoom.title) (⌥⌘6) — \(AnnotationTool.zoom.hint)"
                ) {
                    tab.activeTool = tab.activeTool == .zoom ? AppSettings.shared.nonZoomDefaultTool : .zoom
                }
            }
            .fixedSize()

        case .tools:
            HStack(spacing: 2 * s) {
                ForEach(AnnotationTool.allCases.filter { $0 != .zoom }) { tool in
                    Button(action: {
                        if tool == .markup && tab.activeTool != .markup {
                            if tab.activeSelectionView.highlightCurrentSelection(color: tab.highlightColor, style: tab.markupStyle) {
                                return
                            }
                        }
                        tab.activeTool = tool
                    }) {
                        HStack(spacing: 4 * s) {
                            Image(systemName: tool == .markup ? tab.markupStyle.systemImage : tool.systemImage)
                                .font(.system(size: 12 * s, weight: .medium))
                            if !compact {
                                Text(tool.title)
                                    .font(.system(size: 11.5 * s, weight: tab.activeTool == tool ? .semibold : .regular))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .padding(.horizontal, (compact ? 7 : 8) * s)
                        .frame(height: 24 * s)
                        .background(
                            RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                                .fill(tab.activeTool == tool ? Color.accentColor.opacity(0.20) : Color.clear)
                        )
                        .foregroundStyle(tab.activeTool == tool ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("\(tool.title) (⌥⌘\(String(tool.shortcutDigit))) — \(tool.hint)")
                }
            }
            .padding(2 * s)
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 7 * s, style: .continuous))
            .fixedSize()

        case .markup:
            HStack(spacing: 3 * s) {
                MarkupPickerButton(tab: tab)
                ToolbarIconButton(
                    systemName: "list.bullet.rectangle",
                    isActive: showAnnotationsPopover,
                    help: String(localized: "Notlar ve İşaretler")
                ) {
                    showAnnotationsPopover.toggle()
                }
                .popover(isPresented: $showAnnotationsPopover, arrowEdge: .bottom) {
                    AnnotationsListPopover(tab: tab) {
                        showAnnotationsPopover = false
                    }
                }
                ToolbarIconButton(
                    systemName: "arrow.uturn.backward",
                    disabled: !tab.canUndo,
                    help: String(localized: "Geri Al (⌘Z)")
                ) {
                    tab.performUndo()
                }
            }
            .fixedSize()

        case .rotate:
            HStack(spacing: 2 * s) {
                ToolbarIconButton(systemName: "rotate.left", help: String(localized: "Sayfayı Sola Döndür (⌘L)")) {
                    tab.rotateCurrentPage(by: -90)
                }
                ToolbarIconButton(systemName: "rotate.right", help: String(localized: "Sayfayı Sağa Döndür (⌘R)")) {
                    tab.rotateCurrentPage(by: 90)
                }
            }
            .fixedSize()

        case .search:
            HStack(spacing: 3 * s) {
                HStack(spacing: 5 * s) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5 * s))
                        .foregroundStyle(.secondary)

                    TextField("PDF içinde ara…", text: $tab.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12 * s))
                        .frame(maxWidth: .infinity)
                        .focused($isSearchFocused)
                        .onSubmit {
                            if NSEvent.modifierFlags.contains(.shift) {
                                tab.previousSearchResult()
                            } else {
                                tab.nextSearchResult()
                            }
                        }
                        .onChange(of: tab.searchQuery) { _, newValue in
                            tab.performSearch(query: newValue)
                        }
                        .onExitCommand {
                            tab.clearSearch()
                            isSearchFocused = false
                        }

                    if !searchCounterText.isEmpty {
                        Text(searchCounterText)
                            .font(.system(size: 10.5 * s, design: .monospaced))
                            .foregroundStyle(tab.searchResults.isEmpty ? Color.red.opacity(0.85) : Color.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }

                    if !tab.searchQuery.isEmpty {
                        Button(action: {
                            tab.clearSearch()
                        }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11 * s))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Aramayı Temizle")
                    }
                }
                .padding(.horizontal, 7 * s)
                .frame(width: (compact ? 140 : 185) * s, height: 24 * s)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 7 * s, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7 * s, style: .continuous)
                        .strokeBorder(
                            isSearchFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.14),
                            lineWidth: isSearchFocused ? 1.2 : 0.6
                        )
                )

                ToolbarIconButton(
                    systemName: "chevron.up",
                    disabled: tab.searchResults.isEmpty,
                    help: String(localized: "Önceki Arama Sonucu (⇧⌘G)")
                ) {
                    tab.previousSearchResult()
                }

                ToolbarIconButton(
                    systemName: "chevron.down",
                    disabled: tab.searchResults.isEmpty,
                    help: String(localized: "Sonraki Arama Sonucu (⌘G)")
                ) {
                    tab.nextSearchResult()
                }

                Button(action: {
                    tab.highlightAllSearchMatches.toggle()
                }) {
                    HStack(spacing: 3 * s) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11 * s, weight: .semibold))
                        if !compact {
                            Text("Vurgula")
                                .font(.system(size: 11 * s, weight: tab.highlightAllSearchMatches ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, (compact ? 7 : 8) * s)
                    .frame(height: 24 * s)
                    .background(
                        RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                            .fill(tab.highlightAllSearchMatches ? Color.yellow.opacity(0.30) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                            .strokeBorder(
                                tab.highlightAllSearchMatches ? Color.orange.opacity(0.55) : Color.primary.opacity(0.10),
                                lineWidth: 0.75
                            )
                    )
                    .foregroundStyle(tab.highlightAllSearchMatches ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(tab.highlightAllSearchMatches ? String(localized: "Bulunan Tüm Eşleşmeleri Vurgula (Açık)") : String(localized: "Bulunan Tüm Eşleşmeleri Vurgula (Kapalı)"))
            }
            .fixedSize()

        case .readingMode:
            Menu {
                Picker("Okuma Modu", selection: Binding(
                    get: { settings.readingMode },
                    set: { appState.setReadingMode($0) }
                )) {
                    ForEach(ReadingMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.systemImage).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: settings.readingMode.systemImage)
                    .font(.system(size: 13 * s, weight: .medium))
                    .foregroundStyle(settings.readingMode == .normal ? Color.primary : Color.accentColor)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26 * s, height: 24 * s)
            .background(
                RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                    .fill(settings.readingMode == .normal ? Color.clear : Color.accentColor.opacity(0.18))
            )
            .help("Okuma Modu: Normal, Gece veya Sepya (⌥⌘N)")

        case .split:
            ToolbarIconButton(
                systemName: "rectangle.split.2x1",
                isActive: appState.isSplit,
                help: appState.isSplit ? String(localized: "İkili Görünümü Kapat (⌥⌘S)") : String(localized: "İkili Görünüm: İki PDF'i ya da aynı PDF'in iki yerini yan yana inceleyin (⌥⌘S)")
            ) {
                appState.toggleSplit()
            }

        case .fullScreen:
            ToolbarIconButton(
                systemName: appState.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                isActive: appState.isFullScreen,
                help: appState.isFullScreen ? String(localized: "Tam Ekrandan Çık (⌃⌘F)") : String(localized: "Tam Ekran (⌃⌘F)")
            ) {
                appState.toggleFullScreen()
            }
        }
    }

    private func commitPageInput() {
        isEditingPage = false
        if let num = Int(pageInput.trimmingCharacters(in: .whitespaces)), num >= 1 && num <= tab.pageCount {
            tab.goToPage(num - 1)
        }
    }
}

struct ToolbarIconButton: View {
    @Environment(\.toolbarScale) private var s
    let systemName: String
    var isActive: Bool = false
    var disabled: Bool = false
    var badgeDot: Bool = false
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemName)
                    .font(.system(size: 13 * s, weight: .medium))
                    .foregroundStyle(
                        isActive
                            ? Color.accentColor
                            : (disabled ? Color.secondary.opacity(0.38) : Color.primary)
                    )
                    .frame(width: 26 * s, height: 24 * s)
                    .background(
                        RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                            .fill(
                                isActive
                                    ? Color.accentColor.opacity(0.18)
                                    : (isHovering && !disabled ? Color.primary.opacity(0.08) : Color.primary.opacity(disabled ? 0.03 : 0.0))
                            )
                    )

                if badgeDot {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6 * s, height: 6 * s)
                        .offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            isHovering = hovering
        }
        .help(help)
    }
}

/// One button for the markup style and colour; its menu lists them one under the other.
private struct MarkupPickerButton: View {
    @Environment(\.toolbarScale) private var s
    @ObservedObject var tab: PDFTab
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 4 * s) {
                Image(systemName: tab.markupStyle.systemImage)
                    .font(.system(size: 12 * s, weight: .medium))
                Circle()
                    .fill(tab.highlightColor.swatchColor)
                    .frame(width: 11 * s, height: 11 * s)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.6))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8 * s, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7 * s)
            .frame(height: 24 * s)
            .background(
                RoundedRectangle(cornerRadius: 7 * s, style: .continuous)
                    .fill(isOpen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(String(localized: "İşaretleme biçimi ve rengi: \(tab.markupStyle.title), \(tab.highlightColor.title)"))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                header("Biçim")
                ForEach(MarkupStyle.allCases) { style in
                    row(selected: tab.markupStyle == style) {
                        Image(systemName: style.systemImage).frame(width: 18)
                        Text(style.title)
                    } action: {
                        tab.markupStyle = style
                        _ = tab.activeSelectionView.highlightCurrentSelection(color: tab.highlightColor, style: style)
                    }
                }
                Divider().padding(.vertical, 4)
                header("Renk")
                ForEach(HighlightColor.allCases) { color in
                    row(selected: tab.highlightColor == color) {
                        Circle()
                            .fill(color.swatchColor)
                            .frame(width: 13, height: 13)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.6))
                            .frame(width: 18)
                        Text(color.title)
                    } action: {
                        tab.highlightColor = color
                        _ = tab.activeSelectionView.highlightCurrentSelection(color: color, style: tab.markupStyle)
                    }
                }
            }
            .padding(8)
            .frame(width: 200)
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 2)
    }

    private func row<Label: View>(selected: Bool, @ViewBuilder label: () -> Label, action: @escaping () -> Void) -> some View {
        MarkupRow(selected: selected, label: label(), action: action)
    }
}

private struct MarkupRow<Label: View>: View {
    let selected: Bool
    let label: Label
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Color.accentColor.opacity(0.15) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Dropping one toolbar item on another puts it in that item's place.
private struct ToolbarDropDelegate: DropDelegate {
    let target: ToolbarItemID
    @Binding var dragged: ToolbarItemID?
    @Binding var dropTarget: ToolbarItemID?
    let settings: AppSettings

    func dropEntered(info: DropInfo) {
        if dragged != nil && dragged != target { dropTarget = target }
    }

    func dropExited(info: DropInfo) {
        if dropTarget == target { dropTarget = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil; dropTarget = nil }
        guard let item = dragged else { return false }
        withAnimation(.easeInOut(duration: 0.15)) { settings.moveToolbarItem(item, before: target) }
        return true
    }
}

/// Scale for the toolbar's buttons and icons (Settings › Toolbar), as in MacNote++.
private struct ToolbarScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var toolbarScale: CGFloat {
        get { self[ToolbarScaleKey.self] }
        set { self[ToolbarScaleKey.self] = newValue }
    }
}
