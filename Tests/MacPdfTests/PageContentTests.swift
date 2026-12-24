import PDFKit
import XCTest
@testable import MacPdf

/// Deleting things from a page's own content, on small PDFs written by hand.
final class PageContentTests: XCTestCase {
    /// A one-page PDF with Helvetica as /F1, and the given extra objects from number 6 on.
    private func pdf(_ content: String, xobjects: String = "", objects: [String] = []) throws -> PDFPage {
        let bodies = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> /XObject << \(xobjects) >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ] + objects
        var text = "%PDF-1.4\n", offsets: [Int] = []
        for (i, body) in bodies.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(i + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = text.utf8.count
        text += "xref\n0 \(bodies.count + 1)\n0000000000 65535 f \n"
        text += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        text += "trailer\n<< /Size \(bodies.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        let document = try XCTUnwrap(PDFDocument(data: Data(text.utf8)))
        documents.append(document)
        return try XCTUnwrap(document.page(at: 0))
    }
    private var documents: [PDFDocument] = []

    private func words(_ page: PDFPage) -> String {
        (page.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func x(of word: String, on page: PDFPage) throws -> CGFloat {
        let range = try XCTUnwrap((page.string ?? "").range(of: word))
        return try XCTUnwrap(page.selection(for: NSRange(range, in: page.string!))).bounds(for: page).minX
    }

    private func isDark(_ page: PDFPage, at point: CGPoint) -> Bool {
        var pixel: [UInt8] = [255, 255, 255, 255]
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.translateBy(x: -point.x, y: -point.y)
        context.drawPDFPage(page.pageRef!)
        return pixel[0] < 128
    }

    func testClickTakesTheWholeLineAndOnlyThatLine() throws {
        let page = try pdf("BT /F1 12 Tf 20 200 Td (First line here) Tj 0 -20 Td (Second line) Tj ET")
        let content = try XCTUnwrap(PageContent(page: page))
        let picked = content.elements(at: CGPoint(x: 40, y: 203), tolerance: 2)
        XCTAssertEqual(picked.count, 15)
        XCTAssertEqual(words(try XCTUnwrap(content.page(removing: picked))), "Second line")
    }

    func testRestOfTheLineStaysInPlace() throws {
        let page = try pdf("BT /F1 12 Tf 2 Tc 3 Tw 90 Tz 20 200 Td [(Keep) -300 (gone word)] TJ ( after) Tj ET")
        let content = try XCTUnwrap(PageContent(page: page))
        let before = try x(of: "after", on: page)
        let gone = try XCTUnwrap(page.selection(for: NSRange(location: (page.string! as NSString).range(of: "gone").location, length: 4))).bounds(for: page)
        let edited = try XCTUnwrap(content.page(removing: content.characters(in: [gone])))
        XCTAssertFalse(words(edited).contains("gone"))
        XCTAssertTrue(words(edited).contains("word"))
        XCTAssertEqual(try x(of: "after", on: edited), before, accuracy: 0.1)
    }

    func testQuoteOperatorsStillMoveToTheNextLine() throws {
        let page = try pdf("BT /F1 12 Tf 14 TL 20 200 Td (One) Tj (Two) ' 1 1 (Three) \" (Four) ' ET")
        let content = try XCTUnwrap(PageContent(page: page))
        var gone = content.elements(at: CGPoint(x: 25, y: 189), tolerance: 1)
        gone.formUnion(content.elements(at: CGPoint(x: 25, y: 175), tolerance: 1))
        let edited = try XCTUnwrap(content.page(removing: gone))
        XCTAssertEqual(words(edited), "One Four")
        let four = try XCTUnwrap(edited.selection(for: NSRange(location: (edited.string! as NSString).range(of: "Four").location, length: 4)))
        XCTAssertEqual(four.bounds(for: edited).midY, 200 - 3 * 14 + 4, accuracy: 4)
    }

    func testShapeGoesButItsClippingStays() throws {
        let page = try pdf("q 50 50 40 40 re W n 0 0 0 rg 0 0 300 300 re f Q 0 0 0 rg 150 50 40 40 re f")
        let content = try XCTUnwrap(PageContent(page: page))
        XCTAssertEqual(content.elements.map(\.bounds), [CGRect(x: 50, y: 50, width: 40, height: 40), CGRect(x: 150, y: 50, width: 40, height: 40)])
        let edited = try XCTUnwrap(content.page(removing: content.elements(at: CGPoint(x: 170, y: 70), tolerance: 1)))
        XCTAssertFalse(isDark(edited, at: CGPoint(x: 170, y: 70)))
        XCTAssertTrue(isDark(edited, at: CGPoint(x: 70, y: 70)))
        XCTAssertFalse(isDark(edited, at: CGPoint(x: 120, y: 120)))
    }

    func testPictureLeavesTheFile() throws {
        let image = "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Length 1 >>\nstream\n\u{1}\nendstream"
        let page = try pdf("q 60 0 0 60 20 20 cm /Im1 Do Q BT /F1 12 Tf 20 200 Td (Text) Tj ET", xobjects: "/Im1 6 0 R", objects: [image])
        let content = try XCTUnwrap(PageContent(page: page))
        let edited = try XCTUnwrap(content.page(removing: content.elements(at: CGPoint(x: 50, y: 50), tolerance: 1)))
        XCTAssertFalse(isDark(edited, at: CGPoint(x: 50, y: 50)))
        XCTAssertEqual(words(edited), "Text")
        let saved = PDFDocument()
        saved.insert(edited, at: 0)
        let data = try XCTUnwrap(saved.dataRepresentation())
        XCTAssertNil(data.range(of: Data("/Subtype /Image".utf8)))
    }

    func testInlinePicture() throws {
        let page = try pdf("q 60 0 0 60 20 20 cm BI /W 1 /H 1 /BPC 8 /CS /G ID \u{1} EI Q BT /F1 12 Tf 20 200 Td (Text) Tj ET")
        let content = try XCTUnwrap(PageContent(page: page))
        let edited = try XCTUnwrap(content.page(removing: content.elements(at: CGPoint(x: 50, y: 50), tolerance: 1)))
        XCTAssertFalse(isDark(edited, at: CGPoint(x: 50, y: 50)))
        XCTAssertEqual(words(edited), "Text")
    }

    /// The same drawing placed twice: deleting in one place leaves the other.
    func testFormUsedTwice() throws {
        let inner = "BT /F1 12 Tf 0 0 Td (Stamp) Tj ET"
        let form = "<< /Type /XObject /Subtype /Form /BBox [-5 -5 100 50] /Resources << /Font << /F1 5 0 R >> >> /Length \(inner.utf8.count) >>\nstream\n\(inner)\nendstream"
        let page = try pdf("q 1 0 0 1 20 200 cm /Fm1 Do Q q 1 0 0 1 20 100 cm /Fm1 Do Q", xobjects: "/Fm1 6 0 R", objects: [form])
        let content = try XCTUnwrap(PageContent(page: page))
        let edited = try XCTUnwrap(content.page(removing: content.elements(at: CGPoint(x: 30, y: 203), tolerance: 1)))
        XCTAssertEqual(words(edited), "Stamp")
        XCTAssertEqual(try XCTUnwrap(edited.selection(for: NSRange(location: 0, length: 5))).bounds(for: edited).midY, 104, accuracy: 4)
    }

    func testAlternateTextGoesToo() throws {
        let page = try pdf("/Span << /ActualText (Secret) >> BDC BT /F1 12 Tf 20 200 Td (Secret) Tj ET EMC")
        let content = try XCTUnwrap(PageContent(page: page))
        let edited = try XCTUnwrap(content.page(removing: content.elements(in: CGRect(x: 0, y: 0, width: 300, height: 300))))
        XCTAssertEqual(words(edited), "")
    }

    func testHiddenTextGoesWithItsScan() throws {
        let image = "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Length 1 >>\nstream\n\u{1}\nendstream"
        let page = try pdf("q 100 0 0 100 20 20 cm /Im1 Do Q BT 3 Tr /F1 12 Tf 30 60 Td (Scanned) Tj ET", xobjects: "/Im1 6 0 R", objects: [image])
        let content = try XCTUnwrap(PageContent(page: page))
        let picked = content.elements(at: CGPoint(x: 40, y: 63), tolerance: 1)
        XCTAssertEqual(picked.count, 8)
        XCTAssertEqual(words(try XCTUnwrap(content.page(removing: picked))), "")
    }
}
