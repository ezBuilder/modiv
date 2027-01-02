import Darwin
import Foundation
import Testing
@testable import ModivBrokers
@testable import ModivCore

// MARK: - Isolated Test Doubles (Never touch real apps, launchd, admin auth, or ~/.Trash)

private final class MockLaunchctlRunner: CleanerLaunchctlRunner, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [[String]] = []

    func run(arguments: [String]) -> (exitCode: Int32, stdout: String) {
        lock.lock()
        calls.append(arguments)
        lock.unlock()
        return (0, "")
    }
}

private final class MockAppTerminator: CleanerAppTerminator, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [(bundleID: String, targetPaths: [String])] = []
    var onTerminate: ((String) -> Void)?

    func terminateAppAndHelpers(bundleID: String, targetPaths: [String]) {
        lock.lock()
        calls.append((bundleID, targetPaths))
        let cb = onTerminate
        lock.unlock()
        cb?(bundleID)
    }
}

private final class ConfigurableTrashPerformer: CleanerTrashPerformer, @unchecked Sendable {
    let trashDir: URL
    private let lock = NSLock()
    var errorForPath: [String: Error] = [:]
    var movedPaths: [String] = []

    init(trashDir: URL) {
        self.trashDir = trashDir.standardizedFileURL
        try? FileManager.default.createDirectory(at: self.trashDir, withIntermediateDirectories: true)
    }

    func moveToTrash(itemURL: URL) throws -> URL {
        let std = itemURL.standardizedFileURL
        lock.lock()
        let injectedError = errorForPath[std.path]
        lock.unlock()
        if let injectedError {
            throw injectedError
        }
        let baseName = std.lastPathComponent
        var dest = trashDir.appendingPathComponent(baseName)
        var suffix = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            dest = trashDir.appendingPathComponent("\(baseName)_\(suffix)")
            suffix += 1
        }
        try FileManager.default.moveItem(at: std, to: dest)
        lock.lock()
        movedPaths.append(std.path)
        lock.unlock()
        return dest
    }

    func restoreFromTrash(trashedURL: URL, to originalURL: URL) throws {
        let fm = FileManager.default
        let parent = originalURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try fm.moveItem(at: trashedURL, to: originalURL)
    }

    func fileExists(atPath path: String) -> Bool {
        var st = Darwin.stat()
        return Darwin.lstat(path, &st) == 0
    }
}

private final class MockAdminTrashPerformer: CleanerAdminTrashPerformer, @unchecked Sendable {
    private let lock = NSLock()
    var receivedBatches: [[CleanerAdminTrashItem]] = []
    var handler: (([CleanerAdminTrashItem], uid_t) -> [CleanerAdminTrashResultItem])?

    func moveItemsWithAdminPrivileges(
        _ items: [CleanerAdminTrashItem],
        uid: uid_t
    ) -> [CleanerAdminTrashResultItem] {
        lock.lock()
        receivedBatches.append(items)
        let custom = handler
        lock.unlock()
        if let custom {
            return custom(items, uid)
        }
        return items.map { item in
            let src = URL(fileURLWithPath: item.sourcePath)
            let dst = URL(fileURLWithPath: item.destinationPath)
            try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try FileManager.default.moveItem(at: src, to: dst)
                return CleanerAdminTrashResultItem(
                    sourcePath: item.sourcePath,
                    trashedPath: dst.standardizedFileURL.path,
                    succeeded: true,
                    isRestorable: true
                )
            } catch {
                return CleanerAdminTrashResultItem(
                    sourcePath: item.sourcePath,
                    trashedPath: nil,
                    succeeded: false,
                    isRestorable: false,
                    failureMessage: error.localizedDescription
                )
            }
        }
    }
}

private final class MutableRunningAppProvider: CleanerRunningAppProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var apps: [CleanerRunningAppInfo]

    init(apps: [CleanerRunningAppInfo] = []) {
        self.apps = apps
    }

    func setApps(_ newApps: [CleanerRunningAppInfo]) {
        lock.lock()
        apps = newApps
        lock.unlock()
    }

    func runningApps() -> [CleanerRunningAppInfo] {
        lock.lock()
        defer { lock.unlock() }
        return apps
    }
}

// MARK: - Cleaner Round 9 Uninstall Safety Tests

@Suite("Cleaner Round 9: Complete Uninstall Safety, TOCTOU, Permission-Only Admin & Undo")
struct CleanerRound9UninstallTests {

