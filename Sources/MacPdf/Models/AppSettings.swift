import AppKit
import Combine
import PDFKit
import SwiftUI

enum DefaultZoomMode: String, CaseIterable, Identifiable {
    case actualSize
    case fitPage
    case fitWidth
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .actualSize: return String(localized: "Gerçek Boyut (%100)")
        case .fitPage: return String(localized: "Tam Sayfayı Sığdır")
        case .fitWidth: return String(localized: "Genişliğe Sığdır")
        case .custom: return String(localized: "Özel Yakınlaştırma Oranı")
        }
    }
}

enum PDFDisplayLayout: String, CaseIterable, Identifiable {
    case singleContinuous
    case singlePage
    case twoUpContinuous
    case twoUp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .singleContinuous: return String(localized: "Tek Sayfa Sürekli (Dikey Akış)")
        case .singlePage: return String(localized: "Tek Sayfa")
        case .twoUpContinuous: return String(localized: "İki Sayfa Sürekli")
        case .twoUp: return String(localized: "İki Sayfa (Kitap Görünümü)")
        }
    }

    var pdfDisplayMode: PDFDisplayMode {
        switch self {
        case .singleContinuous: return .singlePageContinuous
        case .singlePage: return .singlePage
        case .twoUpContinuous: return .twoUpContinuous
        case .twoUp: return .twoUp
        }
    }
}

enum PageBackdropStyle: String, CaseIterable, Identifiable {
    case system
    case lightGray
    case darkGray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "Sistem Varsayılanı")
        case .lightGray: return String(localized: "Açık Gri")
        case .darkGray: return String(localized: "Koyu Gri")
        }
    }

    var nsColor: NSColor {
        switch self {
        case .system: return .windowBackgroundColor
        case .lightGray: return NSColor(calibratedWhite: 0.90, alpha: 1.0)
        case .darkGray: return NSColor(calibratedWhite: 0.18, alpha: 1.0)
        }
    }
}

