import Foundation
import XCTest
@testable import ModivCore

final class SelfUninstallRecoveryTests: XCTestCase {
    func testFailuresStopRemovalAndRetryKeepsNeighbourAndExport() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let vault = root.appendingPathComponent("test-vault")
        let neighbour = root.appendingPathComponent("other-installation")
        let exported = root.appendingPathComponent("user-backup.modivbackup")
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        try fm.createDirectory(at: neighbour, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: vault.appendingPathComponent("data"))
        try Data("neighbour".utf8).write(to: neighbour.appendingPathComponent("data"))
        try Data("backup".utf8).write(to: exported)
        let uninstaller = SelfUninstaller(bundleID: "fixture.modiv")
        var serviceRegistered = true
        var credentials = true
        var preferences = true
        var shouldFail = true
        func remove() throws {
            try uninstaller.removeConfirmed(confirmed: true, vaultRootURL: vault, approvedVaultRootURL: vault,
                quiesce: {}, unregisterServices: {
                    if shouldFail { throw SelfUninstaller.RemovalError.incomplete("registration denied") }
                    serviceRegistered = false
                }, removeCredentials: { credentials = false }, clearPreferences: { preferences = false })
        }
        XCTAssertThrowsError(try remove())
        XCTAssertTrue(serviceRegistered)
        XCTAssertTrue(credentials)
        XCTAssertTrue(preferences)
        XCTAssertTrue(fm.fileExists(atPath: vault.path))
        shouldFail = false
        try remove()
        try remove()
        XCTAssertFalse(serviceRegistered)
        XCTAssertFalse(credentials)
        XCTAssertFalse(preferences)
        XCTAssertFalse(fm.fileExists(atPath: vault.path))
        XCTAssertEqual(try Data(contentsOf: neighbour.appendingPathComponent("data")), Data("neighbour".utf8))
        XCTAssertEqual(try Data(contentsOf: exported), Data("backup".utf8))
    }

    func testFailureOrderingKeepsCredentialsUntilAllFilesAndPreferencesAreRemoved() throws {
        let fm = FileManager.default
        for failingPhase in ["cache removal", "vault removal", "preference removal", "credential removal"] {
            let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? fm.removeItem(at: root) }
            let vault = root.appendingPathComponent("vault")
            let cache = root.appendingPathComponent("cache")
            let neighbor = root.appendingPathComponent("neighbor")
            try fm.createDirectory(at: vault, withIntermediateDirectories: true)
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            try fm.createDirectory(at: neighbor, withIntermediateDirectories: true)
            try Data("encrypted".utf8).write(to: vault.appendingPathComponent("data"))
            let uninstaller = SelfUninstaller(bundleID: "fixture.modiv")
            let keychain = InMemoryKeychainVault()
            try keychain.setSecret(Data("fixture-key".utf8), pluginID: "fixture.module", key: "key")
            var preferenceExists = true
            var fail = true
            func attempt() throws {
                try uninstaller.removeConfirmed(
                    confirmed: true, vaultRootURL: vault, approvedVaultRootURL: vault,
                    quiesce: {}, unregisterServices: {},
                    removeCredentials: {
                        if fail && failingPhase == "credential removal" {
                            throw SelfUninstaller.RemovalError.incomplete("credential denied")
                        }
                        _ = try keychain.deleteAllSecrets(for: "fixture.module")
                    },
                    clearPreferences: {
                        if fail && failingPhase == "preference removal" {
                            throw SelfUninstaller.RemovalError.incomplete("preferences denied")
                        }
                        preferenceExists = false
                    },
                    removeCaches: {
                        if fail && failingPhase == "cache removal" {
                            throw SelfUninstaller.RemovalError.incomplete("cache denied")
                        }
                        if fm.fileExists(atPath: cache.path) { try fm.removeItem(at: cache) }
                    },
                    removeVault: { path in
                        if fail && failingPhase == "vault removal" {
                            throw SelfUninstaller.RemovalError.incomplete("vault denied")
                        }
                        try fm.removeItem(at: path)
                    })
            }
            XCTAssertThrowsError(try attempt()) { error in
                guard let removalError = error as? SelfUninstaller.RemovalError,
                      case let .phaseFailed(phase, _, _) = removalError else {
                    return XCTFail("Expected phase failure, got \(error)")
                }
                XCTAssertEqual(phase, failingPhase)
            }
            XCTAssertEqual(try keychain.getSecret(pluginID: "fixture.module", key: "key"), Data("fixture-key".utf8))
            if ["cache removal", "vault removal"].contains(failingPhase) {
                XCTAssertTrue(fm.fileExists(atPath: vault.path))
                XCTAssertTrue(preferenceExists)
            } else {
                XCTAssertFalse(fm.fileExists(atPath: vault.path))
            }
            fail = false
            try attempt()
            try attempt()
            XCTAssertFalse(fm.fileExists(atPath: vault.path))
            XCTAssertFalse(fm.fileExists(atPath: cache.path))
            XCTAssertNil(try keychain.getSecret(pluginID: "fixture.module", key: "key"))
            XCTAssertFalse(preferenceExists)
            XCTAssertTrue(fm.fileExists(atPath: neighbor.path))
        }
    }

    func testPartiallyRemovedVaultKeepsEncryptionKeyForRetry() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let vault = root.appendingPathComponent("vault")
        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: vault.appendingPathComponent("a"))
        try Data("b".utf8).write(to: vault.appendingPathComponent("b"))
        let uninstaller = SelfUninstaller(bundleID: "fixture.modiv")
        var credentialsExist = true
        var interrupt = true
        func attempt() throws {
            try uninstaller.removeConfirmed(
                confirmed: true, vaultRootURL: vault, approvedVaultRootURL: vault,
                quiesce: {}, unregisterServices: {}, removeCredentials: { credentialsExist = false },
                clearPreferences: {}, removeVault: { path in
                    if interrupt {
                        try fm.removeItem(at: path.appendingPathComponent("a"))
                        throw SelfUninstaller.RemovalError.incomplete("partial delete")
                    }
                    try fm.removeItem(at: path)
                })
        }
        XCTAssertThrowsError(try attempt())
        XCTAssertTrue(credentialsExist)
        XCTAssertTrue(fm.fileExists(atPath: vault.appendingPathComponent("b").path))
        interrupt = false
        try attempt()
        XCTAssertFalse(credentialsExist)
        XCTAssertFalse(fm.fileExists(atPath: vault.path))
    }

    func testWrongPathAndSymlinkCannotBeRemoved() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let neighbour = root.appendingPathComponent("neighbour")
        let approved = root.appendingPathComponent("vault")
        try fm.createDirectory(at: neighbour, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: approved, withDestinationURL: neighbour)
        var touched = false
        let uninstaller = SelfUninstaller(bundleID: "fixture.modiv")
        func attempt(_ target: URL) throws {
            try uninstaller.removeConfirmed(confirmed: true, vaultRootURL: target, approvedVaultRootURL: approved,
                quiesce: { touched = true }, unregisterServices: {}, removeCredentials: {}, clearPreferences: {})
        }
        XCTAssertThrowsError(try attempt(neighbour))
        XCTAssertThrowsError(try attempt(approved))
        XCTAssertFalse(touched)
        XCTAssertTrue(fm.fileExists(atPath: neighbour.path))
    }
}