    private func makeSandbox() throws -> (
        root: URL,
        home: URL,
        library: URL,
        apps: URL,
        trash: URL,
        trashPerformer: ConfigurableTrashPerformer,
        launchctl: MockLaunchctlRunner,
        terminator: MockAppTerminator,
        adminPerformer: MockAdminTrashPerformer,
        runningApps: MutableRunningAppProvider,
        undoStore: CleanerUndoStore,
        broker: CleanerAuditBroker
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-cleaner-r9-\(UUID().uuidString)")
            .standardizedFileURL
        let home = root.appendingPathComponent("Home")
        let library = home.appendingPathComponent("Library")
        let apps = root.appendingPathComponent("Applications")
        let trash = root.appendingPathComponent("FakeTrash")
        let fm = FileManager.default
        try fm.createDirectory(at: library.appendingPathComponent("Caches"), withIntermediateDirectories: true)
        try fm.createDirectory(at: library.appendingPathComponent("Application Support"), withIntermediateDirectories: true)
        try fm.createDirectory(at: library.appendingPathComponent("LaunchAgents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)

        let trashPerformer = ConfigurableTrashPerformer(trashDir: trash)
        let launchctl = MockLaunchctlRunner()
        let terminator = MockAppTerminator()
        let adminPerformer = MockAdminTrashPerformer()
        let runningApps = MutableRunningAppProvider()
        let undoStore = CleanerUndoStore()

        let broker = CleanerAuditBroker(
            applicationsDir: apps,
            libraryDir: library,
            runningAppProvider: runningApps,
            trashPerformer: trashPerformer,
            undoStore: undoStore,
            launchctlRunner: launchctl,
            appTerminator: terminator,
            adminTrashPerformer: adminPerformer,
            trashDirectory: trash
        )

        return (root, home, library, apps, trash, trashPerformer, launchctl, terminator, adminPerformer, runningApps, undoStore, broker)
    }

    private func writeFakeApp(at dir: URL, name: String, bundleID: String) throws -> URL {
        let appURL = dir.appendingPathComponent("\(name).app")
        let contents = appURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.0"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return appURL
    }

    @Test("Permission error classifier distinguishes permission errors from other I/O errors")
    func testPermissionErrorClassification() {
        let cocoaNoPerm = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        let posixEacces = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let posixEperm = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrappedPerm = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteUnknownError,
            userInfo: [NSUnderlyingErrorKey: posixEacces]
        )
        let outOfSpace = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        let ioErr = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let readOnly = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteVolumeReadOnlyError)

        #expect(CleanerErrorClassifier.isPermissionDenied(cocoaNoPerm))
        #expect(CleanerErrorClassifier.isPermissionDenied(posixEacces))
        #expect(CleanerErrorClassifier.isPermissionDenied(posixEperm))
        #expect(CleanerErrorClassifier.isPermissionDenied(wrappedPerm))
        #expect(!CleanerErrorClassifier.isPermissionDenied(outOfSpace))
        #expect(!CleanerErrorClassifier.isPermissionDenied(ioErr))
        #expect(!CleanerErrorClassifier.isPermissionDenied(readOnly))
    }

    @Test("Uninstall blocks protected paths, symlink escapes, control chars, other apps, and records undo")
    func testUninstallSafetyAndUndoRecord() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let targetApp = try writeFakeApp(at: sb.apps, name: "SampleApp", bundleID: "com.acme.sample")
        let otherApp = try writeFakeApp(at: sb.apps, name: "SamplePro", bundleID: "com.acme.sample.pro")
        let targetCache = sb.library.appendingPathComponent("Caches/com.acme.sample")
        let otherCache = sb.library.appendingPathComponent("Caches/com.acme.sample.pro")
        let userDoc = sb.home.appendingPathComponent("Documents/secret.txt")
        let escapeLink = sb.library.appendingPathComponent("Caches/escape_to_docs")
        let agentPlist = sb.library.appendingPathComponent("LaunchAgents/com.acme.sample.agent.plist")

        try Data("cache".utf8).write(to: targetCache)
        try Data("other-cache".utf8).write(to: otherCache)
        try Data("secret".utf8).write(to: userDoc)
        try FileManager.default.createSymbolicLink(atPath: escapeLink.path, withDestinationPath: userDoc.path)
        try Data("<plist/>".utf8).write(to: agentPlist)

