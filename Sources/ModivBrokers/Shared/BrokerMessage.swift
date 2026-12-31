import Foundation

/// Wording decided by a broker but read in the app language only when it is shown.
/// Brokers sit below the language tables, so they name a key instead of picking a language.
public enum BrokerMessage: Sendable, Equatable {
    /// Technical text that is the same in every language.
    case verbatim(String)
    /// A table key whose `%@` places are filled in order.
    case key(String, [BrokerMessage] = [])
    /// Technical text in front of a translated message.
    indirect case prefixed(String, BrokerMessage)
}
