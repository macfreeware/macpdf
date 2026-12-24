import Foundation
import CoreGraphics

/// A PDF object as written in a file or in a page's drawing instructions.
/// Names and strings are kept as their bytes; names without the slash and with #xx decoded.
indirect enum PDFValue: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string([UInt8])
    case name(String)
    case array([PDFValue])
    case dict([String: PDFValue])
    case ref(Int, Int)

    var number: Double? { if case .number(let n) = self { return n }; return nil }
    var int: Int? {
        guard let n = number, n.isFinite, abs(n) < 1e15 else { return nil }
        return Int(n)
    }
    var name: String? { if case .name(let n) = self { return n }; return nil }
    var array: [PDFValue]? { if case .array(let a) = self { return a }; return nil }
    var dict: [String: PDFValue]? { if case .dict(let d) = self { return d }; return nil }

    func write(into out: inout [UInt8]) {
        switch self {
        case .null: out += Array("null".utf8)
        case .bool(let b): out += Array((b ? "true" : "false").utf8)
        case .number(let n): out += Array(Self.text(n).utf8)
        case .string(let bytes):
            out.append(0x3C)
            for b in bytes { out.append(Self.hex[Int(b >> 4)]); out.append(Self.hex[Int(b & 15)]) }
            out.append(0x3E)
        case .name(let n): Self.writeName(n, into: &out)
        case .array(let items):
            out.append(0x5B)
            for item in items { item.write(into: &out); out.append(0x20) }
            out.append(0x5D)
        case .dict(let entries):
            out += [0x3C, 0x3C]
            for key in entries.keys.sorted() {
                Self.writeName(key, into: &out)
                out.append(0x20)
                entries[key]!.write(into: &out)
                out.append(0x20)
            }
            out += [0x3E, 0x3E]
        case .ref(let n, let g): out += Array("\(n) \(g) R".utf8)
        }
    }

    private static let hex = Array("0123456789ABCDEF".utf8)

    /// PDF numbers have no exponent form.
    static func text(_ n: Double) -> String {
        guard n.isFinite else { return "0" }
        if n == n.rounded(), abs(n) < 1e15 { return String(Int(n)) }
        return String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), n)
    }

    /// Name bytes travel in a String as one scalar per byte (Latin-1).
    private static func writeName(_ name: String, into out: inout [UInt8]) {
        out.append(0x2F)
        for scalar in name.unicodeScalars {
            let b = UInt8(truncatingIfNeeded: scalar.value)
            if b > 0x20, b < 0x7F, b != 0x23, !PDFLexer.isDelimiter(b) {
                out.append(b)
            } else {
                out += [0x23, hex[Int(b >> 4)], hex[Int(b & 15)]]
            }
        }
    }
}

/// Reads PDF tokens and objects from bytes.
struct PDFLexer {
    enum Token {
        case value(PDFValue)
        case keyword(String)
        case arrayEnd, dictEnd
    }

    let bytes: [UInt8]
    var pos: Int
    private var depth = 0

    init(_ bytes: [UInt8], at pos: Int = 0) {
        self.bytes = bytes
        self.pos = pos
    }