/// Light, dark or the system's appearance for the whole app.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "Sistem")
        case .light: return String(localized: "Açık")
        case .dark: return String(localized: "Koyu")
        }
    }

    @MainActor
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Interface language; takes effect on the next launch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, tr, en

    var id: String { rawValue }

    /// Language names stay in their own language.
    var title: String {
        switch self {
        case .system: return String(localized: "Sistem dili")
        case .tr: return "Türkçe"
        case .en: return "English"
        }
    }

    var flag: String {
        switch self {
        case .system: return "🌐"
        case .tr: return "🇹🇷"
        case .en: return "🇬🇧"
        }
    }

    static let key = "MacPdf.settings.language"

    static var saved: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }

    /// The translation MacPdf will use when it starts with this choice, so the restart
    /// prompt speaks the language being switched to.
    var bundle: Bundle {
        var preferences = [rawValue]
        if self == .system {
            preferences = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? []
        }
        let code = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: preferences).first
        return code.flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }.flatMap(Bundle.init(path:)) ?? .main
    }

    /// Stores the choice where Bundle reads it on the next launch.
    func save() {
        let d = UserDefaults.standard
        d.set(rawValue, forKey: Self.key)
        if self == .system { d.removeObject(forKey: "AppleLanguages") } else { d.set([rawValue], forKey: "AppleLanguages") }
    }

    /// The choice in effect for the running app (read once at launch).
    nonisolated(unsafe) static var atLaunch = AppLanguage.system
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum Keys {
        static let defaultZoomMode = "MacPdf.settings.defaultZoomMode"
        static let customZoomPercent = "MacPdf.settings.customZoomPercent"
        static let displayLayout = "MacPdf.settings.displayLayout"
        static let showPageBreaks = "MacPdf.settings.showPageBreaks"
        static let backdropStyle = "MacPdf.settings.backdropStyle"
        static let defaultTool = "MacPdf.settings.defaultTool"
        static let defaultHighlightColor = "MacPdf.settings.defaultHighlightColor"
        static let defaultMarkupStyle = "MacPdf.settings.defaultMarkupStyle"
        static let autoOpenSidebar = "MacPdf.settings.autoOpenBookmarks"
        static let defaultHighlightAllSearch = "MacPdf.settings.defaultHighlightAllSearch"
        static let maxRecentFiles = "MacPdf.settings.maxRecentFiles"
        static let restoreSession = "MacPdf.settings.restoreSession"
        static let rememberPositions = "MacPdf.settings.rememberPositions"
        static let readingMode = "MacPdf.settings.readingMode"
        static let sidebarWidth = "MacPdf.settings.sidebarWidth"
        static let appearance = "MacPdf.settings.appearance"
        static let checkUpdates = "MacPdf.settings.checkUpdates"
        static let keepJumpHistory = "MacPdf.settings.keepJumpHistory"
        static let hideDefaultViewerPrompt = "MacPdf.settings.hideDefaultViewerPrompt"
        static let toolbarOrder = "MacPdf.settings.toolbarOrder"
        static let hiddenToolbarItems = "MacPdf.settings.hiddenToolbarItems"
        static let toolbarIconScale = "MacPdf.settings.toolbarIconScale"
        static let lastUpdateCheck = "MacPdf.lastUpdateCheck"
        static let skippedUpdateVersion = "MacPdf.skippedUpdateVersion"
    }

    private let ud = UserDefaults.standard

    @Published var defaultZoomMode: DefaultZoomMode { didSet { ud.set(defaultZoomMode.rawValue, forKey: Keys.defaultZoomMode) } }
    @Published var customZoomPercent: Double { didSet { ud.set(customZoomPercent, forKey: Keys.customZoomPercent) } }
    @Published var displayLayout: PDFDisplayLayout { didSet { ud.set(displayLayout.rawValue, forKey: Keys.displayLayout) } }
    @Published var showPageBreaks: Bool { didSet { ud.set(showPageBreaks, forKey: Keys.showPageBreaks) } }
    @Published var backdropStyle: PageBackdropStyle { didSet { ud.set(backdropStyle.rawValue, forKey: Keys.backdropStyle) } }
    @Published var defaultTool: AnnotationTool { didSet { ud.set(defaultTool.rawValue, forKey: Keys.defaultTool) } }
    @Published var defaultHighlightColor: HighlightColor { didSet { ud.set(defaultHighlightColor.rawValue, forKey: Keys.defaultHighlightColor) } }
    @Published var defaultMarkupStyle: MarkupStyle { didSet { ud.set(defaultMarkupStyle.rawValue, forKey: Keys.defaultMarkupStyle) } }
    @Published var autoOpenSidebar: Bool { didSet { ud.set(autoOpenSidebar, forKey: Keys.autoOpenSidebar) } }
    @Published var defaultHighlightAllSearch: Bool { didSet { ud.set(defaultHighlightAllSearch, forKey: Keys.defaultHighlightAllSearch) } }
    @Published var maxRecentFiles: Int { didSet { ud.set(maxRecentFiles, forKey: Keys.maxRecentFiles) } }
    @Published var restoreSession: Bool { didSet { ud.set(restoreSession, forKey: Keys.restoreSession) } }
    @Published var rememberPositions: Bool { didSet { ud.set(rememberPositions, forKey: Keys.rememberPositions) } }
    @Published var readingMode: ReadingMode { didSet { ud.set(readingMode.rawValue, forKey: Keys.readingMode) } }
    @Published var sidebarWidth: Double { didSet { ud.set(sidebarWidth, forKey: Keys.sidebarWidth) } }
    @Published var appearance: AppAppearance {
        didSet {
            ud.set(appearance.rawValue, forKey: Keys.appearance)
            appearance.apply()
        }
    }
    @Published var checkUpdates: Bool { didSet { ud.set(checkUpdates, forKey: Keys.checkUpdates) } }
    /// Back / forward after jumps (table of contents, page number, links); off: nothing is recorded.
    @Published var keepJumpHistory: Bool { didSet { ud.set(keepJumpHistory, forKey: Keys.keepJumpHistory) } }
    /// "Don't show again" on the start screen card that offers to make MacPdf the default PDF app.
    @Published var hideDefaultViewerPrompt: Bool { didSet { ud.set(hideDefaultViewerPrompt, forKey: Keys.hideDefaultViewerPrompt) } }
    @Published var toolbarOrder: [ToolbarItemID] { didSet { ud.set(toolbarOrder.map(\.rawValue), forKey: Keys.toolbarOrder) } }
    @Published var hiddenToolbarItems: Set<ToolbarItemID> {
        didSet { ud.set(hiddenToolbarItems.map(\.rawValue).sorted(), forKey: Keys.hiddenToolbarItems) }
    }
    /// Size of the toolbar's buttons and icons, for large displays (1 = normal).
    @Published var toolbarIconScale: Double { didSet { ud.set(toolbarIconScale, forKey: Keys.toolbarIconScale) } }
    static let toolbarIconScaleRange: ClosedRange<Double> = 1.0...2.0
    /// The toolbar shows each item with move and hide controls (not saved).
    @Published var isToolbarEditMode = false

    static let sidebarWidthRange: ClosedRange<Double> = 170...460

    private init() {
        let ud = UserDefaults.standard
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            ud.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            ud.object(forKey: key) == nil ? fallback : ud.bool(forKey: key)
        }

        defaultZoomMode = value(Keys.defaultZoomMode, DefaultZoomMode.actualSize)
        let storedPct = ud.double(forKey: Keys.customZoomPercent)
        customZoomPercent = storedPct > 10 ? storedPct : 100.0
        displayLayout = value(Keys.displayLayout, PDFDisplayLayout.singleContinuous)
        showPageBreaks = flag(Keys.showPageBreaks, true)
        backdropStyle = value(Keys.backdropStyle, PageBackdropStyle.system)
        // Text selection: a drag on text selects it, a drag on the page margin pans.
        defaultTool = value(Keys.defaultTool, AnnotationTool.select)
        defaultHighlightColor = value(Keys.defaultHighlightColor, HighlightColor.yellow)
        defaultMarkupStyle = value(Keys.defaultMarkupStyle, MarkupStyle.highlight)
        autoOpenSidebar = flag(Keys.autoOpenSidebar, true)
        defaultHighlightAllSearch = flag(Keys.defaultHighlightAllSearch, true)
        let storedMax = ud.integer(forKey: Keys.maxRecentFiles)
        maxRecentFiles = storedMax > 0 ? storedMax : 10
        restoreSession = flag(Keys.restoreSession, true)
        rememberPositions = flag(Keys.rememberPositions, true)
        readingMode = value(Keys.readingMode, ReadingMode.normal)
        let storedWidth = ud.double(forKey: Keys.sidebarWidth)
        sidebarWidth = storedWidth > 0 ? min(Self.sidebarWidthRange.upperBound, max(Self.sidebarWidthRange.lowerBound, storedWidth)) : 230
        appearance = value(Keys.appearance, AppAppearance.system)
        checkUpdates = flag(Keys.checkUpdates, true)
        keepJumpHistory = flag(Keys.keepJumpHistory, true)
        hideDefaultViewerPrompt = flag(Keys.hideDefaultViewerPrompt, false)
        // Stored order first; items added in later versions go to their default place.
        var order = (ud.stringArray(forKey: Keys.toolbarOrder) ?? []).compactMap(ToolbarItemID.init(rawValue:))
        for item in ToolbarItemID.allCases where !order.contains(item) {
            let before = ToolbarItemID.allCases.prefix(while: { $0 != item }).last { order.contains($0) }
            order.insert(item, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        toolbarOrder = order
        let storedScale = ud.double(forKey: Keys.toolbarIconScale)
        toolbarIconScale = storedScale == 0 ? 1.0
            : min(max(storedScale, Self.toolbarIconScaleRange.lowerBound), Self.toolbarIconScaleRange.upperBound)
        hiddenToolbarItems = Set((ud.stringArray(forKey: Keys.hiddenToolbarItems) ?? []).compactMap(ToolbarItemID.init(rawValue:)))
    }

    func isToolbarItemVisible(_ item: ToolbarItemID) -> Bool { !hiddenToolbarItems.contains(item) }

    func toggleToolbarItem(_ item: ToolbarItemID) {
        if hiddenToolbarItems.contains(item) { hiddenToolbarItems.remove(item) } else { hiddenToolbarItems.insert(item) }
    }

    func moveToolbarItem(_ item: ToolbarItemID, by step: Int) {
        guard let i = toolbarOrder.firstIndex(of: item) else { return }
        let j = i + step
        guard toolbarOrder.indices.contains(j) else { return }
        toolbarOrder.swapAt(i, j)
    }

    func moveToolbarItem(_ item: ToolbarItemID, before target: ToolbarItemID) {
        guard item != target, let from = toolbarOrder.firstIndex(of: item),
              let to = toolbarOrder.firstIndex(of: target) else { return }
        toolbarOrder.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
    }

    func resetToolbar() {
        toolbarOrder = ToolbarItemID.allCases
        hiddenToolbarItems = []
        toolbarIconScale = 1.0
    }

    /// The tool to go back to when the zoom tool is turned off.
    var nonZoomDefaultTool: AnnotationTool { defaultTool == .zoom ? .select : defaultTool }

    func resetToDefaults() {
        defaultZoomMode = .actualSize
        customZoomPercent = 100.0
        displayLayout = .singleContinuous
        showPageBreaks = true
        backdropStyle = .system
        defaultTool = .select
        defaultHighlightColor = .yellow
        defaultMarkupStyle = .highlight
        autoOpenSidebar = true
        defaultHighlightAllSearch = true
        maxRecentFiles = 10
        restoreSession = true
        rememberPositions = true
        readingMode = .normal
        sidebarWidth = 230
        appearance = .system
        checkUpdates = true
        keepJumpHistory = true
        hideDefaultViewerPrompt = false
        resetToolbar()
    }
}

