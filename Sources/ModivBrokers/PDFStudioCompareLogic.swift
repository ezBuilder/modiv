import CoreGraphics
import Foundation
public enum PDFCompareLineKind: String, Equatable, Sendable {
    case unchanged
    case added
    case removed
}
public struct PDFCompareDiffLine: Identifiable, Equatable, Sendable {
    public let id: Int
    public let kind: PDFCompareLineKind
    public let text: String
    public let leftLineNumber: Int?
    public let rightLineNumber: Int?
    public init(id: Int, kind: PDFCompareLineKind, text: String, leftLineNumber: Int?, rightLineNumber: Int?) {
        self.id = id
        self.kind = kind
        self.text = text
        self.leftLineNumber = leftLineNumber
        self.rightLineNumber = rightLineNumber
    }
}
public enum PDFComparePageStatus: String, Equatable, Sendable {
    case identical
    case modified
    case onlyInLeft
    case onlyInRight
}
public struct PDFComparePageResult: Identifiable, Equatable, Sendable {
    public var id: Int { pageIndex }
    public let pageIndex: Int
    public let pageNumber: Int
    public let status: PDFComparePageStatus
    public let leftText: String
    public let rightText: String
    public let diffLines: [PDFCompareDiffLine]
    public let addedLineCount: Int
    public let removedLineCount: Int
    public let unchangedLineCount: Int
    public init(pageIndex: Int, status: PDFComparePageStatus, leftText: String, rightText: String, diffLines: [PDFCompareDiffLine]) {
        self.pageIndex = pageIndex
        self.pageNumber = pageIndex + 1
        self.status = status
        self.leftText = leftText
        self.rightText = rightText
        self.diffLines = diffLines
        var added = 0
        var removed = 0
        var unchanged = 0
        for line in diffLines {
            switch line.kind {
            case .added: added += 1
            case .removed: removed += 1
            case .unchanged: unchanged += 1
            }
        }
        self.addedLineCount = added
        self.removedLineCount = removed
        self.unchangedLineCount = unchanged
    }
}
public struct PDFCompareDocumentResult: Equatable, Sendable {
    public let leftPageCount: Int
    public let rightPageCount: Int
    public let pages: [PDFComparePageResult]
    public var totalPageSlots: Int { pages.count }
    public var identicalPageCount: Int { pages.filter { $0.status == .identical }.count }
    public var modifiedPageCount: Int { pages.filter { $0.status == .modified }.count }
    public var onlyInLeftCount: Int { pages.filter { $0.status == .onlyInLeft }.count }
    public var onlyInRightCount: Int { pages.filter { $0.status == .onlyInRight }.count }
    public var changedPageIndices: [Int] {
        pages.filter { $0.status != .identical }.map(\.pageIndex)
    }
    public var hasDifferences: Bool {
        !changedPageIndices.isEmpty
    }
    public init(leftPageCount: Int, rightPageCount: Int, pages: [PDFComparePageResult]) {
        self.leftPageCount = leftPageCount
        self.rightPageCount = rightPageCount
        self.pages = pages
    }
    public func nextChangedPage(after pageIndex: Int) -> Int? {
        changedPageIndices.first { $0 > pageIndex }
    }
    public func previousChangedPage(before pageIndex: Int) -> Int? {
        changedPageIndices.last { $0 < pageIndex }
    }
}
public enum PDFCompareEngine {
    /// Default cap on LCS dynamic programming table cells (`m * n`).
    public static let defaultMaxMatrixCells = 250_000
    /// Normalizes line endings to `\n` and trims trailing horizontal whitespace per line.
    public static func normalizeText(_ raw: String) -> String {
        let unified = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return unified
            .components(separatedBy: "\n")
            .map { line in
                var end = line.endIndex
                while end > line.startIndex {
                    let prev = line.index(before: end)
                    if line[prev] == " " || line[prev] == "\t" {
                        end = prev
                    } else {
                        break
                    }
                }
                return String(line[..<end])
            }
            .joined(separator: "\n")
    }
    /// Splits normalized PDF page text into lines. Empty or whitespace-only pages yield `[]`.
    public static func splitLines(_ raw: String) -> [String] {
        let normalized = normalizeText(raw)
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : normalized.components(separatedBy: "\n")
    }
    /// Computes a deterministic line-by-line diff between two normalized line arrays.
    /// Common prefix/suffix lines are trimmed first; if the middle slice exceeds `maxMatrixCells`,
    /// a bounded remove-then-add fallback is emitted to avoid unbounded memory usage.
    public static func computeLineDiff(
        left: [String],
        right: [String],
        maxMatrixCells: Int = defaultMaxMatrixCells
    ) -> [PDFCompareDiffLine] {
        var prefix = 0
        let minCount = min(left.count, right.count)
        while prefix < minCount && left[prefix] == right[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minCount - prefix)
            && left[left.count - 1 - suffix] == right[right.count - 1 - suffix] {
            suffix += 1
        }
        var result: [PDFCompareDiffLine] = []
        var nextID = 0
        func appendLine(_ kind: PDFCompareLineKind, _ text: String, _ leftNo: Int?, _ rightNo: Int?) {
            result.append(PDFCompareDiffLine(
                id: nextID,
                kind: kind,
                text: text,
                leftLineNumber: leftNo,
                rightLineNumber: rightNo
            ))
            nextID += 1
        }
        for idx in 0..<prefix {
            appendLine(.unchanged, left[idx], idx + 1, idx + 1)
        }
        let leftMidEnd = left.count - suffix
        let rightMidEnd = right.count - suffix
        let leftMid = Array(left[prefix..<leftMidEnd])
        let rightMid = Array(right[prefix..<rightMidEnd])
        if !leftMid.isEmpty || !rightMid.isEmpty {
            let cellBudget = max(0, maxMatrixCells)
            let canUseLCS = !leftMid.isEmpty
                && !rightMid.isEmpty
                && leftMid.count <= cellBudget / max(1, rightMid.count)
            if canUseLCS {
                let m = leftMid.count
                let n = rightMid.count
                let rowWidth = n + 1
                var dp = [Int](repeating: 0, count: (m + 1) * rowWidth)
                if m > 0 && n > 0 {
                    for i in stride(from: m - 1, through: 0, by: -1) {
                        for j in stride(from: n - 1, through: 0, by: -1) {
                            if leftMid[i] == rightMid[j] {
                                dp[i * rowWidth + j] = dp[(i + 1) * rowWidth + (j + 1)] + 1
                            } else {
                                let down = dp[(i + 1) * rowWidth + j]
                                let across = dp[i * rowWidth + (j + 1)]
                                dp[i * rowWidth + j] = down >= across ? down : across
                            }
                        }
                    }
                }
                var i = 0
                var j = 0
                while i < m && j < n {
                    if leftMid[i] == rightMid[j] {
                        appendLine(.unchanged, leftMid[i], prefix + i + 1, prefix + j + 1)
                        i += 1
                        j += 1
                    } else if dp[(i + 1) * rowWidth + j] >= dp[i * rowWidth + (j + 1)] {
                        appendLine(.removed, leftMid[i], prefix + i + 1, nil)
                        i += 1
                    } else {
                        appendLine(.added, rightMid[j], nil, prefix + j + 1)
                        j += 1
                    }
                }
                while i < m {
                    appendLine(.removed, leftMid[i], prefix + i + 1, nil)
                    i += 1
                }
                while j < n {
                    appendLine(.added, rightMid[j], nil, prefix + j + 1)
                    j += 1
                }
            } else {
                for offset in 0..<leftMid.count {
                    appendLine(.removed, leftMid[offset], prefix + offset + 1, nil)
                }
                for offset in 0..<rightMid.count {
                    appendLine(.added, rightMid[offset], nil, prefix + offset + 1)
                }
            }
        }
        for offset in 0..<suffix {
            let lIdx = leftMidEnd + offset
            let rIdx = rightMidEnd + offset
            appendLine(.unchanged, left[lIdx], lIdx + 1, rIdx + 1)
        }
        return result
    }
    /// Compares two PDF documents page-by-page using extracted plain text strings.
    public static func comparePages(
        leftPages: [String],
        rightPages: [String],
        maxMatrixCells: Int = defaultMaxMatrixCells
    ) -> PDFCompareDocumentResult {
        let total = max(leftPages.count, rightPages.count)
        var pageResults: [PDFComparePageResult] = []
        pageResults.reserveCapacity(total)
        for idx in 0..<total {
            let hasLeft = idx < leftPages.count
            let hasRight = idx < rightPages.count
            let leftRaw = hasLeft ? leftPages[idx] : ""
            let rightRaw = hasRight ? rightPages[idx] : ""
            let leftLines = splitLines(leftRaw)
            let rightLines = splitLines(rightRaw)
            let status: PDFComparePageStatus
            let diff: [PDFCompareDiffLine]
            if hasLeft && !hasRight {
                status = .onlyInLeft
                diff = computeLineDiff(left: leftLines, right: [], maxMatrixCells: maxMatrixCells)
            } else if !hasLeft && hasRight {
                status = .onlyInRight
                diff = computeLineDiff(left: [], right: rightLines, maxMatrixCells: maxMatrixCells)
            } else if leftLines == rightLines {
                status = .identical
                diff = computeLineDiff(left: leftLines, right: rightLines, maxMatrixCells: maxMatrixCells)
            } else {
                status = .modified
                diff = computeLineDiff(left: leftLines, right: rightLines, maxMatrixCells: maxMatrixCells)
            }
            pageResults.append(PDFComparePageResult(
                pageIndex: idx,
                status: status,
                leftText: leftRaw,
                rightText: rightRaw,
                diffLines: diff
            ))
        }
        return PDFCompareDocumentResult(
            leftPageCount: leftPages.count,
            rightPageCount: rightPages.count,
            pages: pageResults
        )
    }
}
public enum PDFCompareScrollSync {
    /// Maps a vertical scroll offset from a source scroll view onto a target scroll view
    /// using proportional progress clamped to `[0, 1]`.
    public static func targetOffset(
        sourceOffset: CGFloat,
        sourceContentHeight: CGFloat,
        sourceVisibleHeight: CGFloat,
        targetContentHeight: CGFloat,
        targetVisibleHeight: CGFloat
    ) -> CGFloat {
        guard sourceOffset.isFinite,
              sourceContentHeight.isFinite,
              sourceVisibleHeight.isFinite,
              targetContentHeight.isFinite,
              targetVisibleHeight.isFinite else {
            return 0
        }
        let sourceRange = sourceContentHeight - sourceVisibleHeight
        let targetRange = targetContentHeight - targetVisibleHeight
        guard sourceRange > 0, targetRange > 0 else {
            return 0
        }
        let ratio = min(max(sourceOffset / sourceRange, 0), 1)
        return ratio * targetRange
    }
}