        let res = sb.broker.uninstallAppCompletely(
            bundleID: "com.acme.sample",
            paths: [
                targetApp.path,
                targetCache.path,
                agentPlist.path,
                otherCache.path,
                userDoc.path,
                escapeLink.path,
                "/Applications/Bad.app\nrm -rf /"
            ]
        )

        let trashed = Set(res["trashed"] as? [String] ?? [])
        let blocked = Set(res["blocked"] as? [String] ?? [])
        let failed = res["failed"] as? [String] ?? []

        #expect(trashed.contains(targetApp.path))
        #expect(trashed.contains(targetCache.path))
        #expect(trashed.contains(agentPlist.path))
        #expect(blocked.contains(otherCache.path))
        #expect(blocked.contains(userDoc.path))
        #expect(blocked.contains(escapeLink.path))
        #expect(failed.isEmpty)

        // Protected & other app files untouched
        #expect(FileManager.default.fileExists(atPath: otherApp.path))
        #expect(FileManager.default.fileExists(atPath: otherCache.path))
        #expect(FileManager.default.fileExists(atPath: userDoc.path))

        // Injected launchctl & terminator were used (no real system calls; launchd plist triggers post-bootout pass)
        #expect(sb.terminator.calls.count >= 1)
        #expect(sb.launchctl.calls.contains(where: { $0.first == "bootout" && $0.last == agentPlist.path }))
        #expect(sb.adminPerformer.receivedBatches.isEmpty)

