import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// MacPdf › Ayarlar (⌘,): a sheet on the main window, in the style of MacNote++.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case general, display, toolbar, tools, updates
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return String(localized: "Genel")
            case .display: return String(localized: "Görüntü")
            case .toolbar: return String(localized: "Araç Çubuğu")
            case .tools: return String(localized: "Araçlar ve Kısayollar")
            case .updates: return String(localized: "Güncellemeler")
            }
        }

        var systemImage: String {
            switch self {
            case .general: return "gearshape"
            case .display: return "doc.richtext"
            case .toolbar: return "menubar.rectangle"
            case .tools: return "keyboard"
            case .updates: return "arrow.triangle.2.circlepath"
            }
        }
    }

    @State private var tab: Tab = .general

    init(settings: AppSettings, appState: AppState) {
        self.settings = settings
        self.appState = appState
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["MACPDF_SETTINGS_TAB"], let t = Tab(rawValue: name) {
            _tab = State(initialValue: t)
        }
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            HStack(spacing: 8) {
                ForEach(Tab.allCases) { item in tabButton(item) }
            }

            Divider()

            // The body scrolls, so nothing is ever cut off.
            ScrollView(.vertical, showsIndicators: true) {
                Group {
                    switch tab {
                    case .general: GeneralSettings(settings: settings, appState: appState)
                    case .display: DisplaySettings(settings: settings, appState: appState)
                    case .toolbar: ToolbarSettings(settings: settings)
                    case .tools: ToolSettings(settings: settings)
                    case .updates: UpdateSettings(settings: settings, appState: appState)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Text("Tüm tercihler otomatik olarak anında kaydedilir.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Kapat") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(width: 780, height: 620)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "gearshape.2.fill")
                .font(.system(size: 20))
                .foregroundStyle(Brand.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacPdf Ayarları")
                    .font(.system(size: 15, weight: .bold))
                Text("Görünümü, açılış davranışını, araçları ve güncellemeleri yönetin")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Kapat (Esc)")
        }
    }

    private func tabButton(_ item: Tab) -> some View {
        let active = tab == item
        return Button { tab = item } label: {
            HStack(spacing: 6) {
                Image(systemName: item.systemImage)
                Text(verbatim: item.title).fontWeight(active ? .bold : .medium)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.system(size: 12))
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.accentColor : Color.secondary.opacity(0.14)))
            .foregroundStyle(active ? Color.white : Color.primary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Building blocks

/// A rounded box holding one group of settings.
private struct SettingsBox<Content: View>: View {
    let title: LocalizedStringKey?
    @ViewBuilder let content: Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
        }
    }
}

/// "Label:" in a fixed column, then the control.
private struct SettingsRow<Control: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder let control: Control

    init(_ label: LocalizedStringKey, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 190, alignment: .leading)
            control
            Spacer(minLength: 0)
        }
    }
}

/// A toggle with an optional explanation under it.
private struct SettingsToggle: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey?
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: $isOn)
                .font(.system(size: 12, weight: .semibold))
            if let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}

private func caption(_ text: LocalizedStringKey) -> some View {
    Text(text)
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
}

// MARK: - Genel

