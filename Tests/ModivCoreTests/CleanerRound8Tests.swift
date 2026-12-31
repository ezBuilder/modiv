import Darwin
import Foundation
import Testing
@testable import ModivBrokers
@testable import ModivCore

// MARK: - Isolated Test Doubles (Never touch real ~/.Trash or running apps)

private final class FakeTrashPerformer: CleanerTrashPerformer, @unchecked Sendable {
    let trashDir: URL
    private let lock = NSLock()
    var movedPaths: [String] = []

    init(trashDir: URL) {
        self.trashDir = trashDir.standardizedFileURL
        try? FileManager.default.createDirectory(at: self.trashDir, withIntermediateDirectories: true)
    }

    func moveToTrash(itemURL: URL) throws -> URL {
        let std = itemURL.standardizedFileURL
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

private struct FailingTrashPerformer: CleanerTrashPerformer {
    struct SimulatedTrashError: LocalizedError {
        var errorDescription: String? { "Simulated Trash volume failure" }
    }

    func moveToTrash(itemURL: URL) throws -> URL {
        throw SimulatedTrashError()
    }

    func restoreFromTrash(trashedURL: URL, to originalURL: URL) throws {
        throw SimulatedTrashError()
    }

    func fileExists(atPath path: String) -> Bool {
        var st = Darwin.stat()
        return Darwin.lstat(path, &st) == 0
    }
}

// MARK: - Cleaner Round 8 Test Suite

@Suite("Cleaner Round 8: Safety, Undo, Preview Parity, Duplicates & Large Files")
struct CleanerRound8Tests {

    private func makeTempSandbox() throws -> (root: URL, home: URL, library: URL, apps: URL, fakeTrash: FakeTrashPerformer) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-cleaner-r8-\(UUID().uuidString)")
            .standardizedFileURL
        let home = root.appendingPathComponent("Home")
        let library = home.appendingPathComponent("Library")
        let apps = root.appendingPathComponent("Applications")
        let trash = root.appendingPathComponent("FakeTrash")
        let fm = FileManager.default
        try fm.createDirectory(at: library.appendingPathComponent("Caches"), withIntermediateDirectories: true)
        try fm.createDirectory(at: library.appendingPathComponent("Application Support"), withIntermediateDirectories: true)
        try fm.createDirectory(at: library.appendingPathComponent("Preferences"), withIntermediateDirectories: true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        let fakeTrash = FakeTrashPerformer(trashDir: trash)
        return (root, home, library, apps, fakeTrash)
    }

    private func writeFakeAppBundle(at dir: URL, name: String, bundleID: String) throws -> URL {
        let appURL = dir.appendingPathComponent("\(name).app")
        let contentsURL = appURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.0.0"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contentsURL.appendingPathComponent("Info.plist"))
        return appURL
    }

    // 1. Protected paths, control chars, symlink escape
    @Test("Protected paths, control characters, and symlink escapes are blocked")
    func testProtectedPathsAndSymlinkEscapes() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let guardObj = CleanerSafetyGuard(
            homeDirectory: sb.home,
            runningAppProvider: StaticRunningAppProvider(apps: [])
        )

        #expect(guardObj.validateForTrash(rawPath: "/System/Library/CoreServices") == .protectedPath)
        #expect(guardObj.validateForTrash(rawPath: sb.home.path) == .protectedPath)
        #expect(guardObj.validateForTrash(rawPath: "\(sb.home.path)/Library/Group Containers/team.shared") == .protectedPath)
        #expect(guardObj.validateForTrash(rawPath: "\(sb.home.path)/safe\n/evil") == .controlCharactersInPath)

        // Direct symlink inside allowed root pointing outside allowed root
        let outsideFile = sb.root.appendingPathComponent("outside_secret.txt")
        try Data("secret".utf8).write(to: outsideFile)
        let escapeLink = sb.library.appendingPathComponent("Caches/escape_link.txt")
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: outsideFile)

        let skipReason = guardObj.validateForTrash(
            rawPath: escapeLink.path,
            allowedRoots: [sb.library.appendingPathComponent("Caches")],
            protectUserDocumentSubtrees: true
        )
        #expect(skipReason == .symlinkEscape)

        // Symlink pointing directly to /System
        let sysLink = sb.library.appendingPathComponent("Caches/sys_link")
        try FileManager.default.createSymbolicLink(atPath: sysLink.path, withDestinationPath: "/System")
        #expect(guardObj.isProtectedOrSymlinkEscape(sysLink.path) == .symlinkEscape)
    }

