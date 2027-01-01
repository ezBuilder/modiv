import CoreGraphics
import Foundation
import Vision

/// Shared on-device text recognition settings for capture, clipboard and PDF.
public enum OCRTextRecognition {
    /// Languages the app itself is offered in.
    static let appLanguages = [
        "ko-KR", "en-US", "ja-JP", "zh-Hans", "zh-Hant",
        "es-ES", "de-DE", "fr-FR", "pt-BR", "it-IT"
    ]

    /// The user's own languages first, then every app language. Never names an unsupported language,
    /// because Vision rejects the whole request when one identifier is unknown.
    public static func languages(preferred: [String], supported: [String]) -> [String] {
        var result: [String] = []
        for candidate in preferred.compactMap({ match($0, in: supported) }) + appLanguages
        where supported.contains(candidate) && !result.contains(candidate) {
            result.append(candidate)
        }
        return result
    }

    static func match(_ identifier: String, in supported: [String]) -> String? {
        let lower = identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        if lower == "zh" || lower.hasPrefix("zh-") {
            let traditional = ["zh-hant", "zh-tw", "zh-hk", "zh-mo"].contains { lower.hasPrefix($0) }
            let id = traditional ? "zh-Hant" : "zh-Hans"
            return supported.contains(id) ? id : nil
        }
        if let exact = supported.first(where: { $0.lowercased() == lower }) { return exact }
        let base = lower.split(separator: "-").first.map(String.init) ?? lower
        return supported.first { $0.lowercased().split(separator: "-").first.map(String.init) == base }
    }

    public static func makeRequest(
        preferred: [String] = Locale.preferredLanguages,
        completion: VNRequestCompletionHandler? = nil
    ) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest(completionHandler: completion)
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let list = languages(preferred: preferred, supported: supported)
        if !list.isEmpty { request.recognitionLanguages = list }
        return request
    }

    /// Joins wrapped lines. Japanese and Chinese do not put spaces between words, so none is added there.
    public static func joinWrappedLines(_ lines: [String]) -> String {
        lines.reduce(into: "") { text, line in
            guard !line.isEmpty else { return }
            if let last = text.unicodeScalars.last, let first = line.unicodeScalars.first,
               !(isUnspaced(last) && isUnspaced(first)) {
                text += " "
            }
            text += line
        }
    }

    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3001...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF01...0xFF60, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}
