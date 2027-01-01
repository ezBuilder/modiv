import Darwin
import Foundation
import ModivCore

enum BackupRestoreCommand {
    static func run(_ arguments: [String]) throws {
        guard arguments.count == 3 else {
            throw VaultError.ioError("Usage: Modiv --restore-backup /path/to/archive.modivbackup")
        }
        guard let password = getpass("Recovery secret: "), !String(cString: password).isEmpty else {
            throw VaultError.ioError("A recovery secret is required.")
        }
        let engine = PurgeEngine(vault: try VaultStorage(), keychain: OSKeychainVault())
        let pluginID = try engine.restoreBackup(at: URL(fileURLWithPath: arguments[2]), recoverySecret: String(cString: password))
        print("Restored \(pluginID). Reauthorize any credentials before using it.")
    }
}