/// The groups of the main toolbar, in their default order. Settings stays at the end and cannot be hidden.
enum ToolbarItemID: String, CaseIterable, Identifiable {
    case file, history, pages, zoom, tools, markup, rotate, search, readingMode, split, fullScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .file: return String(localized: "Kenar Çubuğu, Aç, Kaydet, Yazdır")
        case .history: return String(localized: "Önceki / Sonraki Konum")
        case .pages: return String(localized: "Sayfa Gezintisi")
        case .zoom: return String(localized: "Yakınlaştırma ve Alana Yakınlaştırma")
        case .tools: return String(localized: "Araçlar")
        case .markup: return String(localized: "İşaretleme, Not Listesi ve Geri Al")
        case .rotate: return String(localized: "Sola / Sağa Döndür")
        case .search: return String(localized: "Arama")
        case .readingMode: return String(localized: "Okuma Modu")
        case .split: return String(localized: "İkili Görünüm")
        case .fullScreen: return String(localized: "Tam Ekran")
        }
    }

    var systemImage: String {
        switch self {
        case .file: return "folder"
        case .history: return "arrow.left.arrow.right"
        case .pages: return "doc.text"
        case .zoom: return "plus.magnifyingglass"
        case .tools: return "hand.raised"
        case .markup: return "highlighter"
        case .rotate: return "rotate.right"
        case .search: return "magnifyingglass"
        case .readingMode: return "moon"
        case .split: return "rectangle.split.2x1"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        }
    }
}
