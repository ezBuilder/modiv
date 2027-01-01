import Foundation
import XCTest
@testable import ModivBrokers
@testable import ModivCore

final class DialogJumpSubfolderRound87Tests: XCTestCase {
    // MARK: - 1. Default Off & Backward-Compatible JSON

    func testSubfolderMenusDefaultOffAndLegacyJSONCompatibility() throws {
        let defaultSettings = DialogJumpSettings()
        XCTAssertFalse(defaultSettings.subfolderMenusEnabled, "Subfolder menus must be disabled by default")

        let legacyJSON = """
        {
          "autoAttachEnabled": false,
          "favorites": [],
          "recentPaths": []
        }
        """
        let broker = DialogJumpBroker()
        broker.importSettingsJSON(legacyJSON)
        XCTAssertFalse(broker.currentSettings().subfolderMenusEnabled)

        broker.updateSettings { $0.subfolderMenusEnabled = true }
        let exported = broker.exportSettingsJSON()

        let restored = DialogJumpBroker()
        restored.importSettingsJSON(exported)
        XCTAssertTrue(restored.currentSettings().subfolderMenusEnabled)

        let status = restored.execute(command: "dialogjump.status", arguments: [:])
        XCTAssertEqual(status["subfolder_menus"] as? Bool, true)
    }

    // MARK: - 2. Depth & Item Count Limits

    func testDepthLimitStopsRecursionAtMaxDepth() {
        let fs: [String: [DialogSubfolderDirectoryEntry]] = [
            "/root": [DialogSubfolderDirectoryEntry(name: "d1", path: "/root/d1")],
            "/root/d1": [DialogSubfolderDirectoryEntry(name: "d2", path: "/root/d1/d2")],
            "/root/d1/d2": [DialogSubfolderDirectoryEntry(name: "d3", path: "/root/d1/d2/d3")],
            "/root/d1/d2/d3": [DialogSubfolderDirectoryEntry(name: "d4", path: "/root/d1/d2/d3/d4")]
        ]
        let limits = DialogSubfolderLimits(maxDepth: 2, maxItemsPerFolder: 10, maxTotalNodes: 50)
        let tree = DialogSubfolderTreeBuilder.buildTree(
            rootPath: "/root",
            limits: limits,
            canonicalResolver: { $0 },
            reader: { path in
                if let entries = fs[path] { return .entries(entries) }
                return .entries([])
            }
        )

        XCTAssertEqual(tree.status, .loaded)
        XCTAssertEqual(tree.children.count, 1)
        let d1 = tree.children[0]
        XCTAssertEqual(d1.name, "d1")
        XCTAssertEqual(d1.status, .loaded)
        XCTAssertEqual(d1.children.count, 1)
        let d2 = d1.children[0]
        XCTAssertEqual(d2.name, "d2")
        XCTAssertEqual(d2.status, .depthLimitReached)
        XCTAssertTrue(d2.children.isEmpty)
    }

    func testPerFolderItemLimitSetsTruncatedCountAndSortsDeterministically() {
        let entries = (1...12).reversed().map { idx in
            DialogSubfolderDirectoryEntry(name: "Folder \(idx)", path: "/root/Folder \(idx)")
        }
        let limits = DialogSubfolderLimits(maxDepth: 2, maxItemsPerFolder: 5, maxTotalNodes: 50)
        let tree = DialogSubfolderTreeBuilder.buildTree(
            rootPath: "/root",
            limits: limits,
            canonicalResolver: { $0 },
            reader: { path in
                path == "/root" ? .entries(entries) : .entries([])
            }
        )

        XCTAssertEqual(tree.children.count, 5)
        XCTAssertEqual(tree.truncatedCount, 7)
        XCTAssertEqual(tree.children.map(\.name), ["Folder 1", "Folder 2", "Folder 3", "Folder 4", "Folder 5"])
    }

