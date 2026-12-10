import XCTest
@testable import MacPdf

final class PageRangeTests: XCTestCase {
    private func pages(_ text: String, count: Int = 20) -> [Int]? {
        if case .success(let list) = PageRange.parse(text, pageCount: count) { return list }
        return nil
    }

    func testSinglePagesAndRanges() {
        XCTAssertEqual(pages("3-6, 9"), [2, 3, 4, 5, 8])
        XCTAssertEqual(pages("1"), [0])
        XCTAssertEqual(pages(" 2 ; 4 "), [1, 3])
    }

    func testOpenEndedRanges() {
        XCTAssertEqual(pages("18-"), [17, 18, 19])
        XCTAssertEqual(pages("-3"), [0, 1, 2])
    }

    func testReverseRangeAndDuplicates() {
        XCTAssertEqual(pages("5-3"), [4, 3, 2])
        XCTAssertEqual(pages("2, 1-3"), [1, 0, 2])
        XCTAssertEqual(pages("4–5"), [3, 4])   // en dash
    }

    func testErrors() {
        XCTAssertEqual(PageRange.parse("", pageCount: 5), .failure(.empty))
        XCTAssertEqual(PageRange.parse("abc", pageCount: 5), .failure(.invalid("abc")))
        XCTAssertEqual(PageRange.parse("0", pageCount: 5), .failure(.outOfRange(0)))
        XCTAssertEqual(PageRange.parse("2-9", pageCount: 5), .failure(.outOfRange(9)))
    }
}

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(UpdateChecker.isNewer("1.1", than: "1.0.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.0", than: "1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.9", than: "1.0"))
    }

    func testChecksumParsing() {
        let digest = String(repeating: "ab", count: 32)
        XCTAssertEqual(UpdateChecker.parseChecksum("\(digest)  MacPdf.zip\n"), digest)
        XCTAssertNil(UpdateChecker.parseChecksum("not-a-digest  MacPdf.zip"))
    }
}

final class SessionStoreTests: XCTestCase {
    func testPositionsRoundTripAndLimit() {
        let defaults = UserDefaults(suiteName: "MacPdfTests-\(UUID().uuidString)")!
        let url = URL(fileURLWithPath: "/tmp/a.pdf")
        let position = ReadingPosition(pageIndex: 4, x: 10, y: 700, scale: 1.5)
        SessionStore.savePosition(position, for: url, defaults: defaults)
        XCTAssertEqual(SessionStore.position(for: url, defaults: defaults), position)

        for i in 0..<(SessionStore.maxPositions + 5) {
            SessionStore.savePosition(position, for: URL(fileURLWithPath: "/tmp/\(i).pdf"), defaults: defaults)
        }
        XCTAssertNil(SessionStore.position(for: url, defaults: defaults), "oldest entries are dropped")
    }

    func testSpacesSeparateParts() {
        XCTAssertEqual(try PageRange.parse("1-5 6,8", pageCount: 10).get(), [0, 1, 2, 3, 4, 5, 7])
        XCTAssertEqual(try PageRange.parse("2 - 4  9", pageCount: 10).get(), [1, 2, 3, 8])
        XCTAssertEqual(try PageRange.parse("8- ; -2", pageCount: 10).get(), [7, 8, 9, 0, 1])
    }
}
