import XCTest
import ModivBrokers
import ModivCore

final class ModivIdentityTests: XCTestCase {
    func testReleaseKeepsExistingVaultAndKeychainNames() {
        XCTAssertEqual(ModivIdentity.distribution, "app.ezbuilder.modiv")
        XCTAssertEqual(ModivIdentity.pluginServicePrefix(for: ModivIdentity.distribution), "modiv.plugin.")
        XCTAssertEqual(ModivAppSelfUpdater.distributionBundleID, ModivIdentity.distribution)
        XCTAssertEqual(ModivAppSelfUpdater.updaterIdentifier, ModivIdentity.distribution + ".updater")
        XCTAssertEqual(ModivCommunityConfig.githubOwner, "ezBuilder")
    }

    func testDevelopmentCannotRemoveReleaseCredentials() {
        XCTAssertEqual(ModivIdentity.development, "app.ezbuilder.modiv.dev")
        XCTAssertEqual(ModivIdentity.id, ModivIdentity.development)
        XCTAssertEqual(ClipboardCipher.service, "app.ezbuilder.modiv.dev.plugin.modiv.clipboard")
        XCTAssertFalse(ClipboardCipher.service.hasPrefix(ModivIdentity.pluginServicePrefix(for: ModivIdentity.distribution)))
        XCTAssertEqual(SelfUninstaller.defaultBundleID, ModivIdentity.development)
    }
}