    func testLimitsClampOutOfRangeValues() {
        let low = DialogSubfolderLimits(maxDepth: 0, maxItemsPerFolder: 1, maxTotalNodes: 1)
        XCTAssertEqual(low.maxDepth, DialogSubfolderLimits.maxDepthRange.lowerBound)
        XCTAssertEqual(low.maxItemsPerFolder, DialogSubfolderLimits.maxItemsRange.lowerBound)
        XCTAssertEqual(low.maxTotalNodes, DialogSubfolderLimits.maxTotalNodesRange.lowerBound)

        let high = DialogSubfolderLimits(maxDepth: 99, maxItemsPerFolder: 999, maxTotalNodes: 9999)
        XCTAssertEqual(high.maxDepth, DialogSubfolderLimits.maxDepthRange.upperBound)
        XCTAssertEqual(high.maxItemsPerFolder, DialogSubfolderLimits.maxItemsRange.upperBound)
        XCTAssertEqual(high.maxTotalNodes, DialogSubfolderLimits.maxTotalNodesRange.upperBound)
    }

    func testHiddenFoldersAreSkippedAndTotalNodeBudgetEnforced() {
        let fs: [String: [DialogSubfolderDirectoryEntry]] = [
            "/root": [
                DialogSubfolderDirectoryEntry(name: ".git", path: "/root/.git"),
                DialogSubfolderDirectoryEntry(name: "Alpha", path: "/root/Alpha"),
                DialogSubfolderDirectoryEntry(name: "Beta", path: "/root/Beta")
            ],
            "/root/Alpha": (1...15).map { i in
                DialogSubfolderDirectoryEntry(name: "A\(i)", path: "/root/Alpha/A\(i)")
            },
            "/root/Beta": (1...15).map { i in
                DialogSubfolderDirectoryEntry(name: "B\(i)", path: "/root/Beta/B\(i)")
            }
        ]
        let limits = DialogSubfolderLimits(maxDepth: 3, maxItemsPerFolder: 30, maxTotalNodes: 20)
        let tree = DialogSubfolderTreeBuilder.buildTree(
            rootPath: "/root",
            limits: limits,
            canonicalResolver: { $0 },
            reader: { fs[$0].map { .entries($0) } ?? .entries([]) }
        )

        XCTAssertFalse(tree.children.contains(where: { $0.name == ".git" }))
        let total = countNodes(tree) - 1
        XCTAssertLessThanOrEqual(total, 20)
    }

    // MARK: - 3. Permission Denied & Symlink Cycles

    func testPermissionDeniedAndMissingDirectoriesHandledGracefully() {
        let tree = DialogSubfolderTreeBuilder.buildTree(
            rootPath: "/root",
            limits: .standard,
            canonicalResolver: { $0 },
            reader: { path in
                switch path {
                case "/root":
                    return .entries([
                        DialogSubfolderDirectoryEntry(name: "Locked", path: "/root/Locked"),
                        DialogSubfolderDirectoryEntry(name: "Gone", path: "/root/Gone")
                    ])
                case "/root/Locked":
                    return .permissionDenied
                case "/root/Gone":
                    return .missing
                default:
                    return .entries([])
                }
            }
        )

        XCTAssertEqual(tree.status, .loaded)
        let gone = tree.children.first(where: { $0.name == "Gone" })
        let locked = tree.children.first(where: { $0.name == "Locked" })
        XCTAssertEqual(gone?.status, .missing)
        XCTAssertEqual(locked?.status, .permissionDenied)
    }

