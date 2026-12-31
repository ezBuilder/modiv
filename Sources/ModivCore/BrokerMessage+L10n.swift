import Foundation
import ModivBrokers

extension BrokerMessage {
    public func text(lang: ResolvedLanguage) -> String {
        switch self {
        case .verbatim(let text):
            return text
        case .prefixed(let prefix, let message):
            return prefix + message.text(lang: lang)
        case .key(let key, let values):
            let pieces = L10n.t(key, lang: lang).components(separatedBy: "%@")
            var result = pieces[0]
            for (index, piece) in pieces.dropFirst().enumerated() {
                result += (index < values.count ? values[index].text(lang: lang) : "") + piece
            }
            return result
        }
    }
}