    static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || (b >= 9 && b <= 13 && b != 11) || b == 0 }
    static func isDelimiter(_ b: UInt8) -> Bool {
        switch b {
        case 0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x7B, 0x7D, 0x2F, 0x25: return true
        default: return false
        }
    }
    private static func isRegular(_ b: UInt8) -> Bool { !isSpace(b) && !isDelimiter(b) }

    mutating func skipSpace() {
        while pos < bytes.count {
            if Self.isSpace(bytes[pos]) {
                pos += 1
            } else if bytes[pos] == 0x25 {
                while pos < bytes.count, bytes[pos] != 10, bytes[pos] != 13 { pos += 1 }
            } else {
                return
            }
        }
    }

    /// The next token; nil at the end.
    mutating func next() -> Token? {
        skipSpace()
        guard pos < bytes.count else { return nil }
        let b = bytes[pos]
        switch b {
        case 0x2F: return .value(.name(readName()))
        case 0x28: return .value(.string(readLiteral()))
        case 0x3C:
            if pos + 1 < bytes.count, bytes[pos + 1] == 0x3C { pos += 2; return .value(readDict()) }
            return .value(.string(readHex()))
        case 0x3E:
            if pos + 1 < bytes.count, bytes[pos + 1] == 0x3E { pos += 2; return .dictEnd }
            pos += 1
            return next()
        case 0x5B: pos += 1; return .value(readArray())
        case 0x5D: pos += 1; return .arrayEnd
        case 0x29, 0x7B, 0x7D: pos += 1; return next()
        case 0x30...0x39, 0x2B, 0x2D, 0x2E: return .value(.number(readNumber()))
        default:
            let start = pos
            while pos < bytes.count, Self.isRegular(bytes[pos]) { pos += 1 }
            let word = String(decoding: bytes[start..<pos], as: UTF8.self)
            switch word {
            case "true": return .value(.bool(true))
            case "false": return .value(.bool(false))
            case "null": return .value(.null)
            default: return .keyword(word)
            }
        }
    }

    /// The next object, or nil when something else (an operator, a closing bracket) comes.
    mutating func value() -> PDFValue? {
        if case .value(let v)? = next() { return v }
        return nil
    }

    private mutating func readNumber() -> Double {
        var negative = false, whole = 0.0, fraction = 0.0, scale = 1.0, inFraction = false
        let start = pos
        while pos < bytes.count {
            let b = bytes[pos]
            switch b {
            case 0x30...0x39:
                if inFraction { scale /= 10; fraction += Double(b - 0x30) * scale } else { whole = whole * 10 + Double(b - 0x30) }
            case 0x2E:
                if inFraction { return negative ? -(whole + fraction) : whole + fraction }
                inFraction = true
            case 0x2D: if pos == start { negative = true }   // "--5" and "5-3" occur in broken files
            case 0x2B: break
            default:   // an operator may follow without a space
                return negative ? -(whole + fraction) : whole + fraction
            }
            pos += 1
        }
        return negative ? -(whole + fraction) : whole + fraction
    }

    private mutating func readName() -> String {
        pos += 1
        var scalars = String.UnicodeScalarView()
        while pos < bytes.count, Self.isRegular(bytes[pos]) {
            if bytes[pos] == 0x23, pos + 2 < bytes.count,
               let hi = Self.hexDigit(bytes[pos + 1]), let lo = Self.hexDigit(bytes[pos + 2]) {
                scalars.append(Unicode.Scalar(hi << 4 | lo))
                pos += 3
            } else {
                scalars.append(Unicode.Scalar(bytes[pos]))
                pos += 1
            }
        }
        return String(scalars)
    }

    private static func hexDigit(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    private mutating func readHex() -> [UInt8] {
        pos += 1
        var out: [UInt8] = [], half: UInt8?
        while pos < bytes.count, bytes[pos] != 0x3E {
            if let d = Self.hexDigit(bytes[pos]) {
                if let h = half { out.append(h << 4 | d); half = nil } else { half = d }
            }
            pos += 1
        }
        pos += 1
        if let h = half { out.append(h << 4) }
        return out
    }

    private mutating func readLiteral() -> [UInt8] {
        pos += 1
        var out: [UInt8] = [], open = 1
        while pos < bytes.count {
            let b = bytes[pos]
            pos += 1
            switch b {
            case 0x28: open += 1; out.append(b)
            case 0x29:
                open -= 1
                if open == 0 { return out }
                out.append(b)
            case 0x5C:
                guard pos < bytes.count else { return out }
                let e = bytes[pos]
                pos += 1
                switch e {
                case 0x6E: out.append(10)
                case 0x72: out.append(13)
                case 0x74: out.append(9)
                case 0x62: out.append(8)
                case 0x66: out.append(12)
                case 13: if pos < bytes.count, bytes[pos] == 10 { pos += 1 }
                case 10: break
                case 0x30...0x37:
                    var v = Int(e - 0x30), n = 1
                    while n < 3, pos < bytes.count, (0x30...0x37).contains(bytes[pos]) {
                        v = v * 8 + Int(bytes[pos] - 0x30); pos += 1; n += 1
                    }
                    out.append(UInt8(truncatingIfNeeded: v))
                default: out.append(e)
                }
            case 13:
                if pos < bytes.count, bytes[pos] == 10 { pos += 1 }
                out.append(10)
            default: out.append(b)
            }
        }
        return out
    }

    private mutating func readArray() -> PDFValue {
        depth += 1
        defer { depth -= 1 }
        var items: [PDFValue] = []
        guard depth < 100 else { return .null }
        while let token = next() {
            switch token {
            case .value(let v): items.append(v)
            case .keyword("R"): Self.foldReference(&items)
            case .keyword, .dictEnd: break
            case .arrayEnd: return .array(items)
            }
        }
        return .array(items)
    }

    private mutating func readDict() -> PDFValue {
        depth += 1
        defer { depth -= 1 }
        var items: [PDFValue] = []
        guard depth < 100 else { return .null }
        loop: while let token = next() {
            switch token {
            case .value(let v): items.append(v)
            case .keyword("R"): Self.foldReference(&items)
            case .keyword, .arrayEnd: break
            case .dictEnd: break loop
            }
        }
        var dict: [String: PDFValue] = [:]
        var i = 0
        while i + 1 < items.count {
            if let key = items[i].name { dict[key] = items[i + 1]; i += 2 } else { i += 1 }
        }
        return .dict(dict)
    }

    private static func foldReference(_ items: inout [PDFValue]) {
        guard items.count >= 2, let g = items[items.count - 1].int, let n = items[items.count - 2].int else { return }
        items.removeLast(2)
        items.append(.ref(n, g))
    }
}

