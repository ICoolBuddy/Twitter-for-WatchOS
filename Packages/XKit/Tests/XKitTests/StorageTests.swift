import XCTest
@testable import XKit

final class StorageTests: XCTestCase {
    private func file(_ name: String, _ size: Int64, _ age: TimeInterval) -> KeptFiles.File {
        .init(name: name, size: size, lastUsed: Date(timeIntervalSince1970: 1_000_000 - age))
    }

    func testNothingGoesWhileItFits() {
        XCTAssertEqual(KeptFiles.toRemove([file("a", 40, 1), file("b", 50, 2)], limit: 100), [])
        XCTAssertEqual(KeptFiles.toRemove([file("a", 40, 1), file("b", 50, 2)], limit: 100, incoming: 10), [])
    }

    func testLongestUnusedGoesFirst() {
        let files = [file("new", 40, 1), file("old", 40, 30), file("mid", 40, 10)]
        XCTAssertEqual(KeptFiles.toRemove(files, limit: 100), ["old"])
        XCTAssertEqual(KeptFiles.toRemove(files, limit: 100, incoming: 50), ["old", "mid"])
        XCTAssertEqual(KeptFiles.toRemove(files, limit: 0), ["old", "mid", "new"])
    }

    func testNamesStayInTheFolder() {
        XCTAssertEqual(KeptFiles.name(for: "186_0-a"), "186_0-a.mp4")
        for bad in ["", "../x", "a/b", "a.b", "ü"] { XCTAssertNil(KeptFiles.name(for: bad), bad) }
    }

    private struct Row: Identifiable, Equatable { var id: Int; var v = 0 }
    private func rows(_ ids: Int...) -> [Row] { ids.map { Row(id: $0) } }

    func testNewRowsGoOnTopAndStoredOnesStay() {
        XCTAssertEqual(StoredList.merge(rows(3, 2, 1), with: rows(5, 4, 3)).map(\.id), [5, 4, 3, 2, 1])
    }

    func testRowsRemovedElsewhereLeave() {
        // 4 was un-liked on the phone; 1 is below what the page covers.
        XCTAssertEqual(StoredList.merge(rows(5, 4, 3, 2, 1), with: rows(5, 3, 2)).map(\.id), [5, 3, 2, 1])
    }

    func testAnOldRowMarkedAgainCostsNothing() {
        XCTAssertEqual(StoredList.merge(rows(5, 4, 3, 2, 1), with: rows(1, 5, 4)).map(\.id), [1, 5, 4, 3, 2])
    }

    func testAGapStartsAnew() {
        XCTAssertEqual(StoredList.merge(rows(3, 2, 1), with: rows(9, 8)).map(\.id), [9, 8])
        XCTAssertEqual(StoredList.merge(rows(3, 2, 1), with: []).map(\.id), [])
        XCTAssertEqual(StoredList.merge([], with: rows(2, 1)).map(\.id), [2, 1])
    }

    func testARowMarkedAgainMovesUpAndIsFresh() {
        let merged = StoredList.merge(rows(3, 2, 1), with: [Row(id: 2, v: 7), Row(id: 3)])
        XCTAssertEqual(merged, [Row(id: 2, v: 7), Row(id: 3), Row(id: 1)])
    }
}
