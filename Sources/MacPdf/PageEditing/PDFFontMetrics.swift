import AppKit
import CoreText

/// What is needed of a font to know where its characters stand: code lengths and widths.
final class PDFFontMetrics {
    struct Code {
        let length: Int
        /// Advance in text space units (1 = the font size).
        let advance: Double
        let isSpace: Bool
    }

    private(set) var isVertical = false
    private(set) var ascent = 0.75
    private(set) var descent = -0.25

    private var isComposite = false
    private var widths: [Int: Double] = [:]
    private var defaultWidth = 0.0
    private var verticalAdvance = -1.0
    private var verticalAdvances: [Int: Double] = [:]
    private var cmap: CMap?
    private var unit = 0.001

    init(_ font: PDFValue?, in file: PDFObjectFile) {
        guard let dict = file.resolve(font).dict else { defaultWidth = 0.5; return }
        let subtype = file.resolve(dict["Subtype"]).name
        if subtype == "Type0" {
            readComposite(dict, file)
        } else {
            readSimple(dict, file, type3: subtype == "Type3")
        }
    }

    private func readSimple(_ dict: [String: PDFValue], _ file: PDFObjectFile, type3: Bool) {
        let first = file.resolve(dict["FirstChar"]).int ?? 0
        if type3, let m = file.resolve(dict["FontMatrix"]).array, m.count == 6 {
            unit = abs(file.resolve(m[0]).number ?? 0.001)
            if let box = file.resolve(dict["FontBBox"]).array, box.count == 4,
               let low = file.resolve(box[1]).number, let high = file.resolve(box[3]).number,
               let scale = file.resolve(m[3]).number, high != low {
                ascent = max(low * scale, high * scale)
                descent = min(low * scale, high * scale)
            }
        }
        let descriptor = file.resolve(dict["FontDescriptor"]).dict
        if !type3 { readHeights(descriptor, file) }
        if let list = file.resolve(dict["Widths"]).array {
            for (i, w) in list.enumerated() { widths[first + i] = (file.resolve(w).number ?? 0) * unit }
            defaultWidth = (file.resolve(descriptor?["MissingWidth"]).number ?? 0) * unit
        } else {
            readStandardWidths(file.resolve(dict["BaseFont"]).name ?? "Helvetica")
        }
    }

    /// The 14 standard fonts may come without widths; the system's versions have the same ones.
    private func readStandardWidths(_ base: String) {
        let name = base.split(separator: "+").last.map(String.init) ?? base
        let font = CTFontCreateWithName((name.isEmpty ? "Helvetica" : name) as CFString, 1000, nil)
        defaultWidth = 0.5
        for code in 32...255 {
            guard let text = String(bytes: [UInt8(code)], encoding: .windowsCP1252) else { continue }
            var characters = Array(text.utf16), glyphs = [CGGlyph](repeating: 0, count: characters.count)
            guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else { continue }
            widths[code] = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, 1) / 1000
        }
    }

    private func readHeights(_ descriptor: [String: PDFValue]?, _ file: PDFObjectFile) {
        guard let descriptor else { return }
        if let a = file.resolve(descriptor["Ascent"]).number, a > 300 { ascent = min(a / 1000, 1.1) }
        if let d = file.resolve(descriptor["Descent"]).number, d != 0 { descent = max(-abs(d) / 1000, -0.4) }
    }

    private func readComposite(_ dict: [String: PDFValue], _ file: PDFObjectFile) {
        isComposite = true
        defaultWidth = 1
        let encoding = file.resolve(dict["Encoding"])
        if let name = encoding.name {
            cmap = CMap(named: name)
        } else if let content = file.streamContent(dict["Encoding"]) {
            cmap = CMap(content: content)
            if file.resolve(encoding.dict?["WMode"]).int == 1 { cmap?.isVertical = true }
        }
        isVertical = cmap?.isVertical ?? false
        guard let descendant = file.resolve(file.resolve(dict["DescendantFonts"]).array?.first).dict else { return }
        readHeights(file.resolve(descendant["FontDescriptor"]).dict, file)
        if let dw = file.resolve(descendant["DW"]).number { defaultWidth = dw / 1000 }
        read(file.resolve(descendant["W"]).array ?? [], valuesPerCode: 1, file) { self.widths[$0] = $1[0] / 1000 }
        if let dw2 = file.resolve(descendant["DW2"]).array, dw2.count == 2, let w = file.resolve(dw2[1]).number {
            verticalAdvance = w / 1000
        }
        read(file.resolve(descendant["W2"]).array ?? [], valuesPerCode: 3, file) { self.verticalAdvances[$0] = $1[0] / 1000 }
    }

    /// The W and W2 lists: "first [w w w]" or "first last w".
    private func read(_ list: [PDFValue], valuesPerCode n: Int, _ file: PDFObjectFile, _ set: (Int, [Double]) -> Void) {
        var i = 0
        while i + 1 < list.count {
            guard let first = file.resolve(list[i]).int else { i += 1; continue }
            let second = file.resolve(list[i + 1])
            if let items = second.array {
                let values = items.map { file.resolve($0).number ?? 0 }
                for k in 0..<(values.count / n) { set(first + k, Array(values[(k * n)..<(k * n + n)])) }
                i += 2
            } else if let last = second.int, i + 1 + n < list.count {
                let values = (0..<n).map { file.resolve(list[i + 2 + $0]).number ?? 0 }
                if last >= first, last - first < 70_000 { for code in first...last { set(code, values) } }
                i += 2 + n
            } else {
                return
            }
        }
    }

    /// The character code at `index` of a shown string.
    func code(in bytes: [UInt8], at index: Int) -> Code {
        guard isComposite else {
            let c = Int(bytes[index])
            return Code(length: 1, advance: widths[c] ?? defaultWidth, isSpace: c == 32)
        }
        let (length, cid) = (cmap ?? .twoByte).next(in: bytes, at: index)
        let advance = isVertical ? (verticalAdvances[cid] ?? verticalAdvance) : (widths[cid] ?? defaultWidth)
        return Code(length: length, advance: advance, isSpace: length == 1 && bytes[index] == 32)
    }
}

