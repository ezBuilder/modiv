import Darwin
import Foundation
import Testing
@testable import ModivBrokers

private final class NestedMockLaunchctlRunner: CleanerLaunchctlRunner, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [[String]] = []

    func run(arguments: [String]) -> (exitCode: Int32, stdout: String) {
        lock.lock()
        calls.append(arguments)
        lock.unlock()
        return (0, "")
    }
}

private final class NestedMockAppTerminator: CleanerAppTerminator, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [(bundleID: String, targetPaths: [String])] = []

    func terminateAppAndHelpers(bundleID: String, targetPaths: [String]) {
        lock.lock()
        calls.append((bundleID, targetPaths))
        lock.unlock()
    }
}

private final class NestedMockTrashPerformer: CleanerTrashPerformer, @unchecked Sendable {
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
        var st = Darwin.stat()
        while Darwin.lstat(dest.path, &st) == 0 {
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

private final class NestedMockAdminTrashPerformer: CleanerAdminTrashPerformer, @unchecked Sendable {
    private let lock = NSLock()
    var receivedBatches: [[CleanerAdminTrashItem]] = []

    func moveItemsWithAdminPrivileges(
        _ items: [CleanerAdminTrashItem],
        uid: uid_t
    ) -> [CleanerAdminTrashResultItem] {
        lock.lock()
        receivedBatches.append(items)
        lock.unlock()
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

@Suite("Cleaner Nested Apps, Launchd Symlinks & Vendor Folder Cleanup")
struct CleanerNestedAppTests {

    private func makeSandbox() throws -> (
        root: URL,
        home: URL,
        library: URL,
        apps: URL,
        trash: URL,
        trashPerformer: NestedMockTrashPerformer,
        launchctl: NestedMockLaunchctlRunner,
        terminator: NestedMockAppTerminator,
        adminPerformer: NestedMockAdminTrashPerformer,
        broker: CleanerAuditBroker
    ) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("modiv-cleaner-nested-\(UUID().uuidString)")
            .standardizedFileURL
        let home = root.appendingPathComponent("Home")
        let library = home.appendingPathComponent("Library")
        let apps = root.appendingPathComponent("Applications")
        let trash = root.appendingPathComponent("FakeTrash")
        let fm = FileManager.default
        try fm.createDirectory(at: library.appendingPathComponent("LaunchAgents"), withIntermediateDirectories: true)
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)

        let trashPerformer = NestedMockTrashPerformer(trashDir: trash)
        let launchctl = NestedMockLaunchctlRunner()
        let terminator = NestedMockAppTerminator()
        let adminPerformer = NestedMockAdminTrashPerformer()
        let broker = CleanerAuditBroker(
            applicationsDir: apps,
            libraryDir: library,
            runningAppProvider: StaticRunningAppProvider(apps: []),
            trashPerformer: trashPerformer,
            undoStore: CleanerUndoStore(),
            launchctlRunner: launchctl,
            appTerminator: terminator,
            adminTrashPerformer: adminPerformer,
            trashDirectory: trash
        )
        return (root, home, library, apps, trash, trashPerformer, launchctl, terminator, adminPerformer, broker)
    }

    private func writeFakeApp(at dir: URL, name: String, bundleID: String) throws -> URL {
        let appURL = dir.appendingPathComponent("\(name).app")
        let contents = appURL.appendingPathComponent("Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        let resources = contents.appendingPathComponent("Resources")
        let fm = FileManager.default
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.0"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try Data("#!/bin/sh\n".utf8).write(to: macOS.appendingPathComponent(name))
        return appURL
    }

    @Test("Nested vendor folder apps are scanned, hidden folder apps excluded, launchd symlink deleted first, and empty vendor folder removed")
    func testNestedAppScanLaunchdSymlinkAndEmptyVendorCleanup() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }
        let fm = FileManager.default

        let vendorDir = sb.apps.appendingPathComponent("UniSignCRSV3")
        let hiddenDir = sb.apps.appendingPathComponent(".backup")
        try fm.createDirectory(at: vendorDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        let topApp = try writeFakeApp(at: sb.apps, name: "TopApp", bundleID: "com.acme.top")
        let ccApp = try writeFakeApp(at: vendorDir, name: "CCDaemon", bundleID: "com.crosscert.CCDaemon")
        let uniApp = try writeFakeApp(at: vendorDir, name: "UniCRSLocalServer", bundleID: "com.crosscert.unicrslocalserver")
        _ = try writeFakeApp(at: hiddenDir, name: "HiddenRollback", bundleID: "com.acme.hidden")

        // 1. 스캔 목록에 1단계 하위 폴더 앱 2개와 최상위 앱이 나오고, 숨김 폴더 앱은 제외된다.
        let scanned = sb.broker.scanApplications(limit: 50)
        let scannedIDs = Set(scanned.map(\.bundleID))
        #expect(scannedIDs.contains("com.acme.top"))
        #expect(scannedIDs.contains("com.crosscert.CCDaemon"))
        #expect(scannedIDs.contains("com.crosscert.unicrslocalserver"))
        #expect(!scannedIDs.contains("com.acme.hidden"))
        let scannedTopPath = try #require(scanned.first(where: { $0.bundleID == "com.acme.top" })?.path)
        #expect(URL(fileURLWithPath: scannedTopPath).resolvingSymlinksInPath().path == topApp.resolvingSymlinksInPath().path)

        // 2. 번들 ID와 이름이 다른 launchd plist 심볼릭 링크(앱 내부 실행 파일 지정)가 탐지된다.
        let embeddedPlist = uniApp.appendingPathComponent("Contents/Resources/com.unicrslocalserver.agent.plist")
        let launchdDict: [String: Any] = [
            "Label": "com.unicrslocalserver.agent",
            "ProgramArguments": [uniApp.appendingPathComponent("Contents/MacOS/UniCRSLocalServer").path],
            "RunAtLoad": true,
            "KeepAlive": true
        ]
        let launchdData = try PropertyListSerialization.data(fromPropertyList: launchdDict, format: .xml, options: 0)
        try launchdData.write(to: embeddedPlist)

        let agentLink = sb.library.appendingPathComponent("LaunchAgents/com.unicrslocalserver.agent.plist")
        try fm.createSymbolicLink(at: agentLink, withDestinationURL: embeddedPlist)

        let artifacts = sb.broker.inspectApp(
            bundleID: "com.crosscert.unicrslocalserver",
            appName: "UniCRSLocalServer",
            appPath: uniApp.path
        )
        let artifactPaths = Set(artifacts.map(\.path))
        #expect(artifactPaths.contains(uniApp.standardizedFileURL.path))
        #expect(artifactPaths.contains(agentLink.standardizedFileURL.path))

        // 3. UniCRSLocalServer 삭제 시 launchd 링크를 앱보다 먼저 처리하고 링크·앱 모두 제거한다.
        let uniPlan = sb.broker.buildUninstallPreview(
            bundleID: "com.crosscert.unicrslocalserver",
            paths: [uniApp.path, agentLink.path]
        )
        #expect(uniPlan.items.filter { $0.skipReason != nil }.isEmpty)
        #expect(uniPlan.willTrashItems.count == 2)

        let uniReport = sb.broker.executeUninstall(plan: uniPlan, bundleID: "com.crosscert.unicrslocalserver")
        #expect(uniReport.failed.isEmpty)
        #expect(uniReport.skipped.isEmpty)
        #expect(uniReport.trashed.count == 2)
        #expect(sb.trashPerformer.movedPaths.first == agentLink.standardizedFileURL.path)
        #expect(sb.trashPerformer.movedPaths.last == uniApp.standardizedFileURL.path)

        var st = Darwin.stat()
        #expect(Darwin.lstat(agentLink.path, &st) != 0)
        #expect(Darwin.lstat(uniApp.path, &st) != 0)
        #expect(sb.launchctl.calls.contains(where: { $0.contains(agentLink.standardizedFileURL.path) }))
        // 아직 CCDaemon.app이 남아 있으므로 제작사 폴더는 유지된다.
        #expect(fm.fileExists(atPath: vendorDir.path))

        // 4. 남은 CCDaemon.app까지 삭제하면(.DS_Store만 남아도) 빈 제작사 폴더까지 정리된다.
        try Data().write(to: vendorDir.appendingPathComponent(".DS_Store"))
        let ccPlan = sb.broker.buildUninstallPreview(
            bundleID: "com.crosscert.CCDaemon",
            paths: [ccApp.path]
        )
        let ccReport = sb.broker.executeUninstall(plan: ccPlan, bundleID: "com.crosscert.CCDaemon")
        #expect(ccReport.failed.isEmpty)
        #expect(ccReport.trashed.count == 1)
        #expect(!fm.fileExists(atPath: vendorDir.path))
    }

    @Test("Permission-denied launchd symlink and nested app preserve launchd-first order in admin batch and clean empty vendor folder")
    func testAdminBatchPreservesLaunchdOrderAndCleansVendorFolder() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }
        let fm = FileManager.default

        let vendorDir = sb.apps.appendingPathComponent("UniSignCRSV3")
        try fm.createDirectory(at: vendorDir, withIntermediateDirectories: true)
        let uniApp = try writeFakeApp(at: vendorDir, name: "UniCRSLocalServer", bundleID: "com.crosscert.unicrslocalserver")

        let embeddedPlist = uniApp.appendingPathComponent("Contents/Resources/com.unicrslocalserver.agent.plist")
        let launchdDict: [String: Any] = [
            "Label": "com.unicrslocalserver.agent",
            "Program": uniApp.appendingPathComponent("Contents/MacOS/UniCRSLocalServer").path
        ]
        try PropertyListSerialization.data(fromPropertyList: launchdDict, format: .xml, options: 0)
            .write(to: embeddedPlist)

        let agentLink = sb.library.appendingPathComponent("LaunchAgents/com.unicrslocalserver.agent.plist")
        try fm.createSymbolicLink(at: agentLink, withDestinationURL: embeddedPlist)

        let permErr = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        sb.trashPerformer.errorForPath[agentLink.standardizedFileURL.path] = permErr
        sb.trashPerformer.errorForPath[uniApp.standardizedFileURL.path] = permErr

        let plan = sb.broker.buildUninstallPreview(
            bundleID: "com.crosscert.unicrslocalserver",
            paths: [uniApp.path, agentLink.path]
        )
        let report = sb.broker.executeUninstall(plan: plan, bundleID: "com.crosscert.unicrslocalserver")

        #expect(report.failed.isEmpty)
        #expect(report.skipped.isEmpty)
        #expect(report.trashed.count == 2)
        #expect(sb.adminPerformer.receivedBatches.count == 1)
        let batch = try #require(sb.adminPerformer.receivedBatches.first)
        #expect(batch.count == 2)
        #expect(batch[0].sourcePath == agentLink.standardizedFileURL.path)
        #expect(batch[0].isLaunchdPlist == true)
        #expect(batch[1].sourcePath == uniApp.standardizedFileURL.path)
        #expect(batch[1].isLaunchdPlist == false)
        #expect(!fm.fileExists(atPath: vendorDir.path))
    }

    @Test("System /Library LaunchAgents and LaunchDaemons pass allowed roots validation")
    func testSystemLaunchdAllowedRootsValidation() throws {
        let sb = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: sb.root) }

        let allowedRoots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchDaemons")
        ]

        // 존재하지 않는 가상의 시스템 launchd plist 경로라도 허용 루트 및 보호 경로 검사를 통과해야 한다.
        let agentSkip = sb.broker.safetyGuard.validateForTrash(
            rawPath: "/Library/LaunchAgents/com.example.nested.agent.plist",
            allowedRoots: allowedRoots,
            targetBundleID: "com.example.nested",
            protectUserDocumentSubtrees: true
        )
        let daemonSkip = sb.broker.safetyGuard.validateForTrash(
            rawPath: "/Library/LaunchDaemons/com.example.nested.daemon.plist",
            allowedRoots: allowedRoots,
            targetBundleID: "com.example.nested",
            protectUserDocumentSubtrees: true
        )
        #expect(agentSkip == nil)
        #expect(daemonSkip == nil)
    }
}
