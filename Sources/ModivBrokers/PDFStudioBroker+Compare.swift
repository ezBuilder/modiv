import Foundation
import PDFKit
extension PDFStudioBroker {
    /// Extracts per-page text from both PDFs in read-only mode and computes page-by-page diffs.
    /// Neither source file is ever modified or overwritten.
    public func comparePDFs(
        leftURL: URL,
        rightURL: URL,
        leftPassword: String? = nil,
        rightPassword: String? = nil
    ) -> Result<PDFCompareDocumentResult, PDFStudioError> {
        let leftDoc: PDFDocument
        switch openDocument(url: leftURL, password: leftPassword) {
        case .success(let doc):
            leftDoc = doc
        case .failure(let err):
            return .failure(err)
        }
        let rightDoc: PDFDocument
        switch openDocument(url: rightURL, password: rightPassword) {
        case .success(let doc):
            rightDoc = doc
        case .failure(let err):
            return .failure(err)
        }
        var leftPages: [String] = []
        leftPages.reserveCapacity(leftDoc.pageCount)
        for idx in 0..<leftDoc.pageCount {
            leftPages.append(leftDoc.page(at: idx)?.string ?? "")
        }
        var rightPages: [String] = []
        rightPages.reserveCapacity(rightDoc.pageCount)
        for idx in 0..<rightDoc.pageCount {
            rightPages.append(rightDoc.page(at: idx)?.string ?? "")
        }
        return .success(PDFCompareEngine.comparePages(leftPages: leftPages, rightPages: rightPages))
    }
}