/// How a composite font's strings split into codes, and which glyph number each code means.
struct CMap {
    static let twoByte = CMap()

    var isVertical = false
    private var spaces: [(length: Int, low: Int, high: Int)] = []
    private var ranges: [(length: Int, low: Int, high: Int, cid: Int)] = []
    private var isIdentity = true

    private init() {}

    init(named name: String) {
        isVertical = name == "V" || name.hasSuffix("-V")
        guard !name.hasPrefix("Identity"), !name.contains("UCS2"), !name.contains("UTF16") else { return }
        isIdentity = false
        if name.contains("UTF8") {
            spaces = [(1, 0, 0x7F), (2, 0xC080, 0xDFBF), (3, 0xE08080, 0xEFBFBF), (4, 0xF0808080, 0xF7BFBFBF)]
        } else if name.contains("RKSJ") {
            spaces = [(1, 0, 0x80), (2, 0x8140, 0x9FFC), (1, 0xA0, 0xDF), (2, 0xE040, 0xFCFC)]
        } else if name == "H" || name == "V" {
            isIdentity = true
        } else {   // GBK, Big5, KSC, EUC: one byte for ASCII, two for the rest
            spaces = [(1, 0, 0x80), (2, 0x8140, 0xFEFE)]
        }
    }

    init(content: [UInt8]) {
        isIdentity = false
        var lexer = PDFLexer(content), stack: [PDFValue] = []
        func code(_ v: PDFValue) -> (Int, Int)? {
            guard case .string(let b) = v, !b.isEmpty, b.count <= 4 else { return nil }
            return (b.count, b.reduce(0) { $0 << 8 | Int($1) })
        }
        while let token = lexer.next() {
            switch token {
            case .value(let v): stack.append(v)
            case .keyword(let word):
                switch word {
                case "endcodespacerange":
                    for i in stride(from: 0, to: stack.count - 1, by: 2) {
                        if let a = code(stack[i]), let b = code(stack[i + 1]) { spaces.append((a.0, a.1, b.1)) }
                    }
                case "endcidrange":
                    for i in stride(from: 0, to: stack.count - 2, by: 3) {
                        if let a = code(stack[i]), let b = code(stack[i + 1]), let cid = stack[i + 2].int {
                            ranges.append((a.0, a.1, b.1, cid))
                        }
                    }
                case "endcidchar":
                    for i in stride(from: 0, to: stack.count - 1, by: 2) {
                        if let a = code(stack[i]), let cid = stack[i + 1].int { ranges.append((a.0, a.1, a.1, cid)) }
                    }
                case "def":
                    if stack.count >= 2, stack[stack.count - 2].name == "WMode", stack.last?.int == 1 { isVertical = true }
                default: break
                }
                stack.removeAll()
            case .arrayEnd, .dictEnd: break
            }
        }
        if spaces.isEmpty { spaces = [(2, 0, 0xFFFF)] }
    }

    func next(in bytes: [UInt8], at index: Int) -> (length: Int, cid: Int) {
        if isIdentity {
            guard index + 1 < bytes.count else { return (1, 0) }
            return (2, Int(bytes[index]) << 8 | Int(bytes[index + 1]))
        }
        var value = 0
        for length in 1...4 where index + length <= bytes.count {
            value = value << 8 | Int(bytes[index + length - 1])
            guard spaces.contains(where: { space in
                space.length == length && (0..<length).allSatisfy {   // each byte lies in its own range
                    let shift = 8 * $0, b = value >> shift & 255
                    return b >= space.low >> shift & 255 && b <= space.high >> shift & 255
                }
            }) else { continue }
            if let r = ranges.first(where: { $0.length == length && value >= $0.low && value <= $0.high }) {
                return (length, r.cid + value - r.low)
            }
            return (length, ranges.isEmpty ? value : 0)
        }
        return (min(spaces.map(\.length).min() ?? 1, bytes.count - index), 0)
    }
}