    // 2. TOCTOU protection
    @Test("TOCTOU: file modified between preview and execute is skipped and untouched")
    func testTOCTOUChangedSinceScanSkipped() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let target = sb.library.appendingPathComponent("Caches/toctou_item.bin")
        try Data(repeating: 0x41, count: 4096).write(to: target)

        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: StaticRunningAppProvider(apps: []))
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: sb.fakeTrash)

        let plan = engine.buildPreview(
            requests: [CleanerPreviewRequestItem(path: target.path, category: "Caches", reason: "Test")],
            allowedRoots: [sb.library.appendingPathComponent("Caches")]
        )
        #expect(plan.willTrashItems.count == 1)

        // Modify file after preview (different size + mtime)
        try Data(repeating: 0x42, count: 8192).write(to: target)

        let report = engine.execute(plan: plan)
        #expect(report.trashed.isEmpty)
        #expect(report.skipped.count == 1)
        #expect(report.skipped.first?.reason == .changedSinceScan)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    // 3. Running app protection
    @Test("Running app data is blocked from deletion")
    func testRunningAppDataBlocked() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let cacheDir = sb.library.appendingPathComponent("Caches/com.acme.runningapp")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 4096).write(to: cacheDir.appendingPathComponent("data.db"))

        let runningProvider = StaticRunningAppProvider(apps: [
            CleanerRunningAppInfo(bundleID: "com.acme.runningapp")
        ])
        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: runningProvider)
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: sb.fakeTrash)

        let plan = engine.buildPreview(
            requests: [CleanerPreviewRequestItem(path: cacheDir.path, category: "Caches", reason: "App cache")],
            allowedRoots: [sb.library.appendingPathComponent("Caches")]
        )
        #expect(plan.willTrashItems.isEmpty)
        #expect(plan.willSkipItems.count == 1)
        #expect(plan.willSkipItems.first?.skipReason == .appIsRunning(bundleID: "com.acme.runningapp"))

        let report = engine.execute(plan: plan)
        #expect(report.trashed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: cacheDir.path))
    }

    // 4. Similar-named other app protection
    @Test("Similar-named other app (com.acme.notes vs com.acme.notes.pro) is never matched or deleted")
    func testSimilarNamedAppNeverMatched() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let notesApp = try writeFakeAppBundle(at: sb.apps, name: "Notes", bundleID: "com.acme.notes")
        _ = try writeFakeAppBundle(at: sb.apps, name: "Notes Pro", bundleID: "com.acme.notes.pro")

        let notesCache = sb.library.appendingPathComponent("Caches/com.acme.notes")
        let notesHelper = sb.library.appendingPathComponent("Caches/com.acme.notes.helper")
        let notesProCache = sb.library.appendingPathComponent("Caches/com.acme.notes.pro")
        let notesProPlist = sb.library.appendingPathComponent("Preferences/com.acme.notes.pro.plist")

        try FileManager.default.createDirectory(at: notesCache, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesHelper, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notesProCache, withIntermediateDirectories: true)
        try Data("pro".utf8).write(to: notesProPlist)

        let broker = CleanerAuditBroker(
            applicationsDir: sb.apps,
            libraryDir: sb.library,
            runningAppProvider: StaticRunningAppProvider(apps: []),
            trashPerformer: sb.fakeTrash
        )

        let artifacts = broker.inspectApp(bundleID: "com.acme.notes", appName: "Notes", appPath: notesApp.path)
        let paths = Set(artifacts.map(\.path))

        #expect(paths.contains(notesCache.path))
        #expect(paths.contains(notesHelper.path))
        #expect(!paths.contains(notesProCache.path))
        #expect(!paths.contains(notesProPlist.path))

        // Even if someone passes notesProCache directly with targetBundleID = com.acme.notes, trashPaths blocks it!
        let res = broker.trashPaths([notesProCache.path], targetBundleID: "com.acme.notes")
        let blocked = (res["blocked"] as? [String]) ?? []
        #expect(blocked.contains(notesProCache.path))
        #expect(FileManager.default.fileExists(atPath: notesProCache.path))
    }

    // 5. Never silently fall back to permanent deletion when Trash fails
    @Test("Trash failure never falls back to permanent delete and preserves original file")
    func testTrashFailureNeverPermanentlyDeletes() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let target = sb.library.appendingPathComponent("Caches/keep_me.dat")
        try Data("important".utf8).write(to: target)

        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: StaticRunningAppProvider(apps: []))
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: FailingTrashPerformer())

        let plan = engine.buildPreview(
            requests: [CleanerPreviewRequestItem(path: target.path, category: "Caches", reason: "Cache")]
        )
        let report = engine.execute(plan: plan)

        #expect(report.trashed.isEmpty)
        #expect(report.failed.count == 1)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    // 6. Per-item undo restore & destination occupied protection
    @Test("Undo restores trashed file and refuses to overwrite if destination is occupied")
    func testUndoRestoreAndDestinationOccupied() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let fileA = sb.library.appendingPathComponent("Caches/fileA.txt")
        let fileB = sb.library.appendingPathComponent("Caches/fileB.txt")
        try Data("content-A".utf8).write(to: fileA)
        try Data("content-B".utf8).write(to: fileB)

        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: StaticRunningAppProvider(apps: []))
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: sb.fakeTrash)

        let plan = engine.buildPreview(requests: [
            CleanerPreviewRequestItem(path: fileA.path, category: "Caches", reason: "Cleanup"),
            CleanerPreviewRequestItem(path: fileB.path, category: "Caches", reason: "Cleanup")
        ])
        let report = engine.execute(plan: plan)
        #expect(report.trashed.count == 2)
        #expect(!FileManager.default.fileExists(atPath: fileA.path))
        #expect(!FileManager.default.fileExists(atPath: fileB.path))

        // Restore fileA -> succeeds
        let recA = try #require(report.trashed.first { $0.originalPath == fileA.path })
        let outcomeA = engine.restore(recordID: recA.id)
        if case .restored(let restoredRec) = outcomeA {
            #expect(restoredRec.isRestored)
        } else {
            Issue.record("Expected fileA restore to succeed")
        }
        #expect(try String(contentsOf: fileA, encoding: .utf8) == "content-A")

        // Create a brand new file at fileB's original path -> restore MUST NOT overwrite it!
        try Data("new-unrelated-file".utf8).write(to: fileB)
        let recB = try #require(report.trashed.first { $0.originalPath == fileB.path })
        let outcomeB = engine.restore(recordID: recB.id)
        if case .failed(_, _, let reason) = outcomeB {
            #expect(reason == .destinationOccupied(fileB.path))
        } else {
            Issue.record("Expected fileB restore to fail with destinationOccupied")
        }
        #expect(try String(contentsOf: fileB, encoding: .utf8) == "new-unrelated-file")
    }

    // 7. Preview & Execution Parity + Hardlink Non-Double-Counting
    @Test("Preview matches execution and hardlinks are never double-counted")
    func testPreviewParityAndHardlinkDeduplication() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let dir = sb.library.appendingPathComponent("Caches/hardlink_test")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let orig = dir.appendingPathComponent("blob_a.bin")
        let link = dir.appendingPathComponent("blob_b.bin")
        try Data(repeating: 0x7A, count: 65_536).write(to: orig)
        try FileManager.default.linkItem(at: orig, to: link)

        let singleSize = CleanerSizeCalculator.diskUsageBytes(at: orig)
        let dirSizeCalculator = CleanerSizeCalculator.diskUsageBytes(at: dir)
        let totalPairSize = CleanerSizeCalculator.totalDiskUsageBytes(for: [orig.path, link.path])
        let scannerSize = DiskMapScanner().fastDirectorySize(at: dir)

        #expect(singleSize > 0)
        #expect(dirSizeCalculator == singleSize)
        #expect(totalPairSize == singleSize)
        #expect(scannerSize == singleSize)

        // Preview & execute parity
        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: StaticRunningAppProvider(apps: []))
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: sb.fakeTrash)
        let plan = engine.buildPreview(requests: [
            CleanerPreviewRequestItem(path: orig.path, category: "Caches", reason: "Hardlink 1"),
            CleanerPreviewRequestItem(path: link.path, category: "Caches", reason: "Hardlink 2")
        ])
        #expect(plan.plannedReclaimBytes == singleSize)

        let report = engine.execute(plan: plan)
        #expect(report.matchesPreview)
        #expect(report.reclaimedBytes == plan.plannedReclaimBytes)
        #expect(report.trashed.count == plan.willTrashItems.count)
    }

    // 8. 3-Stage Duplicate Scanner, Keep-At-Least-One, Cancellation & Large Files
    @Test("3-stage duplicate detection, hardlink exclusion, keep-one guard, cancellation, and large files")
    func testDuplicateAndLargeFileScanner() throws {
        let sb = try makeTempSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let scanDir = sb.root.appendingPathComponent("ScanFolder")
        try FileManager.default.createDirectory(at: scanDir, withIntermediateDirectories: true)

        // True duplicate pair (20 KB)
        var dupPayload = Data(repeating: 0x11, count: 20_480)
        dupPayload[10_000] = 0x99
        let dup1 = scanDir.appendingPathComponent("dup1.dat")
        let dup2 = scanDir.appendingPathComponent("dup2.dat")
        try dupPayload.write(to: dup1)
        try dupPayload.write(to: dup2)

        // Hardlink to dup1 -> must NOT appear as a 3rd duplicate!
        let hardlink = scanDir.appendingPathComponent("dup1_hardlink.dat")
        try FileManager.default.linkItem(at: dup1, to: hardlink)

        // Same size (20 KB), same first 4KB and last 4KB, but DIFFERENT middle byte -> rejected in stage 3!
        var almostDupPayload = dupPayload
        almostDupPayload[10_000] = 0xAA
        let almostDup = scanDir.appendingPathComponent("almost_dup.dat")
        try almostDupPayload.write(to: almostDup)

        // Large file (128 KB, unique)
        let largeFile = scanDir.appendingPathComponent("large_video.bin")
        try Data(repeating: 0x33, count: 131_072).write(to: largeFile)

        let guardObj = CleanerSafetyGuard(homeDirectory: sb.home, runningAppProvider: StaticRunningAppProvider(apps: []))
        let scanner = CleanerDuplicateScanner(safetyGuard: guardObj)

        let result = scanner.scan(
            rootURL: scanDir,
            minDuplicateBytes: 1_024,
            minLargeFileBytes: 64 * 1_024,
            maxLargeFiles: 20
        )

        #expect(!result.wasCancelled)
        #expect(result.duplicateGroups.count == 1)
        let group = try #require(result.duplicateGroups.first)
        #expect(group.items.count == 2) // dup1 & dup2 only (hardlink & almostDup excluded)
        let groupPaths = Set(group.items.map(\.path))
        #expect(groupPaths.contains(dup2.path))
        #expect(groupPaths.contains(dup1.path) != groupPaths.contains(hardlink.path)) // exactly one hardlink path, never both
        #expect(!groupPaths.contains(almostDup.path))

        #expect(result.largeFiles.count == 1)
        #expect(result.largeFiles.first?.path == largeFile.path)

        // Keep-at-least-one guard when ALL files in group are selected
        let sanitized = CleanerDuplicateSelectionGuard.sanitizeSelection(
            selectedPaths: groupPaths,
            groups: result.duplicateGroups
        )
        #expect(sanitized.allowed.count == 1)
        #expect(sanitized.protectedPaths.count == 1)

        // Engine-level keep-at-least-one enforcement even if caller bypasses UI guard
        let engine = CleanerSafeTrashEngine(safetyGuard: guardObj, trashPerformer: sb.fakeTrash)
        let allRequests = group.items.map {
            CleanerPreviewRequestItem(path: $0.path, category: "Duplicate", reason: "Dup", duplicateGroupID: group.id)
        }
        let plan = engine.buildPreview(
            requests: allRequests,
            duplicateGroupTotalCounts: CleanerDuplicateSelectionGuard.groupTotalCounts(groups: result.duplicateGroups)
        )
        #expect(plan.willTrashItems.count == 1)
        #expect(plan.willSkipItems.count == 1)
        #expect(plan.willSkipItems.first?.skipReason == .duplicateMustKeepOne(groupID: group.id))

        // Cancellation test
        let cancelToken = CleanerScanCancellation()
        cancelToken.cancel()
        let cancelledRes = scanner.scan(rootURL: scanDir, cancellation: cancelToken)
        #expect(cancelledRes.wasCancelled)
    }

    // 9. Legacy JSON Decode Compatibility
    @Test("Legacy CleanerTrashRecord and undo history JSON decode without data loss")
    func testLegacyUndoHistoryJSONCompatibility() throws {
        let legacyJSON = """
        [
          {
            "path": "/tmp/old_cache.dat",
            "trashedPath": "/tmp/Trash/old_cache.dat",
            "sizeBytes": 12345
          }
        ]
        """
        let store = CleanerUndoStore()
        try store.importJSONData(Data(legacyJSON.utf8))
        let records = store.allRecords()
        #expect(records.count == 1)
        #expect(records[0].originalPath == "/tmp/old_cache.dat")
        #expect(records[0].trashedPath == "/tmp/Trash/old_cache.dat")
        #expect(records[0].diskBytes == 12345)
        #expect(records[0].displayName == "old_cache.dat")
        #expect(!records[0].isRestored)

        // Round-trip modern payload
        let exported = try store.exportJSONData()
        let store2 = CleanerUndoStore()
        try store2.importJSONData(exported)
        #expect(store2.allRecords().count == 1)
        #expect(store2.allRecords()[0].originalPath == "/tmp/old_cache.dat")
    }

    // 10. 10-Language Localization Parity
    @Test("L10nCleanerTables has complete 10-language key parity and non-empty values")
    func testCleanerLocalizationTenLanguages() {
        let baseKeys = Set(L10nCleanerTables.enTable.keys)
        #expect(!baseKeys.isEmpty)
        for lang in ResolvedLanguage.allCases {
            let table = L10nCleanerTables.table(for: lang)
            #expect(Set(table.keys) == baseKeys, "Missing or extra keys for language \(lang)")
            for (k, v) in table {
                #expect(!v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(lang):\(k)")
            }
        }
    }
}
