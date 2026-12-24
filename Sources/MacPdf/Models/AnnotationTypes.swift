import AppKit
import PDFKit
import SwiftUI

enum AnnotationTool: String, CaseIterable, Identifiable {
    case pan
    case select
    case markup
    case note
    case textBox
    case snapshot
    case zoom
    case erase

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pan: return String(localized: "Kaydır")
        case .select: return String(localized: "Seç")
        case .markup: return String(localized: "İşaretle")
        case .note: return String(localized: "Not")
        case .textBox: return String(localized: "Metin")
        case .snapshot: return String(localized: "Bölge")
        case .zoom: return String(localized: "Yakınlaştır")
        case .erase: return String(localized: "Sil")
        }
    }

    var systemImage: String {
        switch self {
        case .pan: return "hand.raised"
        case .select: return "character.cursor.ibeam"
        case .markup: return "highlighter"
        case .note: return "note.text.badge.plus"
        case .textBox: return "character.textbox"
        case .snapshot: return "camera.viewfinder"
        case .zoom: return "arrow.up.left.and.down.right.magnifyingglass"
        case .erase: return "eraser"
        }
    }

    /// ⌥⌘ + this digit selects the tool.
    var shortcutDigit: Character {
        switch self {
        case .pan: return "0"
        case .select: return "1"
        case .markup: return "2"
        case .note: return "3"
        case .textBox: return "4"
        case .snapshot: return "5"
        case .zoom: return "6"
        case .erase: return "7"
        }
    }

    var hint: String {
        switch self {
        case .pan: return String(localized: "Kaydırma: Sol tık + sürükle ile sayfayı kaydırın • ⌘ + tekerlek ile yakınlaştırın")
        case .select: return String(localized: "Metin seçimi: Metni seçip ⌘C ile kopyalayın (Boşluk + sürükle ile kaydırın)")
        case .markup: return String(localized: "İşaretleme: Metni seçin; seçilen renk ve biçimle (fosforlu, altı çizili, üstü çizili) işaretlenir")
        case .note: return String(localized: "Not: Not bırakmak istediğiniz yere tıklayın")
        case .textBox: return String(localized: "Metin kutusu: Yazı eklemek istediğiniz yere tıklayın • Var olan kutuyu sürükleyerek taşıyın")
        case .snapshot: return String(localized: "Bölge kopyalama: Bir alanı fareyle çerçeveleyin; yüksek çözünürlüklü resim olarak panoya kopyalanır")
        case .zoom: return String(localized: "Yakınlaştırma: Büyütmek istediğiniz alanı fareyle çerçeveleyin • Tıklamak 2 kat yakınlaştırır, ⌥ + tıklamak uzaklaştırır")
        case .erase: return String(localized: "Silme: Yazıya, resme ya da şekle tıklayın veya bir alanı çerçeveleyin, sonra ⌫ ile silin • ⇧ + tıklamak seçime ekler")
        }
    }
}

/// How the markup tool marks the selected text.
enum MarkupStyle: String, CaseIterable, Identifiable {
    case highlight
    case underline
    case strikeOut

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highlight: return String(localized: "Fosforlu Kalem")
        case .underline: return String(localized: "Altını Çiz")
        case .strikeOut: return String(localized: "Üstünü Çiz")
        }
    }

    var systemImage: String {
        switch self {
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        }
    }

    var subtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeOut: return .strikeOut
        }
    }
}

enum HighlightColor: String, CaseIterable, Identifiable {
    case yellow
    case green
    case pink
    case blue
    case orange
    case red

    var id: String { rawValue }

    var title: String {
        switch self {
        case .yellow: return String(localized: "Sarı")
        case .green: return String(localized: "Yeşil")
        case .pink: return String(localized: "Pembe")
        case .blue: return String(localized: "Mavi")
        case .orange: return String(localized: "Turuncu")
        case .red: return String(localized: "Kırmızı")
        }
    }

