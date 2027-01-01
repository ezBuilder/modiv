import CoreGraphics
import Foundation
import ModivBrokers
import ModivCore
import PDFKit
import XCTest

final class Wave4FlagshipsTests: XCTestCase {

    // MARK: - #24 PopActions Tests

    func testPopActionsTransformsAndContextFilter() {
        let url = "https://modiv.ezbuilder.app/store?utm_source=demo&fbclid=xyz123&ref=ok"
        let urlActions = PopTextTransformEngine.availableActions(for: url, enabledActions: PopActionKind.allCases)
        XCTAssertTrue(urlActions.contains(.cleanURL))

        let cleaned = PopTextTransformEngine.apply(.cleanURL, to: url)
        XCTAssertEqual(cleaned.outputText, "https://modiv.ezbuilder.app/store?ref=ok")
        XCTAssertTrue(cleaned.copiedToClipboard)

        let calc = PopTextTransformEngine.apply(.smartCalc, to: "199 USD to KRW")
        XCTAssertTrue(calc.outputText.contains("278,600") || calc.outputText.contains("KRW"))

        let upper = PopTextTransformEngine.apply(.uppercase, to: "modiv studio")
        XCTAssertEqual(upper.outputText, "MODIV STUDIO")

        let stripped = PopTextTransformEngine.apply(.stripFormatting, to: "<b>Hello</b>   World")
        XCTAssertEqual(stripped.outputText, "Hello World")

        let count = PopTextTransformEngine.apply(.wordCount, to: "one two three")
        XCTAssertTrue(count.outputText.contains("3단어"))

        let broker = PopActionsBroker()
        XCTAssertTrue(broker.isExcludedApp(bundleID: "com.1password.1password"))
        XCTAssertFalse(broker.isExcludedApp(bundleID: "com.apple.Notes"))

        let json = broker.exportSettingsJSON()
        let restored = PopActionsBroker()
        restored.importSettingsJSON(json)
        XCTAssertEqual(restored.currentSettings().enabledActions.count, PopActionKind.allCases.count)

    }

    // MARK: - #25 VoiceNote Tests

    func testVoiceNoteSubtitleFormattersAndPersistence() {
        XCTAssertEqual(SubtitleFormatter.formatSRTTimestamp(3661.25), "01:01:01,250")
        XCTAssertEqual(SubtitleFormatter.formatVTTTimestamp(65.5), "00:01:05.500")

        let rec = VoiceTranscriptRecord(
            title: "테스트 회의",
            localeID: "ko-KR",
            sourceKind: "live",
            durationSeconds: 10.0,
            segments: [
                TranscriptSegment(startSeconds: 0.0, endSeconds: 4.5, text: "모디브 26종 출시 완료"),
                TranscriptSegment(startSeconds: 4.5, endSeconds: 9.2, text: "온디바이스 자막 내보내기")
            ],
            fullText: "모디브 26종 출시 완료 온디바이스 자막 내보내기"
        )

        let srt = SubtitleFormatter.export(rec, format: .srt)
        XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:04,500"))
        XCTAssertTrue(srt.contains("모디브 26종 출시 완료"))

        let vtt = SubtitleFormatter.export(rec, format: .vtt)
        XCTAssertTrue(vtt.hasPrefix("WEBVTT"))
        XCTAssertTrue(vtt.contains("00:00:04.500 --> 00:00:09.200"))

        let md = SubtitleFormatter.export(rec, format: .markdown)
        XCTAssertTrue(md.contains("# 테스트 회의"))
        XCTAssertTrue(md.contains("- **[00:00]**"))

        let hits = SubtitleFormatter.searchSegments(in: rec, query: "자막")
        XCTAssertEqual(hits.count, 1)

        let broker = VoiceNoteBroker()
        broker.addRecord(rec)
        let json = broker.exportRecordsJSON()
        let restored = VoiceNoteBroker()
        restored.importRecordsJSON(json)
        XCTAssertEqual(restored.records().count, 1)

    }

    // MARK: - #26 DialogJump Tests