/// A PDF file made by PDFKit (a plain cross-reference table, no encryption), read object by
/// object and changed by adding objects at its end.
final class PDFObjectFile {
    let bytes: [UInt8]
    var trailer: [String: PDFValue] = [:]
    private var offsets: [Int: Int] = [:]
    private var parsed: [Int: (value: PDFValue, streamStart: Int?)] = [:]
    private var decoded: [Int: [UInt8]] = [:]
    private var lastXref = 0
    /// Fonts already read, by object number; pages share them.
    var fonts: [Int: PDFFontMetrics] = [:]

    init?(data: Data, allowEncrypted: Bool = false) {
        bytes = [UInt8](data)
        let tail = max(0, bytes.count - 2048)
        guard let mark = Self.lastRange(of: Array("startxref".utf8), in: bytes, from: tail) else { return nil }
        var lexer = PDFLexer(bytes, at: mark + 9)
        guard var next = lexer.value()?.int else { return nil }
        lastXref = next
        var seen: Set<Int> = []
        while next > 0, next < bytes.count, seen.insert(next).inserted {
            guard let section = readXref(at: next) else { return nil }
            trailer.merge(section) { newer, _ in newer }
            next = section["Prev"]?.int ?? 0
        }
        guard trailer["Root"] != nil, allowEncrypted || trailer["Encrypt"] == nil else { return nil }
    }

    private static func lastRange(of word: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
        guard bytes.count >= word.count else { return nil }
        var i = bytes.count - word.count
        while i >= from {
            if bytes[i] == word[0], Array(bytes[i..<(i + word.count)]) == word { return i }
            i -= 1
        }
        return nil
    }

    private func readXref(at offset: Int) -> [String: PDFValue]? {
        var lexer = PDFLexer(bytes, at: offset)
        guard case .keyword("xref")? = lexer.next() else { return nil }
        while let token = lexer.next() {
            switch token {
            case .keyword("trailer"): return lexer.value()?.dict
            case .value(let first):
                guard let start = first.int, let count = lexer.value()?.int, count >= 0 else { return nil }
                for n in 0..<count {
                    guard let at = lexer.value()?.int, lexer.value() != nil,
                          case .keyword(let kind)? = lexer.next() else { return nil }
                    if kind == "n", offsets[start + n] == nil { offsets[start + n] = at }
                }
            default: return nil
            }
        }
        return nil
    }

