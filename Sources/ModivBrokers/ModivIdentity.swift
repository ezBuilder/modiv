import Foundation

/// Keep the shipping app compatible with existing vaults, services and Keychain items.
/// Development builds and unbundled test processes must never manage release data.
public enum ModivIdentity {
    public static let distribution = "app.ezbuilder.modiv"
    public static let development = distribution + ".dev"
    public static let protectedIDs = [distribution, development]
    public static let id = Bundle.main.bundleIdentifier == distribution ? distribution : development

    public static func pluginServicePrefix(for identifier: String = id) -> String {
        identifier == distribution ? "modiv.plugin." : identifier + ".plugin."
    }
}
