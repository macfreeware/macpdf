import Foundation
import PDFKit

/// The information a PDF carries about itself: title, author, the program that made it, dates and
/// any fields of its own. PDFs can hold it twice: in the Info list and as an XMP packet.
struct DocumentInfo: Equatable {
    struct Custom: Equatable, Identifiable {
        let id = UUID()
        let key: String
        var value: String
        static func == (a: Custom, b: Custom) -> Bool { a.key == b.key && a.value == b.value }
    }

    var title = "", author = "", subject = "", keywords = "", creator = "", producer = ""
    var created: Date?
    var modified: Date?
    var custom: [Custom] = []
    /// Entries that are not text (such as Trapped), carried along unseen.
    private var other: [String: AnyHashable] = [:]

    init() {}

    init(attributes: [AnyHashable: Any]) {
        for (key, value) in attributes {
            guard let key = key as? String else { continue }
            let text = value as? String ?? (value as? [String])?.joined(separator: ", ")
            switch key {
            case "Title": title = text ?? ""
            case "Author": author = text ?? ""
            case "Subject": subject = text ?? ""
            case "Keywords": keywords = text ?? ""
            case "Creator": creator = text ?? ""
            case "Producer": producer = text ?? ""
            case "CreationDate": created = value as? Date
            case "ModDate": modified = value as? Date
            case "Trapped": other[key] = value as? AnyHashable
            default:
                if let text { custom.append(Custom(key: key, value: text)) } else { other[key] = value as? AnyHashable }
            }
        }
        custom.sort { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
    }

    /// Fills the fields the Info list leaves empty from the XMP packet.
    mutating func fill(fromXMP data: Data) {
        guard let xml = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { return }
        func text(_ name: String) -> String {
            let list = (try? xml.nodes(forXPath: "//*[local-name()='\(name)']//*[local-name()='li']")) ?? []
            if !list.isEmpty {
                return list.compactMap(\.stringValue).filter { !$0.isEmpty }.joined(separator: ", ")
            }
            let plain = (try? xml.nodes(forXPath: "//*[local-name()='\(name)'] | //@*[local-name()='\(name)']")) ?? []
            return plain.first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        func date(_ name: String) -> Date? {
            let value = text(name)
            for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = options
                if let date = formatter.date(from: value) { return date }
            }
            return nil
        }
        if title.isEmpty { title = text("title") }
        if author.isEmpty { author = text("creator") }
        if subject.isEmpty { subject = text("description") }
        if keywords.isEmpty { keywords = text("Keywords") }
        if creator.isEmpty { creator = text("CreatorTool") }
        if producer.isEmpty { producer = text("Producer") }
        if created == nil { created = date("CreateDate") }
        if modified == nil { modified = date("ModifyDate") }
    }

    var attributes: [AnyHashable: Any] {
        var out: [AnyHashable: Any] = [:]
        for (key, value) in other { out[key] = value }
        for (key, value) in [("Title", title), ("Author", author), ("Subject", subject), ("Keywords", keywords),
                             ("Creator", creator), ("Producer", producer)] + custom.map({ ($0.key, $0.value) })
        where !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out[key] = value
        }
        if let created { out["CreationDate"] = created }
        if let modified { out["ModDate"] = modified }
        return out
    }

    var isEmpty: Bool { attributes.isEmpty }

    /// The document's XMP packet, if it has one.
    static func xmp(of document: PDFDocument) -> Data? {
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard let catalog = document.documentRef?.catalog,
              CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream else { return nil }
        return CGPDFStreamCopyData(stream, &format) as Data?
    }
}

/// What happens to XMP when the document is saved. PDFKit copies it as it is, so after an edit it
/// would still tell the old title and author.
enum XMPPolicy {
    /// The information was not touched.
    case keep
    /// The document's own packet goes; the edited Info list is the only source left.
    case dropDocument
    /// Every packet goes, also those of pictures inside the PDF.
    case dropAll
}

extension PDFObjectFile {
    /// A file PDFKit has written, with its Info list set to exactly these entries and its XMP
    /// packets emptied. (PDFKit puts its own producer and dates in when pages have changed.)
    /// The old entries are overwritten, not merely left unused. Nil when the file cannot be read.
    static func rewritingInfo(in data: Data, attributes: [AnyHashable: Any], allXMP: Bool) -> Data? {
        guard let file = PDFObjectFile(data: data, allowEncrypted: true) else { return nil }
        // Text in an encrypted file would have to be encrypted as well; there PDFKit's list stays.
        let isEncrypted = file.trailer["Encrypt"] != nil
        let writesInfo = !isEncrypted || attributes.isEmpty
        var targets: Set<Int> = []
        if case .ref(let n, _)? = file.resolve(file.trailer["Root"]).dict?["Metadata"] { targets.insert(n) }
        if allXMP {
            for n in file.objectNumbers where file.resolve(.ref(n, 0)).dict?["Type"]?.name == "Metadata" { targets.insert(n) }
        }
        var infoNumber: Int?
        if writesInfo, case .ref(let n, _)? = file.trailer["Info"] { targets.insert(n); infoNumber = n }

        var out = data
        for n in targets {
            guard let body = file.bodyRange(of: n), body.count >= 6 else { return nil }
            // The object becomes "null" and keeps its length, so every other offset stays right.
            let blank = Array(" null".utf8) + [UInt8](repeating: 0x20, count: body.count - 5)
            out.replaceSubrange((out.startIndex + body.lowerBound)..<(out.startIndex + body.upperBound), with: blank)
        }
        let entries = attributes.reduce(into: [String: PDFValue]()) { list, entry in
            guard let key = entry.key as? String, let value = PDFValue(infoValue: entry.value, for: key) else { return }
            list[String(String.UnicodeScalarView(key.utf8.map { Unicode.Scalar($0) }))] = value
        }
        guard writesInfo, !entries.isEmpty else { return out }
        guard let cleared = PDFObjectFile(data: out) else { return nil }
        let number = infoNumber ?? cleared.nextNumber
        cleared.trailer["Info"] = .ref(number, 0)
        return cleared.data(changing: [number: .value(.dict(entries))])
    }
}

extension PDFValue {
    /// An entry of the Info list: text, a date, or a name such as Trapped's.
    init?(infoValue: Any, for key: String) {
        switch infoValue {
        case let date as Date:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "'D:'yyyyMMddHHmmss'Z'"
            self = .string(Array(formatter.string(from: date).utf8))
        case let text as String where key == "Trapped":
            self = .name(text.hasPrefix("/") ? String(text.dropFirst()) : text)
        case let text as String:
            let isPlain = text.utf8.allSatisfy { (0x20..<0x7F).contains($0) }
            self = .string(isPlain ? Array(text.utf8) : [0xFE, 0xFF] + text.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] })
        case let words as [String]:
            self.init(infoValue: words.joined(separator: ", "), for: key)
        default:
            return nil
        }
    }
}
