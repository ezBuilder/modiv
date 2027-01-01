import AppKit
import XCTest
@testable import ModivBrokers

final class OCRTextRecognitionTests: XCTestCase {
    private let supported = ["en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR", "zh-Hans", "zh-Hant", "ko-KR", "ja-JP", "vi-VT"]

    func testUserLanguagesComeFirstAndAppLanguagesFollow() {
        let list = OCRTextRecognition.languages(preferred: ["zh-Hant-TW", "vi-VN", "en-GB"], supported: supported)
        XCTAssertEqual(Array(list.prefix(3)), ["zh-Hant", "vi-VT", "en-US"])
        XCTAssertEqual(Set(list).count, list.count)
        XCTAssertTrue(Set(OCRTextRecognition.appLanguages).isSubset(of: Set(list)))
    }

    func testUnsupportedLanguagesAreNeverRequested() {
        XCTAssertEqual(OCRTextRecognition.languages(preferred: ["xx-YY", "ja-JP"], supported: ["en-US"]), ["en-US"])
    }

    func testJoiningWrappedLinesAddsSpacesOnlyWhereTheScriptUsesThem() {
        XCTAssertEqual(OCRTextRecognition.joinWrappedLines(["会議は午後", "三時に始まります。"]), "会議は午後三時に始まります。")
        XCTAssertEqual(OCRTextRecognition.joinWrappedLines(["회의는 오후", "세 시에"]), "회의는 오후 세 시에")
        XCTAssertEqual(OCRTextRecognition.joinWrappedLines(["the meeting", "", "starts"]), "the meeting starts")
    }

    func testRecognizesTextBeyondKoreanAndEnglish() throws {
        for text in ["회의는 오후 세 시에 시작합니다", "会議は午後三時に始まります", "会议将于下午三点开始请准时参加", "La réunion a été déplacée à côté du théâtre"] {
            let image = try XCTUnwrap(render(text))
            XCTAssertEqual(VisionCaptureBroker.shared.recognize(cgImage: image).text, text)
        }
    }

    private func render(_ text: String) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: 1100, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1100, height: 120))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(
            at: NSPoint(x: 30, y: 40),
            withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black]
        )
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}