    private func object(_ number: Int) -> (value: PDFValue, streamStart: Int?) {
        if let known = parsed[number] { return known }
        parsed[number] = (.null, nil)
        guard let offset = offsets[number], offset < bytes.count else { return (.null, nil) }
        var lexer = PDFLexer(bytes, at: offset)
        guard lexer.value()?.int == number, lexer.value() != nil, case .keyword("obj")? = lexer.next(),
              let value = lexer.value() else { return (.null, nil) }
        var start: Int?
        if case .dict = value, case .keyword("stream")? = lexer.next() {
            var at = lexer.pos
            if at < bytes.count, bytes[at] == 13 { at += 1 }
            if at < bytes.count, bytes[at] == 10 { at += 1 }
            start = at
        }
        parsed[number] = (value, start)
        return (value, start)
    }

    var objectNumbers: [Int] { offsets.keys.sorted() }

    /// Where an object's content lies: after "obj", up to "endobj".
    func bodyRange(of number: Int) -> Range<Int>? {
        let (value, streamStart) = object(number)
        guard let offset = offsets[number] else { return nil }
        var lexer = PDFLexer(bytes, at: offset)
        guard lexer.value() != nil, lexer.value() != nil, case .keyword("obj")? = lexer.next() else { return nil }
        let start = lexer.pos
        if let streamStart {
            guard let length = resolve(value.dict?["Length"]).int, length >= 0, streamStart + length <= bytes.count else { return nil }
            lexer.pos = streamStart + length
            guard case .keyword("endstream")? = lexer.next() else { return nil }
        } else {
            guard lexer.value() != nil else { return nil }
        }
        lexer.skipSpace()
        let end = lexer.pos
        guard case .keyword("endobj")? = lexer.next() else { return nil }
        return start..<end
    }

    /// Follows references to the object itself.
    func resolve(_ value: PDFValue?) -> PDFValue {
        var current = value ?? .null
        for _ in 0..<20 {
            guard case .ref(let n, _) = current else { return current }
            current = object(n).value
        }
        return .null
    }

    /// The pages' object numbers and dictionaries in order, with inherited entries filled in.
    func pages() -> [(number: Int, dict: [String: PDFValue])] {
        var found: [(number: Int, dict: [String: PDFValue])] = []
        func walk(_ node: PDFValue?, _ inherited: [String: PDFValue], _ depth: Int) {
            guard depth < 50, case .ref(let n, _)? = node, let dict = resolve(node).dict else { return }
            var inherited = inherited
            for key in ["Resources", "MediaBox", "CropBox", "Rotate"] {
                if let v = dict[key] { inherited[key] = v }
            }
            if let kids = resolve(dict["Kids"]).array {
                kids.forEach { walk($0, inherited, depth + 1) }
            } else {
                found.append((n, dict.merging(inherited) { own, _ in own }))
            }
        }
        walk(resolve(trailer["Root"]).dict?["Pages"], [:], 0)
        return found
    }

    /// A stream's content with its filters undone; Core Graphics does the decoding.
    /// `keep` holds on to it for the next use (forms shared by pages).
    func streamContent(_ value: PDFValue?, keep: Bool = true) -> [UInt8]? {
        guard case .ref(let number, _)? = value else { return nil }
        if let known = decoded[number] { return known }
        let (object, start) = object(number)
        guard var dict = object.dict, let start, let length = resolve(dict["Length"]).int,
              length >= 0, start + length <= bytes.count else { return nil }
        let raw = bytes[start..<(start + length)]
        dict["Length"] = .number(Double(length))
        for key in ["Filter", "DecodeParms"] where dict[key] != nil {
            // Filters can be a list of references, their parameters too.
            let v = resolve(dict[key])
            if case .array(let items) = v { dict[key] = .array(items.map { resolve($0) }) } else { dict[key] = v }
        }
        let result: [UInt8]?
        if dict["Filter"] == nil || dict["Filter"] == .null { result = Array(raw) } else {
            result = Self.decode(dict.filter { ["Length", "Filter", "DecodeParms"].contains($0.key) }, raw)
        }
        if keep, let result { decoded[number] = result }
        return result
    }