        // Undo records created and restorable
        let records = sb.undoStore.allRecords()
        #expect(records.count == 3)
        guard let cacheRec = records.first(where: { $0.originalPath == targetCache.path }) else {
            Issue.record("Missing undo record for target cache")
            return
        }
        #expect(cacheRec.isRestorable)
        #expect(!cacheRec.trashedPath.isEmpty)
        let restoreOutcome = sb.broker.restoreTrashRecord(id: cacheRec.id)
        if case .restored(let restored) = restoreOutcome {
            #expect(restored.isRestored)
        } else {
            Issue.record("Expected cache record restore to succeed")
        }
        #expect(FileManager.default.fileExists(atPath: targetCache.path))
    }

    @Test("TOCTOU: file modified between preview and uninstall execution is skipped safely")
    func testUninstallTOCTOUSkipsModifiedFile() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let targetCache = sb.library.appendingPathComponent("Caches/com.acme.toctou")
        try Data("v1".utf8).write(to: targetCache)

        let plan = sb.broker.buildUninstallPreview(bundleID: "com.acme.toctou", paths: [targetCache.path])
        #expect(plan.willTrashItems.count == 1)

        let report = sb.broker.executeUninstall(plan: plan, bundleID: "com.acme.toctou") { path in
            if path == targetCache.path {
                try? Data("v2-modified-after-scan".utf8).write(to: targetCache)
            }
        }

        #expect(report.trashed.isEmpty)
        #expect(report.skipped.count == 1)
        #expect(report.skipped.first?.reason == .changedSinceScan)
        #expect(FileManager.default.fileExists(atPath: targetCache.path))
    }

    @Test("Only permission-denied errors escalate to admin performer; other errors fail directly")
    func testOnlyPermissionErrorEscalatesToAdmin() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let permFile = sb.library.appendingPathComponent("Caches/com.acme.perm")
        let ioFailFile = sb.library.appendingPathComponent("Caches/com.acme.iofail")
        try Data("perm-data".utf8).write(to: permFile)
        try Data("io-data".utf8).write(to: ioFailFile)

        sb.trashPerformer.errorForPath[permFile.path] = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteNoPermissionError
        )
        sb.trashPerformer.errorForPath[ioFailFile.path] = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteOutOfSpaceError
        )

        let plan = sb.broker.buildUninstallPreview(
            bundleID: "com.acme.perm",
            paths: [permFile.path, ioFailFile.path]
        )
        let report = sb.broker.executeUninstall(plan: plan, bundleID: "com.acme.perm")

        // Admin performer called ONLY with permFile, NEVER with ioFailFile
        #expect(sb.adminPerformer.receivedBatches.count == 1)
        let adminSources = sb.adminPerformer.receivedBatches[0].map(\.sourcePath)
        #expect(adminSources == [permFile.path])

        // ioFailFile is reported as failed and kept untouched
        #expect(report.failed.count == 1)
        #expect(report.failed.first?.path == ioFailFile.path)
        #expect(FileManager.default.fileExists(atPath: ioFailFile.path))

        // permFile was moved by admin performer and actual trash path recorded in undo store
        #expect(report.trashed.count == 1)
        let rec = try #require(report.trashed.first)
        #expect(rec.originalPath == permFile.path)
        #expect(rec.trashedPath.hasPrefix(sb.trash.path + "/"))
        #expect(FileManager.default.fileExists(atPath: rec.trashedPath))
    }

    @Test("Non-restorable admin-moved records are marked and reject automatic restore")
    func testNonRestorableRecordMarkedAndBlockedFromRestore() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let rootOwned = sb.library.appendingPathComponent("Caches/com.acme.rootitem")
        try Data("root-item".utf8).write(to: rootOwned)

        sb.trashPerformer.errorForPath[rootOwned.path] = NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(EACCES)
        )
        sb.adminPerformer.handler = { items, _ in
            items.map { item in
                let src = URL(fileURLWithPath: item.sourcePath)
                let dst = URL(fileURLWithPath: item.destinationPath)
                try? FileManager.default.moveItem(at: src, to: dst)
                return CleanerAdminTrashResultItem(
                    sourcePath: item.sourcePath,
                    trashedPath: dst.standardizedFileURL.path,
                    succeeded: true,
                    isRestorable: false,
                    unrestorableReason: "cleaner.undo.requires_admin_restore"
                )
            }
        }

        let plan = sb.broker.buildUninstallPreview(bundleID: "com.acme.rootitem", paths: [rootOwned.path])
        let report = sb.broker.executeUninstall(plan: plan, bundleID: "com.acme.rootitem")

        let rec = try #require(report.trashed.first)
        #expect(!rec.trashedPath.isEmpty)
        #expect(!rec.isRestorable)
        #expect(rec.unrestorableReason == "cleaner.undo.requires_admin_restore")

        let restoreOutcome = sb.broker.restoreTrashRecord(id: rec.id)
        if case .failed(_, _, let reason) = restoreOutcome {
            #expect(reason == .notRestorable("cleaner.undo.requires_admin_restore"))
        } else {
            Issue.record("Expected non-restorable record to fail restore cleanly")
        }
    }

    @Test("Legacy CleanerTrashRecord JSON without isRestorable decodes cleanly")
    func testLegacyTrashRecordDecodesSafely() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "records": [
            {
              "id": "rec-1",
              "batchID": "b-1",
              "originalPath": "/tmp/a.log",
              "trashedPath": "/tmp/Trash/a.log",
              "displayName": "a.log",
              "category": "Caches",
              "reason": "Old cache",
              "diskBytes": 1024,
              "trashedAt": "2026-01-01T00:00:00Z"
            },
            {
              "id": "rec-2",
              "batchID": "b-1",
              "originalPath": "/tmp/b.log",
              "trashedPath": "",
              "displayName": "b.log",
              "category": "Caches",
              "reason": "Unknown trash",
              "diskBytes": 512,
              "trashedAt": "2026-01-01T00:00:00Z"
            }
          ]
        }
        """
        let store = CleanerUndoStore()
        try store.importJSONData(Data(legacyJSON.utf8))
        let all = store.allRecords()
        #expect(all.count == 2)
        #expect(all[0].isRestorable == true)
        #expect(all[1].isRestorable == false)
    }

    @Test("All 10 languages define new Round 9 cleaner localization keys")
    func testRound9LocalizationKeysPresentInAll10Languages() {
        let newKeys = [
            "cleaner.reason.not_restorable",
            "cleaner.undo.not_restorable",
            "cleaner.undo.requires_admin_restore",
            "cleaner.undo.trash_path_unknown"
        ]
        for lang in ResolvedLanguage.allCases {
            let table = L10nCleanerTables.table(for: lang)
            for key in newKeys {
                let val = table[key] ?? ""
                #expect(!val.isEmpty, "Missing key \(key) for \(lang.rawValue)")
                let resolved = L10n.t(key, lang: lang)
                #expect(resolved == val && resolved != key, "L10n.t failed to resolve \(key) for \(lang.rawValue)")
            }
            #expect(L10n.t("cleaner.preview.title", lang: lang) != "cleaner.preview.title")
        }
    }
}
