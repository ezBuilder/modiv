import CoreGraphics
import XCTest
@testable import ModivBrokers
final class PDFStudioCompareTests: XCTestCase {
    func testIdenticalPagesYieldIdenticalStatus() {
        let result = PDFCompareEngine.comparePages(
            leftPages: ["Alpha\nBeta", "Gamma"],
            rightPages: ["Alpha\nBeta", "Gamma"]
        )
        XCTAssertEqual(result.leftPageCount, 2)
        XCTAssertEqual(result.rightPageCount, 2)
        XCTAssertEqual(result.totalPageSlots, 2)
        XCTAssertEqual(result.identicalPageCount, 2)
        XCTAssertEqual(result.modifiedPageCount, 0)
        XCTAssertEqual(result.onlyInLeftCount, 0)
        XCTAssertEqual(result.onlyInRightCount, 0)
        XCTAssertFalse(result.hasDifferences)
        XCTAssertTrue(result.changedPageIndices.isEmpty)
        XCTAssertEqual(result.pages[0].status, .identical)
        XCTAssertEqual(result.pages[0].addedLineCount, 0)
        XCTAssertEqual(result.pages[0].removedLineCount, 0)
        XCTAssertEqual(result.pages[0].unchangedLineCount, 2)
    }
    func testNormalizationIgnoresLineEndingsAndTrailingSpaces() {
        let result = PDFCompareEngine.comparePages(
            leftPages: ["Line 1   \r\nLine 2\t\rLine 3"],
            rightPages: ["Line 1\nLine 2\nLine 3  "]
        )
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.pages[0].status, .identical)
        XCTAssertFalse(result.hasDifferences)
    }
    func testModifiedLineProducesMinimalDiffWithLineNumbers() {
        let left = ["Header", "Old sentence", "Footer"]
        let right = ["Header", "New sentence", "Inserted line", "Footer"]
        let diff = PDFCompareEngine.computeLineDiff(left: left, right: right)
        XCTAssertEqual(diff.map(\.kind), [.unchanged, .removed, .added, .added, .unchanged])
        XCTAssertEqual(diff[0].leftLineNumber, 1)
        XCTAssertEqual(diff[0].rightLineNumber, 1)
        XCTAssertEqual(diff[1].leftLineNumber, 2)
        XCTAssertNil(diff[1].rightLineNumber)
        XCTAssertEqual(diff[1].text, "Old sentence")
        XCTAssertNil(diff[2].leftLineNumber)
        XCTAssertEqual(diff[2].rightLineNumber, 2)
        XCTAssertEqual(diff[2].text, "New sentence")
        XCTAssertNil(diff[3].leftLineNumber)
        XCTAssertEqual(diff[3].rightLineNumber, 3)
        XCTAssertEqual(diff[3].text, "Inserted line")
        XCTAssertEqual(diff[4].leftLineNumber, 3)
        XCTAssertEqual(diff[4].rightLineNumber, 4)
    }
    func testDifferentPageCountsMarkExtraPages() {
        let leftOnly = PDFCompareEngine.comparePages(
            leftPages: ["Same", "Extra left"],
            rightPages: ["Same"]
        )
        XCTAssertEqual(leftOnly.totalPageSlots, 2)
        XCTAssertEqual(leftOnly.identicalPageCount, 1)
        XCTAssertEqual(leftOnly.onlyInLeftCount, 1)
        XCTAssertEqual(leftOnly.pages[1].status, .onlyInLeft)
        XCTAssertEqual(leftOnly.pages[1].removedLineCount, 1)
        XCTAssertEqual(leftOnly.pages[1].addedLineCount, 0)
        let rightOnly = PDFCompareEngine.comparePages(
            leftPages: ["Same"],
            rightPages: ["Same", "Extra right A\nExtra right B"]
        )
        XCTAssertEqual(rightOnly.totalPageSlots, 2)
        XCTAssertEqual(rightOnly.identicalPageCount, 1)
        XCTAssertEqual(rightOnly.onlyInRightCount, 1)
        XCTAssertEqual(rightOnly.pages[1].status, .onlyInRight)
        XCTAssertEqual(rightOnly.pages[1].addedLineCount, 2)
        XCTAssertEqual(rightOnly.pages[1].removedLineCount, 0)
    }
    func testBlankPagesAreTreatedAsIdentical() {
        let result = PDFCompareEngine.comparePages(
            leftPages: ["   \n\t  "],
            rightPages: [""]
        )
        XCTAssertEqual(result.pages[0].status, .identical)
        XCTAssertTrue(result.pages[0].diffLines.isEmpty)
    }
    func testChangedPageNavigationHelpers() {
        let result = PDFCompareEngine.comparePages(
            leftPages: ["p1", "p2", "p3", "p4", "p5"],
            rightPages: ["p1", "p2-changed", "p3", "p4-changed", "p5"]
        )
        XCTAssertEqual(result.changedPageIndices, [1, 3])
        XCTAssertEqual(result.nextChangedPage(after: 0), 1)
        XCTAssertEqual(result.nextChangedPage(after: 1), 3)
        XCTAssertNil(result.nextChangedPage(after: 3))
        XCTAssertNil(result.previousChangedPage(before: 1))
        XCTAssertEqual(result.previousChangedPage(before: 3), 1)
        XCTAssertEqual(result.previousChangedPage(before: 4), 3)
    }
    func testLargeDiffFallsBackSafelyWhenOverMatrixCap() {
        let left = (0..<10).map { "L\($0)" }
        let right = (0..<10).map { "R\($0)" }
        let diff = PDFCompareEngine.computeLineDiff(left: left, right: right, maxMatrixCells: 16)
        XCTAssertEqual(diff.count, 20)
        XCTAssertEqual(diff.filter { $0.kind == .removed }.count, 10)
        XCTAssertEqual(diff.filter { $0.kind == .added }.count, 10)
    }
    func testScrollSyncProportionalMappingAndEdgeCases() {
        let mid = PDFCompareScrollSync.targetOffset(
            sourceOffset: 200,
            sourceContentHeight: 1000,
            sourceVisibleHeight: 600,
            targetContentHeight: 2000,
            targetVisibleHeight: 600
        )
        XCTAssertEqual(mid, 700, accuracy: 0.001)
        let clampedLow = PDFCompareScrollSync.targetOffset(
            sourceOffset: -50,
            sourceContentHeight: 1000,
            sourceVisibleHeight: 600,
            targetContentHeight: 2000,
            targetVisibleHeight: 600
        )
        XCTAssertEqual(clampedLow, 0, accuracy: 0.001)
        let clampedHigh = PDFCompareScrollSync.targetOffset(
            sourceOffset: 9999,
            sourceContentHeight: 1000,
            sourceVisibleHeight: 600,
            targetContentHeight: 2000,
            targetVisibleHeight: 600
        )
        XCTAssertEqual(clampedHigh, 1400, accuracy: 0.001)
        let noScrollRange = PDFCompareScrollSync.targetOffset(
            sourceOffset: 100,
            sourceContentHeight: 500,
            sourceVisibleHeight: 600,
            targetContentHeight: 2000,
            targetVisibleHeight: 600
        )
        XCTAssertEqual(noScrollRange, 0, accuracy: 0.001)
        let nonFinite = PDFCompareScrollSync.targetOffset(
            sourceOffset: .nan,
            sourceContentHeight: 1000,
            sourceVisibleHeight: 600,
            targetContentHeight: 2000,
            targetVisibleHeight: 600
        )
        XCTAssertEqual(nonFinite, 0, accuracy: 0.001)
    }
}