    var nsColor: NSColor {
        switch self {
        case .yellow: return NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.25, alpha: 0.55)
        case .green:  return NSColor(calibratedRed: 0.45, green: 0.90, blue: 0.45, alpha: 0.50)
        case .pink:   return NSColor(calibratedRed: 1.0, green: 0.50, blue: 0.72, alpha: 0.50)
        case .blue:   return NSColor(calibratedRed: 0.42, green: 0.78, blue: 1.0, alpha: 0.50)
        case .orange: return NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.28, alpha: 0.55)
        case .red:    return NSColor(calibratedRed: 0.95, green: 0.30, blue: 0.30, alpha: 0.50)
        }
    }

    /// Underline and strike-out lines are thin, so they use the solid colour.
    func color(for style: MarkupStyle) -> NSColor {
        style == .highlight ? nsColor : nsColor.withAlphaComponent(1.0)
    }

    var swatchColor: Color {
        switch self {
        case .yellow: return Color(red: 1.0, green: 0.84, blue: 0.15)
        case .green:  return Color(red: 0.30, green: 0.82, blue: 0.36)
        case .pink:   return Color(red: 0.98, green: 0.40, blue: 0.65)
        case .blue:   return Color(red: 0.28, green: 0.68, blue: 0.98)
        case .orange: return Color(red: 1.0, green: 0.58, blue: 0.18)
        case .red:    return Color(red: 0.92, green: 0.24, blue: 0.24)
        }
    }
}

enum NoteColor: String, CaseIterable, Identifiable {
    case yellow
    case blue
    case green
    case pink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .yellow: return String(localized: "Sarı")
        case .blue: return String(localized: "Mavi")
        case .green: return String(localized: "Yeşil")
        case .pink: return String(localized: "Pembe")
        }
    }

    var nsColor: NSColor {
        switch self {
        case .yellow: return NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.20, alpha: 1.0)
        case .blue:   return NSColor(calibratedRed: 0.38, green: 0.72, blue: 1.0, alpha: 1.0)
        case .green:  return NSColor(calibratedRed: 0.38, green: 0.84, blue: 0.48, alpha: 1.0)
        case .pink:   return NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.68, alpha: 1.0)
        }
    }

    var cardBackground: Color {
        switch self {
        case .yellow: return Color(red: 1.0, green: 0.96, blue: 0.76)
        case .blue:   return Color(red: 0.85, green: 0.94, blue: 1.0)
        case .green:  return Color(red: 0.86, green: 0.97, blue: 0.87)
        case .pink:   return Color(red: 1.0, green: 0.88, blue: 0.93)
        }
    }

    var swatchColor: Color {
        switch self {
        case .yellow: return Color(red: 0.98, green: 0.78, blue: 0.14)
        case .blue:   return Color(red: 0.30, green: 0.66, blue: 0.98)
        case .green:  return Color(red: 0.28, green: 0.78, blue: 0.42)
        case .pink:   return Color(red: 0.96, green: 0.40, blue: 0.62)
        }
    }

    static func closest(to color: NSColor) -> NoteColor {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return .yellow }
        var best: NoteColor = .yellow
        var bestDist = CGFloat.greatestFiniteMagnitude
        for candidate in NoteColor.allCases {
            guard let cRGB = candidate.nsColor.usingColorSpace(.deviceRGB) else { continue }
            let dr = rgb.redComponent - cRGB.redComponent
            let dg = rgb.greenComponent - cRGB.greenComponent
            let db = rgb.blueComponent - cRGB.blueComponent
            let dist = dr * dr + dg * dg + db * db
            if dist < bestDist {
                bestDist = dist
                best = candidate
            }
        }
        return best
    }
}