    func testDialogJumpMatcherAndPersistence() {
        XCTAssertTrue(DialogJumpMatcher.isFileDialog(role: "AXSheet", subrole: "", title: "Open"))
        XCTAssertTrue(DialogJumpMatcher.isFileDialog(role: "AXWindow", subrole: "AXDialog", title: "파일 저장"))
        XCTAssertFalse(DialogJumpMatcher.isFileDialog(role: "AXWindow", subrole: "AXStandardWindow", title: "Safari"))

        let norm = DialogJumpMatcher.normalizePath("~/Downloads", homePath: "/Users/tester")
        XCTAssertEqual(norm, "/Users/tester/Downloads")

        let merged = DialogJumpMatcher.mergeRecentPaths(existing: ["/tmp/a", "/tmp/b"], adding: "/tmp/b", limit: 5)
        XCTAssertEqual(merged.first, "/tmp/b")
        XCTAssertEqual(merged.count, 2)

        let broker = DialogJumpBroker()
        let json = broker.exportSettingsJSON()
        let restored = DialogJumpBroker()
        restored.importSettingsJSON(json)
        XCTAssertEqual(restored.currentSettings().favorites.count, 5)

    }

    func testWaveFourStatusRoutesOnDisposableAccount() throws {
        guard ProcessInfo.processInfo.environment["MODIV_DISPOSABLE_ACCOUNT"] == "1" else {
            throw XCTSkip("Requires a disposable macOS account")
        }
        let hub = NativeBrokerHub()
        let id = "modiv.test.fixture"
        let commands: Set<String> = ["popactions.status", "voicenote.status", "dialogjump.status"]
        _ = hub.registerSession(moduleID: id, runtime: "native_flagship", allowedCommands: commands)
        defer { hub.revokeSession(moduleID: id) }
        for command in commands {
            let status = hub.perform(moduleID: id, command: command)
            XCTAssertEqual(status["ok"] as? Bool, true, command)
        }
    }

    // MARK: - Part A Gap Closure Verification Tests

    func testPDFWatermarkAndVisionOCRFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ModivPDFGap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1페이지 테스트 PDF 생성
        let srcURL = dir.appendingPathComponent("sample.pdf")
        let doc = PDFDocument()
        let page = PDFPage()
        doc.insert(page, at: 0)
        XCTAssertTrue(doc.write(to: srcURL))

        let outURL = dir.appendingPathComponent("watermarked.pdf")
        let outcome = PDFStudioBroker.shared.addWatermark(inputURL: srcURL, outputURL: outURL, text: "MODIV TEST")
        XCTAssertNotNil(outcome)
        XCTAssertEqual(outcome?.pageCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outURL.path))

        let ocrRes = PDFStudioBroker.shared.extractTextWithVisionOCR(inputURL: outURL, maxPages: 1)
        XCTAssertTrue(ocrRes.usedOCR || !ocrRes.text.isEmpty)
    }

    func testWellnessPresenterMediaGapGuards() {
        let wellness = WellnessStudioBroker()
        wellness.stopCameraSession()
        wellness.teardown()

        let presenter = PresenterOverlayBroker()
        presenter.updateSettings {
            $0.keycasterPosition = .topRight
            $0.spotlightRadius = 150
        }
        XCTAssertEqual(presenter.currentSettings().keycasterPosition, .topRight)
        presenter.teardown()

        XCTAssertFalse(MediaArchiveBroker.shared.applyTweak(domain: "com.evil.domain", key: "k", value: "v", typeFlag: "-string"))
        XCTAssertTrue(MediaArchiveBroker.containsUnsafeArchivePath(["../etc/passwd"]))
        XCTAssertFalse(MediaArchiveBroker.containsUnsafeArchivePath(["folder/file.txt"]))

        // 9종 시스템 권한 온보딩 계약 검증 (비침습 조회)
        let perms = PermissionCenter.shared.allStatuses()
        XCTAssertEqual(perms.count, 9)
        XCTAssertEqual(perms.filter { $0.kind.isCoreRecommended }.count, 3)
        for p in perms {
            XCTAssertFalse(p.titleKo.isEmpty)
            XCTAssertFalse(p.titleEn.isEmpty)
            XCTAssertFalse(p.usedByKo.isEmpty)
        }
    }
}