private struct GeneralSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var appState: AppState
    @State private var language = AppLanguage.saved
    @State private var isDefaultViewer = DefaultPDFViewer.isMacPdf

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsBox {
                SettingsRow("Uygulama dili (Language):") {
                    Picker("", selection: $language) {
                        ForEach(AppLanguage.allCases) { Text(verbatim: "\($0.flag)  \($0.title)").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .onChange(of: language) { _, new in new.save() }
                }
                if language != AppLanguage.atLaunch {
                    // In the chosen language: someone switching away from a language they cannot
                    // read must still find the button.
                    let next = language.bundle
                    HStack {
                        Text(String(localized: "Yeni dil MacPdf yeniden açıldığında geçerli olur.", bundle: next))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button(String(localized: "Şimdi Yeniden Başlat", bundle: next)) { relaunch() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }

                Divider()

                SettingsRow("Görünüm:") {
                    Picker("", selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
            }

            SettingsBox("Oturum") {
                SettingsToggle(title: "Açılışta son oturumdaki sekmeleri yeniden aç",
                               note: "İkili görünüm ve hangi belgenin açık olduğu da geri gelir.",
                               isOn: $settings.restoreSession)
                SettingsToggle(title: "Her PDF'te kalınan sayfayı ve yakınlaştırmayı hatırla",
                               note: "Kapatırken açık sekmeler ve her belgede kalınan yer kaydedilir; PDF dosyalarının kendisi değişmez.",
                               isOn: $settings.rememberPositions)
                    .onChange(of: settings.rememberPositions) { _, on in
                        if !on { SessionStore.clearPositions() }
                    }
                SettingsToggle(title: "Atlamalardan sonra geri ve ileri dönmek için konum geçmişi tut",
                               note: "İçindekilerden, sayfa numarasından ya da bağlantıdan atlamadan önceki yer hatırlanır (⌘[ ve ⌘]). Kapatınca geçmiş silinir ve tutulmaz.",
                               isOn: $settings.keepJumpHistory)
                    .onChange(of: settings.keepJumpHistory) { _, on in
                        if !on { appState.tabs.forEach { $0.clearJumpHistory() } }
                    }
            }

            SettingsBox("Son Açılan Dosyalar") {
                SettingsRow("Menüde tutulacak dosya sayısı:") {
                    Picker("", selection: $settings.maxRecentFiles) {
                        ForEach([5, 10, 15, 20], id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 90)
                    .onChange(of: settings.maxRecentFiles) { _, _ in appState.trimRecentFilesToLimit() }
                }
                HStack {
                    Text("Kayıtlı geçmiş: \(appState.recentFiles.count) dosya")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Listeyi Temizle") { appState.clearRecentFiles() }
                        .controlSize(.small)
                        .disabled(appState.recentFiles.isEmpty)
                }
            }

            SettingsBox("Varsayılan PDF Uygulaması") {
                HStack {
                    if isDefaultViewer {
                        Label("PDF dosyaları MacPdf ile açılıyor", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.green)
                    } else {
                        Text("PDF dosyaları başka bir uygulamayla açılıyor.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("MacPdf'i Varsayılan Yap") {
                        DefaultPDFViewer.makeMacPdfDefault { isDefaultViewer = DefaultPDFViewer.isMacPdf }
                    }
                    .controlSize(.small)
                    .disabled(isDefaultViewer)
                }
                caption("macOS seçiminizi onaylamanızı isteyebilir.")
            }
        }
        .onAppear { isDefaultViewer = DefaultPDFViewer.isMacPdf }
    }

    private func relaunch() {
        appState.saveSession()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// Which app opens PDF files.
enum DefaultPDFViewer {
    static var isMacPdf: Bool {
        guard let current = NSWorkspace.shared.urlForApplication(toOpen: .pdf) else { return false }
        return Bundle(url: current)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    static func makeMacPdfDefault(completion: @escaping @MainActor () -> Void) {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: .pdf) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }
}

// MARK: - Görüntü

private struct DisplaySettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsBox("Yeni açılan PDF") {
                SettingsRow("Açılış yakınlaştırması:") {
                    Picker("", selection: $settings.defaultZoomMode) {
                        ForEach(DefaultZoomMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }
                if settings.defaultZoomMode == .custom {
                    SettingsRow("Özel oran:") {
                        Slider(value: $settings.customZoomPercent, in: 50...200, step: 5)
                            .frame(width: 180)
                        Text(verbatim: "%\(Int(settings.customZoomPercent))")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .frame(width: 50, alignment: .leading)
                    }
                }
                caption("Kalınan yer hatırlanıyorsa belge o yerde ve o yakınlaştırmayla açılır.")
            }

            SettingsBox("Sayfalar") {
                SettingsRow("Sayfa düzeni:") {
                    Picker("", selection: $settings.displayLayout) {
                        ForEach(PDFDisplayLayout.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
                SettingsRow("Sayfaların arkası:") {
                    Picker("", selection: $settings.backdropStyle) {
                        ForEach(PageBackdropStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
                SettingsRow("Okuma modu:") {
                    Picker("", selection: Binding(get: { settings.readingMode }, set: { appState.setReadingMode($0) })) {
                        ForEach(ReadingMode.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
                Divider()
                SettingsToggle(title: "Sayfalar arasında boşluk göster", isOn: $settings.showPageBreaks)
            }

            SettingsBox("Kenar Çubuğu") {
                SettingsToggle(title: "Yer imi olan PDF'lerde kenar çubuğunu otomatik aç", isOn: $settings.autoOpenSidebar)
                SettingsRow("Genişlik:") {
                    Slider(value: $settings.sidebarWidth, in: AppSettings.sidebarWidthRange)
                        .frame(width: 180)
                    Text(verbatim: "\(Int(settings.sidebarWidth)) pt")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .frame(width: 60, alignment: .leading)
                }
                caption("Kenar çubuğunun kenarını sürükleyerek de genişliğini değiştirebilirsiniz.")
            }

            HStack {
                Button("Varsayılanlara Sıfırla") {
                    settings.resetToDefaults()
                    appState.applySettingsToOpenTabs(applyZoom: true)
                }
                Spacer()
                Button("Açık Sekmelere Şimdi Uygula") {
                    appState.applySettingsToOpenTabs(applyZoom: true)
                }
                .disabled(appState.tabs.isEmpty)
            }
            .controlSize(.small)
        }
        .onChange(of: settings.displayLayout) { _, _ in appState.applySettingsToOpenTabs(applyZoom: false) }
        .onChange(of: settings.backdropStyle) { _, _ in appState.applySettingsToOpenTabs(applyZoom: false) }
        .onChange(of: settings.showPageBreaks) { _, _ in appState.applySettingsToOpenTabs(applyZoom: false) }
    }
}

// MARK: - Araçlar ve Kısayollar

private struct ToolSettings: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsBox("Yeni açılan PDF") {
                SettingsRow("Başlangıç aracı:") {
                    Picker("", selection: $settings.defaultTool) {
                        ForEach(AnnotationTool.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                SettingsRow("İşaretleme biçimi:") {
                    Picker("", selection: $settings.defaultMarkupStyle) {
                        ForEach(MarkupStyle.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                SettingsRow("İşaret rengi:") {
                    HStack(spacing: 8) {
                        ForEach(HighlightColor.allCases) { color in
                            Button { settings.defaultHighlightColor = color } label: {
                                Circle()
                                    .fill(Color(nsColor: color.nsColor.withAlphaComponent(1)))
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(settings.defaultHighlightColor == color ? 0.75 : 0.15),
                                                                   lineWidth: settings.defaultHighlightColor == color ? 2 : 0.7))
                            }
                            .buttonStyle(.plain)
                            .help(color.title)
                        }
                    }
                }
                Divider()
                SettingsToggle(title: "Bulunan tüm eşleşmeleri vurgula",
                               note: "Aramada bulunan her yer sayfada renklendirilir; araç çubuğundaki Vurgula düğmesiyle de açılıp kapanır.",
                               isOn: $settings.defaultHighlightAllSearch)
            }

            SettingsBox("Klavye kısayolları") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    shortcut("⌥⌘0 … ⌥⌘7", "Kaydır, Seç, İşaretle, Not, Metin, Bölge, Yakınlaştır, Sil araçları")
                    shortcut("⌫", "Seçili metni ya da Sil aracıyla seçilenleri siler")
                    shortcut("⌘I", "Belge bilgilerini gösterir")
                    shortcut("Boşluk + sürükle", "Her araçta sayfayı kaydırır")
                    shortcut("Tekerleğe bas + sürükle", "Her araçta sayfayı kaydırır")
                    shortcut("Sağ tık + sürükle", "Her araçta sayfayı kaydırır; sürüklemeden tıklamak menüyü açar")
                    shortcut("⌘ + tekerlek", "İmlecin olduğu yere yakınlaştırır")
                    shortcut("⌘[ / ⌘]", "Önceki / sonraki konum")
                    shortcut("⌥⌘S", "İkili görünüm")
                    shortcut("⌥⌘← / ⌥⌘→", "Etkin paneli değiştir")
                    shortcut("⌘L / ⌘R", "Sayfayı sola / sağa döndür")
                    shortcut("⇧⌘H", "Seçili metni işaretle")
                    shortcut("⌥⌘N", "Okuma modunu değiştir")
                    shortcut("Orta tık", "Sekmeyi kapatır")
                }
            }
        }
    }

    private func shortcut(_ keys: String, _ text: LocalizedStringKey) -> some View {
        GridRow {
            Text(verbatim: keys)
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Güncellemeler

private struct UpdateSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var appState: AppState
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsBox {
                SettingsToggle(title: "Güncellemeleri her gün otomatik denetle",
                               note: "Yalnızca gitlab.com/freeware2/macpdf adresindeki son sürüm bilgisine bakılır; güncelleme yalnızca siz onaylayınca kurulur.",
                               isOn: $settings.checkUpdates)
                Divider()
                HStack(spacing: 10) {
                    Button("Şimdi Denetle") {
                        checking = true
                        Task {
                            await appState.checkForUpdates(manual: true)
                            checking = false
                        }
                    }
                    .disabled(checking)
                    if checking { ProgressView().controlSize(.small) }
                    Spacer()
                    Text(AppInfo.versionDisplay)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

// MARK: - Toolbar (as in MacNote++)

private struct ToolbarSettings: View {
    @ObservedObject var settings: AppSettings
    @State private var dragged: ToolbarItemID?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsBox {
                HStack {
                    Toggle("Araç çubuğu üzerinde canlı düzenleme modu", isOn: $settings.isToolbarEditMode)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("Tümünü Göster") { settings.hiddenToolbarItems = [] }
                        .controlSize(.small)
                        .disabled(settings.hiddenToolbarItems.isEmpty)
                    Button("Varsayılana Sıfırla") { settings.resetToolbar() }
                        .controlSize(.small)
                }
                caption("Düzenleme modunda araç çubuğundaki her grubu oklarla ya da sürükleyerek taşıyabilir, göz simgesiyle gizleyebilirsiniz. Araç çubuğunun sağındaki özelleştir düğmesi de bu modu açar.")
                Divider()
                iconSize
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Araç çubuğu düğmeleri (\(ToolbarItemID.allCases.count - settings.hiddenToolbarItems.count) / \(ToolbarItemID.allCases.count) görünür)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Spacer()
                    Text("İşaretini kaldırarak gizleyin, sürükleyerek sıralayın")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 4) {
                    ForEach(Array(settings.toolbarOrder.enumerated()), id: \.element) { index, item in
                        row(item, index: index)
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
            }
        }
    }

    /// As in MacNote++: larger buttons for big, high-resolution displays. The toolbar follows the
    /// slider live; the row below shows the same buttons for when the toolbar is behind this window.
    private var iconSize: some View {
        let range = AppSettings.toolbarIconScaleRange
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Simge boyutu")
                    .font(.system(size: 12, weight: .semibold))
                Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                Slider(value: $settings.toolbarIconScale, in: range, step: 0.05)
                    .frame(minWidth: 180)
                Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                Text(verbatim: "%\(Int((settings.toolbarIconScale * 100).rounded()))")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
                Button("Varsayılan") { settings.toolbarIconScale = 1.0 }
                    .controlSize(.small)
                    .disabled(settings.toolbarIconScale == 1.0)
            }
            HStack(spacing: 3 * settings.toolbarIconScale) {
                ToolbarIconButton(systemName: "sidebar.left", help: "") {}
                ToolbarIconButton(systemName: "folder.badge.plus", help: "") {}
                ToolbarIconButton(systemName: "square.and.arrow.down", help: "") {}
                ToolbarIconButton(systemName: "hand.raised", isActive: true, help: "") {}
                ToolbarIconButton(systemName: "plus.magnifyingglass", help: "") {}
                ToolbarIconButton(systemName: "rotate.right", help: "") {}
                ToolbarIconButton(systemName: "gearshape", help: "") {}
                Spacer(minLength: 0)
            }
            .environment(\.toolbarScale, CGFloat(settings.toolbarIconScale))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 24 * range.upperBound + 12, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
            caption("Büyük ve yüksek çözünürlüklü ekranlarda düğmeleri büyütün. Araç çubuğu kaydırıcıyı anında izler.")
        }
    }

    private func row(_ item: ToolbarItemID, index: Int) -> some View {
        let visible = settings.isToolbarItemVisible(item)
        return HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 14)
                .help("Sürükleyip bırakarak sıralayın")
            Toggle("", isOn: Binding(get: { visible }, set: { _ in settings.toggleToolbarItem(item) }))
                .labelsHidden()
                .toggleStyle(.checkbox)
            Image(systemName: item.systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(visible ? Color.accentColor : Color.secondary)
                .frame(width: 22)
            Text(item.title)
                .font(.system(size: 12, weight: visible ? .medium : .regular))
                .foregroundStyle(visible ? Color.primary : Color.secondary)
            Spacer()
            Text(visible ? "Görünür" : "Gizli")
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(visible ? Color.green.opacity(0.16) : Color.red.opacity(0.16)))
                .foregroundStyle(visible ? Color.green : Color.red)
            HStack(spacing: 2) {
                Button { settings.moveToolbarItem(item, by: -1) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 18)
                }
                .disabled(index == 0)
                .help("Yukarı / sola taşı")
                Button { settings.moveToolbarItem(item, by: 1) } label: {
                    Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 18)
                }
                .disabled(index == settings.toolbarOrder.count - 1)
                .help("Aşağı / sağa taşı")
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)))
        .opacity(dragged == item ? 0.5 : 1)
        .onDrag {
            dragged = item
            return NSItemProvider(object: item.rawValue as NSString)
        }
        .onDrop(of: [.text], isTargeted: nil) { _ in
            defer { dragged = nil }
            guard let from = dragged else { return false }
            withAnimation(.easeInOut(duration: 0.15)) { settings.moveToolbarItem(from, before: item) }
            return true
        }
    }
}