    func testSymlinkSelfCycleAndMutualCycleAreStopped() {
        let tree = DialogSubfolderTreeBuilder.buildTree(
            rootPath: "/root",
            limits: DialogSubfolderLimits(maxDepth: 4, maxItemsPerFolder: 10, maxTotalNodes: 50),
            canonicalResolver: { path in
                if path == "/root/self" { return "/root" }
                if path == "/root/a/back_to_root" { return "/root" }
                if path == "/root/a/back_to_a" { return "/root/a" }
                return path
            },
            reader: { path in
                switch path {
                case "/root":
                    return .entries([
                        DialogSubfolderDirectoryEntry(name: "self", path: "/root/self", isSymlink: true, canonicalPath: "/root"),
                        DialogSubfolderDirectoryEntry(name: "a", path: "/root/a", isSymlink: false, canonicalPath: "/root/a")
                    ])
                case "/root/a":
                    return .entries([
                        DialogSubfolderDirectoryEntry(name: "back_to_root", path: "/root/a/back_to_root", isSymlink: true, canonicalPath: "/root"),
                        DialogSubfolderDirectoryEntry(name: "back_to_a", path: "/root/a/back_to_a", isSymlink: true, canonicalPath: "/root/a")
                    ])
                default:
                    return .entries([])
                }
            }
        )

        let selfNode = tree.children.first(where: { $0.name == "self" })
        XCTAssertEqual(selfNode?.status, .symlinkCycle)

        let aNode = tree.children.first(where: { $0.name == "a" })
        XCTAssertEqual(aNode?.children.first(where: { $0.name == "back_to_root" })?.status, .symlinkCycle)
        XCTAssertEqual(aNode?.children.first(where: { $0.name == "back_to_a" })?.status, .symlinkCycle)
    }

    // MARK: - 4. Off-Main-Thread Loading & Cache

    func testBrokerLoadsSubfoldersOffMainThreadAndCachesResult() {
        let broker = DialogJumpBroker()
        var readCount = 0
        let lock = NSLock()

        broker.subfolderCanonicalResolver = { $0 }
        broker.subfolderReader = { path in
            XCTAssertFalse(Thread.isMainThread, "Directory enumeration must execute off the main thread")
            lock.withLock { readCount += 1 }
            if path == "/projects" {
                return .entries([
                    DialogSubfolderDirectoryEntry(name: "Modiv", path: "/projects/Modiv")
                ])
            }
            return .entries([])
        }

        let exp = expectation(description: "off-main subfolder load")
        broker.loadSubfolderTreeAsync(for: "/projects") { node in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(node.children.map(\.name), ["Modiv"])
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        let cached = broker.cachedSubfolderTree(for: "/projects")
        XCTAssertEqual(cached?.children.map(\.name), ["Modiv"])
        let readsAfterFirst = lock.withLock { readCount }

        let exp2 = expectation(description: "cached subfolder load")
        broker.loadSubfolderTreeAsync(for: "/projects") { node in
            XCTAssertEqual(node.children.map(\.name), ["Modiv"])
            exp2.fulfill()
        }
        wait(for: [exp2], timeout: 2.0)
        XCTAssertEqual(lock.withLock { readCount }, readsAfterFirst, "Cache hit should avoid extra disk reads")

        broker.clearSubfolderCache()
        XCTAssertNil(broker.cachedSubfolderTree(for: "/projects"))
    }

    // MARK: - 5. Localization Coverage (All 10 Languages)

    func testAllTenLanguagesIncludeSubfolderMenuKeysWithoutEmoji() {
        let requiredKeys = [
            "dialogjump.toggle.subfolder_menus_title",
            "dialogjump.toggle.subfolder_menus_sub",
            "dialogjump.subfolder.menu_label",
            "dialogjump.subfolder.jump_here",
            "dialogjump.subfolder.loading",
            "dialogjump.subfolder.empty",
            "dialogjump.subfolder.permission_denied",
            "dialogjump.subfolder.symlink_cycle",
            "dialogjump.subfolder.truncated_fmt",
            "dialogjump.subfolder.depth_limit"
        ]
        let languages: [ResolvedLanguage] = [.ko, .en, .ja, .zhHans, .zhHant, .es, .de, .fr, .ptBR, .it]

        for lang in languages {
            let table = L10nDialogJumpTables.table(for: lang)
            for key in requiredKeys {
                let value = table[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing key \(key) for \(lang)")
                for scalar in value.unicodeScalars {
                    let v = scalar.value
                    XCTAssertFalse((0x1F300...0x1FAFF).contains(v) || (0x2600...0x27BF).contains(v), "Emoji forbidden in \(key) for \(lang)")
                }
            }
        }
    }

    private func countNodes(_ node: DialogSubfolderNode) -> Int {
        1 + node.children.reduce(0) { $0 + countNodes($1) }
    }
}
