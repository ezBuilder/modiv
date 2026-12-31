import Darwin
import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class AutoFolderRound7Tests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        let canonicalTmp = AutoFolderPathGuard.canonicalPath(FileManager.default.temporaryDirectory.path)
        tempRoot = URL(fileURLWithPath: canonicalTmp, isDirectory: true)
            .appendingPathComponent("modiv-autofolder-r7-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    // MARK: - 1. Legacy JSON Compatibility

    func testLegacyRuleJSONDecodesAndEvaluatesIdentically() throws {
        let watchDir = tempRoot.appendingPathComponent("LegacyWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("LegacyDest", isDirectory: true)
        try FileManager.default.createDirectory(at: watchDir, withIntermediateDirectories: true)

        // Exact legacy schema without `conditionGroup` or `settlingSeconds` keys.
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "name": "Legacy Screenshots",
            "enabled": true,
            "watchPath": "\(watchDir.path)",
            "matchExtensions": ["png", "jpg"],
            "nameRegex": "(?i)screen",
            "minSizeMB": 0,
            "olderThanDays": 0,
            "actionKind": "moveToFolder",
            "destinationPath": "\(destDir.path)",
            "tagName": "정리됨",
            "renameTemplate": "{date}_{name}"
          }
        ]
        """

        let broker = AutoFolderBroker()
        broker.importRulesJSON(legacyJSON)
        let decoded = broker.currentRules()
        XCTAssertEqual(decoded.count, 1)
        let rule = try XCTUnwrap(decoded.first)
        XCTAssertNil(rule.conditionGroup)
        XCTAssertEqual(rule.settlingSeconds, 0)
        XCTAssertEqual(rule.effectiveConditionGroup.matchMode, .all)
        XCTAssertEqual(rule.effectiveConditionGroup.conditions.count, 2)

        let hit = watchDir.appendingPathComponent("Screen_01.png")
        let wrongExt = watchDir.appendingPathComponent("Screen_02.txt")
        let wrongName = watchDir.appendingPathComponent("photo_03.png")
        try Data("a".utf8).write(to: hit)
        try Data("b".utf8).write(to: wrongExt)
        try Data("c".utf8).write(to: wrongName)

        let plan = broker.plan(rule: rule)
        XCTAssertEqual(plan.matchedItems.map(\.sourcePath), [hit.path])
        XCTAssertEqual(plan.skippedItems.count, 2)
    }

    // MARK: - 2. Condition Groups (All / Any / None + 1-Level Subgroup)

    func testConditionGroupsAllAnyNoneNegatedAndOneLevelSubgroup() {
        let now = Date(timeIntervalSince1970: 1_767_200_000)
        let oldDate = now.addingTimeInterval(-10 * 86400)
        let recentDate = now.addingTimeInterval(-1 * 86400)

        let pdfInvoice = AutoFolderFileMetadata(
            fileName: "Invoice_2026_Final.pdf",
            byteSize: 2 * 1024 * 1024,
            modificationDate: oldDate,
            tags: ["Finance"]
        )
        let draftPdf = AutoFolderFileMetadata(
            fileName: "Invoice_draft.pdf",
            byteSize: 2 * 1024 * 1024,
            modificationDate: recentDate,
            tags: []
        )
        let pngShot = AutoFolderFileMetadata(
            fileName: "receipt_scan.png",
            byteSize: 512 * 1024,
            modificationDate: oldDate,
            tags: ["Finance"]
        )

        // Root ALL: (extension in [pdf, png]) AND (NOT name contains "draft") AND subgroup ANY (namePrefix "invoice" OR hasTag "Finance")
        let group = AutoFolderConditionGroup(
            matchMode: .all,
            conditions: [
                AutoFolderCondition(field: .fileExtension, value: "pdf, png"),
                AutoFolderCondition(field: .nameContains, value: "draft", negated: true)
            ],
            subgroups: [
                AutoFolderConditionGroup(
                    matchMode: .any,
                    conditions: [
                        AutoFolderCondition(field: .namePrefix, value: "invoice"),
                        AutoFolderCondition(field: .hasTag, value: "Finance")
                    ]
                )
            ]
        )

        let evalInvoice = AutoFolderConditionEvaluator.evaluate(group: group, file: pdfInvoice, now: now)
        XCTAssertTrue(evalInvoice.matched)
        XCTAssertFalse(evalInvoice.matchedReasons.isEmpty)

        let evalDraft = AutoFolderConditionEvaluator.evaluate(group: group, file: draftPdf, now: now)
        XCTAssertFalse(evalDraft.matched)

        let evalPng = AutoFolderConditionEvaluator.evaluate(group: group, file: pngShot, now: now)
        XCTAssertTrue(evalPng.matched)

        // NONE group: matches only files that satisfy NONE of the conditions
        let noneGroup = AutoFolderConditionGroup(
            matchMode: .none,
            conditions: [
                AutoFolderCondition(field: .fileExtension, value: "pdf"),
                AutoFolderCondition(field: .nameContains, value: "draft")
            ]
        )
        XCTAssertFalse(AutoFolderConditionEvaluator.evaluate(group: noneGroup, file: pdfInvoice, now: now).matched)
        XCTAssertFalse(AutoFolderConditionEvaluator.evaluate(group: noneGroup, file: draftPdf, now: now).matched)
        XCTAssertTrue(AutoFolderConditionEvaluator.evaluate(group: noneGroup, file: pngShot, now: now).matched)
    }

    // MARK: - 3. No Overwrite on Move & Rename Collisions

    func testNoOverwriteOnMoveCollisionPreservesBothFiles() throws {
        let fm = FileManager.default
        let watchDir = tempRoot.appendingPathComponent("MoveIn", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("MoveOut", isDirectory: true)
        try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let existing = destDir.appendingPathComponent("report.pdf")
        let incoming = watchDir.appendingPathComponent("report.pdf")
        try Data("ORIGINAL_DEST".utf8).write(to: existing)
        try Data("INCOMING_NEW".utf8).write(to: incoming)

        let broker = AutoFolderBroker()
        let rule = AutoFolderRule(
            name: "Move PDF",
            watchPath: watchDir.path,
            matchExtensions: ["pdf"],
            actionKind: .moveToFolder,
            destinationPath: destDir.path
        )

        let plan = broker.plan(rule: rule)
        XCTAssertEqual(plan.matchedItems.count, 1)
        let expectedDest = destDir.appendingPathComponent("report (2).pdf").path
        XCTAssertEqual(plan.matchedItems[0].resolvedDestinationPath, expectedDest)

        let moved = broker.execute(rule: rule)
        XCTAssertEqual(moved.count, 1)
        XCTAssertEqual(moved[0].newPath, expectedDest)

        // Original destination file untouched; incoming preserved under unique name.
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "ORIGINAL_DEST")
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: expectedDest), encoding: .utf8), "INCOMING_NEW")
    }

    // MARK: - 4. In-Use / Active Download Protection

    func testInUseFilesAreSkippedAcrossAllSignals() throws {
        let fm = FileManager.default
        let watchDir = tempRoot.appendingPathComponent("Downloads", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("Sorted", isDirectory: true)
        try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let crdownload = watchDir.appendingPathComponent("movie.mp4.crdownload")
        let partFile = watchDir.appendingPathComponent("archive.zip.part")
        let progressFile = watchDir.appendingPathComponent("copying.png")
        let lockedFile = watchDir.appendingPathComponent("writing.png")
        let readyFile = watchDir.appendingPathComponent("ready.png")

        try Data("1".utf8).write(to: crdownload)
        try Data("2".utf8).write(to: partFile)
        try Data("3".utf8).write(to: progressFile)
        try Data("4".utf8).write(to: lockedFile)
        try Data("5".utf8).write(to: readyFile)

        // Mark progressFile with macOS download/copy progress xattr.
        let frac = "0.45"
        _ = frac.withCString { ptr in
            setxattr(progressFile.path, "com.apple.progress.fractionCompleted", ptr, strlen(ptr), 0, 0)
        }

        // Hold an advisory exclusive flock on lockedFile.
        let lockFD = open(lockedFile.path, O_RDWR)
        XCTAssertGreaterThanOrEqual(lockFD, 0)
        defer {
            if lockFD >= 0 {
                _ = flock(lockFD, LOCK_UN)
                close(lockFD)
            }
        }
        XCTAssertEqual(flock(lockFD, LOCK_EX | LOCK_NB), 0)

        let broker = AutoFolderBroker()
        let rule = AutoFolderRule(
            name: "Move All",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path
        )

        let plan = broker.plan(rule: rule)
        XCTAssertEqual(plan.matchedItems.map { URL(fileURLWithPath: $0.sourcePath).lastPathComponent }, ["ready.png"])

        let inUseSkipped = Set(
            plan.skippedItems
                .filter { $0.reason == .fileInUse }
                .map { URL(fileURLWithPath: $0.sourcePath).lastPathComponent }
        )
        XCTAssertTrue(inUseSkipped.contains("movie.mp4.crdownload"))
        XCTAssertTrue(inUseSkipped.contains("archive.zip.part"))
        XCTAssertTrue(inUseSkipped.contains("copying.png"))
        XCTAssertTrue(inUseSkipped.contains("writing.png"))

        // Settling window check: freshly written ready.png should be skipped if settlingSeconds = 10.
        var settlingRule = rule
        settlingRule.settlingSeconds = 10
        let settlingPlan = broker.plan(rule: settlingRule, now: Date())
        XCTAssertTrue(settlingPlan.matchedItems.isEmpty)
        XCTAssertTrue(settlingPlan.skippedItems.contains {
            URL(fileURLWithPath: $0.sourcePath).lastPathComponent == "ready.png" && $0.reason == .fileInUse
        })
    }

    // MARK: - 5. Loop Prevention (Rename, Tag, Same Dir, Ping-Pong A <-> B)

    func testLoopPreventionForRenameSameFolderAndPingPong() throws {
        let fm = FileManager.default
        let dirA = tempRoot.appendingPathComponent("DirA", isDirectory: true)
        let dirB = tempRoot.appendingPathComponent("DirB", isDirectory: true)
        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)

        let file1 = dirA.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: file1)

        let broker = AutoFolderBroker()
        let fixedNow = Date(timeIntervalSince1970: 1_767_200_000)

        // 5a. Rename pattern applied twice should NOT double-prefix the same file.
        let renameRule = AutoFolderRule(
            name: "Prefix Date",
            watchPath: dirA.path,
            matchExtensions: ["txt"],
            actionKind: .renamePattern,
            renameTemplate: "2026_{name}"
        )
        let firstRun = broker.execute(rule: renameRule, now: fixedNow)
        XCTAssertEqual(firstRun.count, 1)
        let renamedPath = firstRun[0].newPath
        XCTAssertTrue(renamedPath.hasSuffix("2026_note.txt"))

        let secondPlan = broker.plan(rule: renameRule, now: fixedNow)
        XCTAssertTrue(secondPlan.matchedItems.isEmpty)
        XCTAssertEqual(secondPlan.skippedItems.first?.reason, .loopPrevented)

        // 5b. Move to same directory blocked.
        let selfMoveRule = AutoFolderRule(
            name: "Self Move",
            watchPath: dirA.path,
            actionKind: .moveToFolder,
            destinationPath: dirA.path
        )
        let selfPlan = broker.plan(rule: selfMoveRule)
        XCTAssertTrue(selfPlan.matchedItems.isEmpty)
        XCTAssertEqual(selfPlan.skippedItems.first?.reason, .sameSourceAndDestination)

        // 5c. Ping-pong A -> B -> A blocked.
        broker.resetLoopGuard()
        let ruleAB = AutoFolderRule(
            name: "A to B",
            watchPath: dirA.path,
            matchExtensions: ["txt"],
            actionKind: .moveToFolder,
            destinationPath: dirB.path
        )
        let ruleBA = AutoFolderRule(
            name: "B to A",
            watchPath: dirB.path,
            matchExtensions: ["txt"],
            actionKind: .moveToFolder,
            destinationPath: dirA.path
        )
        let moveAB = broker.execute(rule: ruleAB)
        XCTAssertEqual(moveAB.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: moveAB[0].newPath))

        let planBA = broker.plan(rule: ruleBA)
        XCTAssertTrue(planBA.matchedItems.isEmpty)
        XCTAssertEqual(planBA.skippedItems.first?.reason, .loopPrevented)
    }

    // MARK: - 6. Undo Never Overwrites New File at Original Location

    func testUndoNeverOverwritesReplacementFileAtOriginalPath() throws {
        let fm = FileManager.default
        let watchDir = tempRoot.appendingPathComponent("UndoWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("UndoDest", isDirectory: true)
        try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let origFile = watchDir.appendingPathComponent("doc.txt")
        try Data("MOVED_CONTENT".utf8).write(to: origFile)

        let broker = AutoFolderBroker()
        let rule = AutoFolderRule(
            name: "Move Doc",
            watchPath: watchDir.path,
            matchExtensions: ["txt"],
            actionKind: .moveToFolder,
            destinationPath: destDir.path
        )
        let moved = broker.execute(rule: rule)
        let entryID = try XCTUnwrap(moved.first?.id)

        // A brand-new file appears at the original path before undo!
        try Data("NEW_REPLACEMENT".utf8).write(to: origFile)

        // Policy .skipOnConflict: must not overwrite and must keep entry undoable.
        let skipRes = broker.undoEntry(id: entryID, conflictPolicy: .skipOnConflict)
        XCTAssertEqual(skipRes, .skippedConflict(existingPath: origFile.path))
        XCTAssertEqual(try String(contentsOf: origFile, encoding: .utf8), "NEW_REPLACEMENT")

        // Policy .keepBoth: must not overwrite origFile; restores safely beside it.
        let keepRes = broker.undoEntry(id: entryID, conflictPolicy: .keepBoth)
        guard case .restoredWithNewName(let safePath) = keepRes else {
            return XCTFail("Expected restoredWithNewName, got \(keepRes)")
        }
        XCTAssertEqual(try String(contentsOf: origFile, encoding: .utf8), "NEW_REPLACEMENT")
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: safePath), encoding: .utf8), "MOVED_CONTENT")
        XCTAssertTrue(URL(fileURLWithPath: safePath).lastPathComponent.contains("restored"))

        // Second undo on same entry returns .alreadyUndone.
        XCTAssertEqual(broker.undoEntry(id: entryID), .alreadyUndone)
    }

    // MARK: - 7. Symlink Protection Against Protected Folder Bypass

    func testSymlinkCannotBypassProtectedPathGuard() throws {
        let fm = FileManager.default
        let safeDir = tempRoot.appendingPathComponent("SafeArea", isDirectory: true)
        let fakeGit = tempRoot.appendingPathComponent("repo/.git", isDirectory: true)
        try fm.createDirectory(at: safeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeGit, withIntermediateDirectories: true)

        let linkToSystem = safeDir.appendingPathComponent("sys_link")
        let linkToGit = safeDir.appendingPathComponent("git_link")
        try fm.createSymbolicLink(at: linkToSystem, withDestinationURL: URL(fileURLWithPath: "/System"))
        try fm.createSymbolicLink(at: linkToGit, withDestinationURL: fakeGit)

        XCTAssertTrue(AutoFolderBroker.isProtectedPath(linkToSystem.path))
        XCTAssertTrue(AutoFolderBroker.isProtectedPath(linkToSystem.appendingPathComponent("Library").path))
        XCTAssertTrue(AutoFolderBroker.isProtectedPath(linkToGit.path))
        XCTAssertTrue(AutoFolderBroker.isProtectedPath(linkToGit.appendingPathComponent("HEAD").path))

        // Rule using symlink as destinationPath must be blocked.
        let watchDir = tempRoot.appendingPathComponent("SymlinkWatch", isDirectory: true)
        try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)
        let normalFile = watchDir.appendingPathComponent("a.txt")
        try Data("ok".utf8).write(to: normalFile)

        // Also place a symlink inside watchDir pointing to /System/Library.
        let innerLink = watchDir.appendingPathComponent("sneaky.txt")
        try fm.createSymbolicLink(at: innerLink, withDestinationURL: URL(fileURLWithPath: "/System/Library"))

        let broker = AutoFolderBroker()
        let badDestRule = AutoFolderRule(
            name: "Bad Dest",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: linkToGit.path
        )
        let badDestPlan = broker.plan(rule: badDestRule)
        XCTAssertTrue(badDestPlan.matchedItems.isEmpty)
        XCTAssertTrue(badDestPlan.skippedItems.contains { $0.reason == .protectedPath })

        // Valid destination still blocks innerLink symlink while matching normalFile.
        let goodDest = tempRoot.appendingPathComponent("GoodDest", isDirectory: true)
        let goodRule = AutoFolderRule(
            name: "Good Dest",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: goodDest.path
        )
        let goodPlan = broker.plan(rule: goodRule)
        XCTAssertEqual(goodPlan.matchedItems.map(\.sourcePath), [normalFile.path])
        XCTAssertTrue(goodPlan.skippedItems.contains {
            $0.sourcePath == innerLink.path && ($0.reason == .protectedPath || $0.reason == .symlinkBlocked)
        })
    }

    // MARK: - 8. Batch Rename: Swaps, 3-Way Cycles, Case-Only, External Collisions

    func testBatchRenameSwapsCyclesCaseOnlyAndCollisions() throws {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("RenameDir", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let a = dir.appendingPathComponent("a.txt")
        let b = dir.appendingPathComponent("b.txt")
        try Data("CONTENT_A".utf8).write(to: a)
        try Data("CONTENT_B".utf8).write(to: b)

        let broker = AutoFolderBroker()

        // 8a. Swap a.txt <-> b.txt
        let swapRes = broker.applyExplicitBatchRename(items: [
            SafeBatchRenameItem(sourceURL: a, proposedName: "b.txt"),
            SafeBatchRenameItem(sourceURL: b, proposedName: "a.txt")
        ])
        XCTAssertEqual(swapRes.count, 2)
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "CONTENT_B")
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "CONTENT_A")

        // 8b. Case-only rename on APFS (case-insensitive): photo.png -> PHOTO.png without (2)
        let lower = dir.appendingPathComponent("photo.png")
        try Data("IMG".utf8).write(to: lower)
        let caseSpec = BatchRenameSpec(caseMode: .uppercase)
        let caseRes = broker.applyBatchRename(urls: [lower], spec: caseSpec)
        XCTAssertEqual(caseRes.count, 1)
        XCTAssertEqual(URL(fileURLWithPath: caseRes[0].newPath).lastPathComponent, "PHOTO.png")
        let entries = try fm.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(entries.contains("PHOTO.png"))
        XCTAssertFalse(entries.contains("PHOTO (2).png"))

        // 8c. External collision never overwrites existing file
        let existingTarget = dir.appendingPathComponent("final.txt")
        let source = dir.appendingPathComponent("draft.txt")
        try Data("KEEP_EXISTING".utf8).write(to: existingTarget)
        try Data("MOVING_DRAFT".utf8).write(to: source)

        let collRes = broker.applyExplicitBatchRename(items: [
            SafeBatchRenameItem(sourceURL: source, proposedName: "final.txt")
        ])
        XCTAssertEqual(collRes.count, 1)
        XCTAssertEqual(URL(fileURLWithPath: collRes[0].newPath).lastPathComponent, "final (2).txt")
        XCTAssertEqual(try String(contentsOf: existingTarget, encoding: .utf8), "KEEP_EXISTING")
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: collRes[0].newPath), encoding: .utf8), "MOVING_DRAFT")
    }

    // MARK: - 9. Preview == Execution Parity & Per-Item History Undo

    func testPreviewMatchesExecutionAndPerItemUndoWorks() throws {
        let fm = FileManager.default
        let watchDir = tempRoot.appendingPathComponent("ParityWatch", isDirectory: true)
        let destDir = tempRoot.appendingPathComponent("ParityDest", isDirectory: true)
        try fm.createDirectory(at: watchDir, withIntermediateDirectories: true)

        let f1 = watchDir.appendingPathComponent("alpha.pdf")
        let f2 = watchDir.appendingPathComponent("beta.pdf")
        let f3 = watchDir.appendingPathComponent("gamma.txt")
        try Data("1".utf8).write(to: f1)
        try Data("2".utf8).write(to: f2)
        try Data("3".utf8).write(to: f3)

        let broker = AutoFolderBroker()
        let rule = AutoFolderRule(
            name: "PDF Sorter",
            watchPath: watchDir.path,
            actionKind: .moveToFolder,
            destinationPath: destDir.path,
            conditionGroup: AutoFolderConditionGroup(
                matchMode: .all,
                conditions: [AutoFolderCondition(field: .fileExtension, value: "pdf")]
            )
        )

        let plan = broker.plan(rule: rule)
        XCTAssertEqual(plan.matchedItems.count, 2)
        XCTAssertEqual(plan.skippedItems.count, 1)
        XCTAssertEqual(plan.skippedItems[0].reason, .conditionNotMatched)
        XCTAssertTrue(plan.matchedItems.allSatisfy { !$0.matchedReasons.isEmpty })

        let report = broker.executeWithReport(rule: rule)
        let executedPaths = report.executedEntries.map { ($0.originalPath, $0.newPath) }
        let plannedPaths = plan.matchedItems.map { ($0.sourcePath, $0.resolvedDestinationPath ?? "") }
        XCTAssertEqual(executedPaths.map(\.0), plannedPaths.map(\.0))
        XCTAssertEqual(executedPaths.map(\.1), plannedPaths.map(\.1))

        // History contains both executed and skipped records.
        let log = broker.recentExecutionLog()
        XCTAssertEqual(log.filter { $0.outcome == .executed }.count, 2)
        XCTAssertEqual(log.filter { $0.outcome == .skipped(.conditionNotMatched) }.count, 1)

        // Undo only alpha.pdf (per-item undo); beta.pdf stays in destDir.
        let alphaEntry = try XCTUnwrap(report.executedEntries.first { $0.originalPath == f1.path })
        let betaEntry = try XCTUnwrap(report.executedEntries.first { $0.originalPath == f2.path })

        let undoRes = broker.undoEntry(id: alphaEntry.id)
        XCTAssertEqual(undoRes, .restored(to: f1.path))
        XCTAssertTrue(fm.fileExists(atPath: f1.path))
        XCTAssertTrue(fm.fileExists(atPath: betaEntry.newPath))
        XCTAssertFalse(fm.fileExists(atPath: f2.path))
    }
}