/// Text colours offered for text boxes.
enum TextBoxColor: String, CaseIterable, Identifiable {
    case black, red, blue, green

    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: return String(localized: "Siyah")
        case .red: return String(localized: "Kırmızı")
        case .blue: return String(localized: "Mavi")
        case .green: return String(localized: "Yeşil")
        }
    }

    var nsColor: NSColor {
        switch self {
        case .black: return NSColor(calibratedWhite: 0.08, alpha: 1)
        case .red: return NSColor(calibratedRed: 0.84, green: 0.13, blue: 0.13, alpha: 1)
        case .blue: return NSColor(calibratedRed: 0.10, green: 0.36, blue: 0.85, alpha: 1)
        case .green: return NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.25, alpha: 1)
        }
    }

    var swatchColor: Color { Color(nsColor: nsColor) }

    static func closest(to color: NSColor?) -> TextBoxColor {
        guard let rgb = color?.usingColorSpace(.deviceRGB) else { return .black }
        return allCases.min(by: { distance($0, rgb) < distance($1, rgb) }) ?? .black
    }

    private static func distance(_ c: TextBoxColor, _ rgb: NSColor) -> CGFloat {
        guard let o = c.nsColor.usingColorSpace(.deviceRGB) else { return .greatestFiniteMagnitude }
        let r = o.redComponent - rgb.redComponent, g = o.greenComponent - rgb.greenComponent, b = o.blueComponent - rgb.blueComponent
        return r * r + g * g + b * b
    }
}

enum AnnotationKind {
    case note, textBox, highlight, underline, strikeOut

    init?(_ annotation: PDFAnnotation) {
        let raw = (annotation.type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch raw {
        case "Text": self = .note
        case "FreeText": self = .textBox
        case "Highlight": self = .highlight
        case "Underline": self = .underline
        case "StrikeOut": self = .strikeOut
        default: return nil
        }
    }

    var isMarkup: Bool { self == .highlight || self == .underline || self == .strikeOut }

    var title: String {
        switch self {
        case .note: return String(localized: "Not")
        case .textBox: return String(localized: "Metin Kutusu")
        case .highlight: return String(localized: "Fosforlu İşaret")
        case .underline: return String(localized: "Altı Çizili")
        case .strikeOut: return String(localized: "Üstü Çizili")
        }
    }

    var systemImage: String {
        switch self {
        case .note: return "note.text"
        case .textBox: return "character.textbox"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strikeOut: return "strikethrough"
        }
    }
}

struct BookmarkItem: Identifiable {
    let id = UUID()
    let title: String
    let pageNumber: Int?
    let outline: PDFOutline
    let children: [BookmarkItem]?

    static func buildTree(from root: PDFOutline?, document: PDFDocument) -> [BookmarkItem] {
        guard let root = root, root.numberOfChildren > 0 else { return [] }
        return extractChildren(of: root, document: document)
    }

    private static func extractChildren(of parent: PDFOutline, document: PDFDocument) -> [BookmarkItem] {
        var result: [BookmarkItem] = []
        for idx in 0..<parent.numberOfChildren {
            guard let child = parent.child(at: idx) else { continue }
            let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = label.isEmpty ? String(localized: "Bölüm \(idx + 1)") : label

            var pageNum: Int?
            if let dest = child.destination, let page = dest.page {
                let pIdx = document.index(for: page)
                if pIdx != NSNotFound {
                    pageNum = pIdx + 1
                }
            } else if let action = child.action as? PDFActionGoTo, let page = action.destination.page {
                let pIdx = document.index(for: page)
                if pIdx != NSNotFound {
                    pageNum = pIdx + 1
                }
            }

            let nested = child.numberOfChildren > 0 ? extractChildren(of: child, document: document) : nil
            result.append(BookmarkItem(
                title: displayTitle,
                pageNumber: pageNum,
                outline: child,
                children: (nested?.isEmpty ?? true) ? nil : nested
            ))
        }
        return result
    }
}

/// An open editor for a sticky note or a text box.
struct NoteEditSession: Identifiable {
    let id = UUID()
    let annotation: PDFAnnotation
    let page: PDFPage
    let pageIndex: Int
    let isNew: Bool

    var isTextBox: Bool { AnnotationKind(annotation) == .textBox }
}

struct AnnotationSummaryItem: Identifiable {
    let id = UUID()
    let annotation: PDFAnnotation
    let page: PDFPage
    let pageIndex: Int
    let kind: AnnotationKind
    let text: String
    let color: NSColor

    var isEditable: Bool { kind == .note || kind == .textBox }
}
