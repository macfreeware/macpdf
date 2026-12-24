import PDFKit
import XCTest
@testable import MacPdf

final class DocumentInfoTests: XCTestCase {
    private let xmp = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
    <rdf:Description xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Tool">
    <dc:title><rdf:Alt><rdf:li xml:lang="x-default">XMP title</rdf:li></rdf:Alt></dc:title>
    <dc:creator><rdf:Seq><rdf:li>Ada</rdf:li><rdf:li>Bob</rdf:li></rdf:Seq></dc:creator>
    <xmp:CreateDate>2020-01-02T03:04:05Z</xmp:CreateDate></rdf:Description></rdf:RDF></x:xmpmeta>
    """

    /// One line of text per string; every page also has the header "HEAD" and a number at the bottom.
    private func pdf(pages: [String], header: String = "HEAD") -> Data {
        var out = Data("%PDF-1.4\n".utf8), offsets: [Int] = []
        func add(_ body: String) {
            offsets.append(out.count)
            out += Data("\(offsets.count) 0 obj\n\(body)\nendobj\n".utf8)
        }
        let first = 6
        add("<</Type/Catalog/Pages 2 0 R/Metadata 5 0 R>>")
        add("<</Type/Pages/Count \(pages.count)/Kids[\(pages.indices.map { "\(first + $0 * 2) 0 R" }.joined(separator: " "))]>>")
        add("<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>")
        add("<</Title(Old title)/Author(Someone)/Company(ACME)>>")
        add("<</Type/Metadata/Subtype/XML/Length \(xmp.utf8.count)>>\nstream\n\(xmp)\nendstream")
        for (i, text) in pages.enumerated() {
            let content = "BT /F 12 Tf 50 760 Td (\(header)) Tj ET BT /F 12 Tf 50 400 Td (\(text)) Tj ET BT /F 12 Tf 300 30 Td (Page \(i + 1)) Tj ET"
            add("<</Type/Page/Parent 2 0 R/MediaBox[0 0 600 800]/Resources<</Font<</F 3 0 R>>>>/Contents \(first + i * 2 + 1) 0 R>>")
            add("<</Length \(content.utf8.count)>>\nstream\n\(content)\nendstream")
        }
        let start = out.count
        out += Data("xref\n0 \(offsets.count + 1)\n0000000000 65535 f \n".utf8)
        for offset in offsets { out += Data(String(format: "%010d 00000 n \n", offset).utf8) }
        out += Data("trailer\n<</Size \(offsets.count + 1)/Root 1 0 R/Info 4 0 R>>\nstartxref\n\(start)\n%%EOF\n".utf8)
        return out
    }

    func testReadsInfoAndFillsGapsFromXMP() throws {
        let document = try XCTUnwrap(PDFDocument(data: pdf(pages: ["a"])))
        var info = DocumentInfo(attributes: document.documentAttributes ?? [:])
        XCTAssertEqual(info.title, "Old title")
        XCTAssertEqual(info.custom.map(\.value), ["ACME"])
        info.title = ""
        info.author = ""
        info.fill(fromXMP: try XCTUnwrap(DocumentInfo.xmp(of: document)))
        XCTAssertEqual(info.title, "XMP title")
        XCTAssertEqual(info.author, "Ada, Bob")
        XCTAssertEqual(info.creator, "Tool")
        XCTAssertEqual(info.created, ISO8601DateFormatter().date(from: "2020-01-02T03:04:05Z"))
    }

    func testEditedInfoReplacesTheOldEverywhere() throws {
        var info = DocumentInfo()
        info.title = "Yeni başlık ığüş"
        info.producer = "Me"
        info.created = Date(timeIntervalSince1970: 1_600_000_000)
        info.custom = [DocumentInfo.Custom(key: "Firma", value: "Örnek")]
        let out = try XCTUnwrap(PDFObjectFile.rewritingInfo(in: pdf(pages: ["a"]), attributes: info.attributes, allXMP: false))
        let document = try XCTUnwrap(PDFDocument(data: out))
        XCTAssertEqual(DocumentInfo(attributes: document.documentAttributes ?? [:]), info)
        XCTAssertNil(DocumentInfo.xmp(of: document))
        for old in ["Old title", "Someone", "ACME", "XMP title"] { XCTAssertNil(out.range(of: Data(old.utf8)), old) }
        XCTAssertEqual(document.string?.contains("HEAD"), true)
    }

    func testRemovingEverythingLeavesNoInfo() throws {
        let out = try XCTUnwrap(PDFObjectFile.rewritingInfo(in: pdf(pages: ["a"]), attributes: [:], allXMP: true))
        let document = try XCTUnwrap(PDFDocument(data: out))
        XCTAssertTrue((document.documentAttributes ?? [:]).isEmpty)
        for old in ["Old title", "Someone", "ACME", "xmpmeta"] { XCTAssertNil(out.range(of: Data(old.utf8)), old) }
    }

    @MainActor
    func testRepeatedHeaderAndPageNumberGoFromEveryPage() async throws {
        let document = try XCTUnwrap(PDFDocument(data: pdf(pages: ["one", "two", "three", "four"])))
        let found = try XCTUnwrap(RepeatedContent.marginContent(of: 1, in: document))
        XCTAssertTrue(found.varies)
        let page = try XCTUnwrap(document.page(at: 1))
        let picked = PageDeletion(page: page, content: ObjectSelection.content(of: page), elements: found.elements, annotations: [])
        let finder = RepeatedContent(document: document, picked: [picked])
        finder.scan()
        for _ in 0..<500 where finder.phase == .scanning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(finder.phase, .ready)
        XCTAssertEqual(finder.affected([0, 1, 2, 3], byPlace: false), [0, 1, 2, 3])

        let made = await finder.edited([1, 2, 3], byPlace: true)
        let changes = try XCTUnwrap(made)
        XCTAssertEqual(changes.map { document.index(for: $0.old) }, [1, 2, 3])
        XCTAssertEqual(changes.map { $0.new.string?.trimmingCharacters(in: .whitespacesAndNewlines) }, ["two", "three", "four"])
    }

    @MainActor
    func testWithoutByPlaceOtherPageNumbersStay() async throws {
        let document = try XCTUnwrap(PDFDocument(data: pdf(pages: ["one", "two", "three"])))
        let page = try XCTUnwrap(document.page(at: 0))
        let content = try XCTUnwrap(ObjectSelection.content(of: page))
        let number = content.elements(in: CGRect(x: 280, y: 20, width: 120, height: 30))
        let finder = RepeatedContent(document: document, picked: [PageDeletion(page: page, content: content, elements: number, annotations: [])])
        finder.scan()
        for _ in 0..<500 where finder.phase == .scanning { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(finder.affected([0, 1, 2], byPlace: false), [0])
        XCTAssertEqual(finder.affected([0, 1, 2], byPlace: true), [0, 1, 2])
    }
}