    private static func decode(_ dict: [String: PDFValue], _ raw: ArraySlice<UInt8>) -> [UInt8]? {
        var out = Array("%PDF-1.4\n".utf8)
        var at: [Int] = []
        at.append(out.count)
        out += Array("1 0 obj\n<< /Type /Catalog /Pages 2 0 R /X 3 0 R >>\nendobj\n".utf8)
        at.append(out.count)
        out += Array("2 0 obj\n<< /Type /Pages /Kids [4 0 R] /Count 1 >>\nendobj\n".utf8)
        at.append(out.count)
        out += Array("3 0 obj\n".utf8)
        PDFValue.dict(dict).write(into: &out)
        out += Array("\nstream\n".utf8)
        out += raw
        out += Array("\nendstream\nendobj\n".utf8)
        at.append(out.count)   // Core Graphics does not open a file without pages
        out += Array("4 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 9 9] >>\nendobj\n".utf8)
        let xref = out.count
        out += Array("xref\n0 5\n0000000000 65535 f \n".utf8)
        for offset in at { out += Array(String(format: "%010d 00000 n \n", offset).utf8) }
        out += Array("trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8)

        guard let provider = CGDataProvider(data: Data(out) as CFData), let doc = CGPDFDocument(provider),
              let catalog = doc.catalog else { return nil }
        var stream: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(catalog, "X", &stream), let stream else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format) as Data?, format == .raw else { return nil }
        return [UInt8](data)
    }

    // MARK: Changes

    enum NewObject {
        case value(PDFValue)
        case stream([String: PDFValue], [UInt8])
    }

    /// The first object number not used in the file.
    var nextNumber: Int { max(trailer["Size"]?.int ?? 0, (offsets.keys.max() ?? 0) + 1) }

    /// The file with objects added or replaced.
    func data(changing objects: [Int: NewObject]) -> Data {
        var out = bytes
        out.append(10)
        var table: [(Int, Int)] = []
        for number in objects.keys.sorted() {
            table.append((number, out.count))
            out += Array("\(number) 0 obj\n".utf8)
            switch objects[number]! {
            case .value(let v): v.write(into: &out)
            case .stream(var dict, let content):
                var body = content
                dict["DecodeParms"] = nil
                dict["Filter"] = nil
                if let packed = Self.deflated(content) { body = packed; dict["Filter"] = .name("FlateDecode") }
                dict["Length"] = .number(Double(body.count))
                PDFValue.dict(dict).write(into: &out)
                out += Array("\nstream\n".utf8)
                out += body
                out += Array("\nendstream".utf8)
            }
            out += Array("\nendobj\n".utf8)
        }
        let xref = out.count
        out += Array("xref\n".utf8)
        for (number, offset) in table {
            out += Array("\(number) 1\n".utf8)
            out += Array(String(format: "%010d 00000 n \n", offset).utf8)
        }
        var newTrailer = trailer
        newTrailer["Prev"] = .number(Double(lastXref))
        newTrailer["Size"] = .number(Double(max(nextNumber, (objects.keys.max() ?? 0) + 1)))
        out += Array("trailer\n".utf8)
        PDFValue.dict(newTrailer).write(into: &out)
        out += Array("\nstartxref\n\(xref)\n%%EOF\n".utf8)
        return Data(out)
    }

    /// zlib format: a two-byte header, the deflated bytes and an Adler-32 checksum.
    private static func deflated(_ content: [UInt8]) -> [UInt8]? {
        guard !content.isEmpty, let packed = try? (Data(content) as NSData).compressed(using: .zlib) else { return nil }
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in content {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let sum = b << 16 | a
        return [0x78, 0x9C] + [UInt8](packed as Data)
            + [UInt8(sum >> 24), UInt8(sum >> 16 & 255), UInt8(sum >> 8 & 255), UInt8(sum & 255)]
    }
}
