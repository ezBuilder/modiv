import Foundation
@testable import ModivBrokers
import ModivCore
import XCTest

final class PopActionsGroupsTests: XCTestCase {

    // MARK: - Legacy Settings JSON Backward Compatibility

    func testLegacySettingsJSONDecodesWithoutActionGroups() throws {
        let legacyJSON = """
        {
          "enabled": true,
          "enabledActions": ["copy", "uppercase", "cleanURL"],
          "excludedBundleIDs": ["com.apple.Terminal"],
          "excludedDomains": ["example.com"],
          "autoHideSeconds": 3.5,
          "replaceInPlaceWhenEditable": false,
          "appOverrides": [],
          "customActions": []
        }
        """
        let decoded = try JSONDecoder().decode(PopActionsSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.enabledActions, [.copy, .uppercase, .cleanURL])
        XCTAssertEqual(decoded.excludedBundleIDs, ["com.apple.Terminal"])
        XCTAssertEqual(decoded.excludedDomains, ["example.com"])
        XCTAssertEqual(decoded.autoHideSeconds, 3.5)
        XCTAssertFalse(decoded.replaceInPlaceWhenEditable)
        XCTAssertTrue(decoded.actionGroups.isEmpty)
    }

    // MARK: - Group Round-Trip Persistence & Broker Import/Export

    func testActionGroupsRoundTripEncodeDecodeAndBrokerPersistence() throws {
        let custom = PopCustomAction(
            name: "Wikipedia",
            urlTemplate: "https://en.wikipedia.org/wiki/Special:Search?search={text}"
        )
        let groupID = UUID()
        let group = PopActionGroup(
            id: groupID,
            name: "Text Cleanup",
            iconSymbol: "folder.fill",
            actions: [.uppercase, .lowercase, .stripFormatting],
            customActionIDs: [custom.id]
        )

        var original = PopActionsSettings(
            enabled: true,
            enabledActions: [.copy, .uppercase, .lowercase, .stripFormatting, .wordCount],
            customActions: [custom],
            actionGroups: [group]
        )
        original.addActionGroup(name: "Empty Folder")

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(PopActionsSettings.self, from: data)
        XCTAssertEqual(decoded.actionGroups, original.actionGroups)
        XCTAssertEqual(decoded.actionGroups.count, 2)
        XCTAssertEqual(decoded.actionGroups.first?.id, groupID)
        XCTAssertEqual(decoded.actionGroups.first?.actions, [.uppercase, .lowercase, .stripFormatting])
        XCTAssertEqual(decoded.actionGroups.first?.customActionIDs, [custom.id])

        // Broker import/export persistence
        let broker = PopActionsBroker()
        var persistedJSON: String?
        broker.onPersistSettings = { json in persistedJSON = json }
        broker.updateSettings { st in
            st = original
        }
        XCTAssertNotNil(persistedJSON)

        let restoredBroker = PopActionsBroker()
        if let json = persistedJSON {
            restoredBroker.importSettingsJSON(json)
        }
        XCTAssertEqual(restoredBroker.currentSettings().actionGroups, original.actionGroups)
        XCTAssertEqual(restoredBroker.execute(command: "popactions.status", arguments: [:])["action_groups_count"] as? Int, 2)
    }

    // MARK: - Group CRUD & Exclusive Membership

    func testActionGroupCRUDMutationsAndExclusiveMembership() {
        var settings = PopActionsSettings(
            enabledActions: [.copy, .uppercase, .lowercase, .titleCase]
        )
        let custom = PopCustomAction(
            name: "Dict",
            urlTemplate: "dict://{text}"
        )
        settings.customActions = [custom]

        // Reject blank name
        XCTAssertNil(settings.addActionGroup(name: "   "))
        XCTAssertTrue(settings.actionGroups.isEmpty)

        // Create two groups
        let g1 = settings.addActionGroup(name: "Case")
        let g2 = settings.addActionGroup(name: "Tools")
        XCTAssertNotNil(g1)
        XCTAssertNotNil(g2)
        guard let group1 = g1, let group2 = g2 else { return }

        // Rename
        XCTAssertFalse(settings.renameActionGroup(id: group1.id, to: "  "))
        XCTAssertTrue(settings.renameActionGroup(id: group1.id, to: "  Text Case  "))
        XCTAssertEqual(settings.actionGroups.first(where: { $0.id == group1.id })?.name, "Text Case")

        // Add built-in and custom actions
        settings.addAction(.uppercase, toGroup: group1.id)
        settings.addAction(.lowercase, toGroup: group1.id)
        settings.addCustomAction(custom.id, toGroup: group1.id)
        XCTAssertEqual(settings.actionGroups[0].actions, [.uppercase, .lowercase])
        XCTAssertEqual(settings.actionGroups[0].customActionIDs, [custom.id])

        // Moving an action to another group removes it from the previous group (no duplicate ownership)
        settings.addAction(.lowercase, toGroup: group2.id)
        XCTAssertEqual(settings.actionGroups[0].actions, [.uppercase])
        XCTAssertEqual(settings.actionGroups[1].actions, [.lowercase])

        // Remove single action from group
        settings.removeAction(.uppercase, fromGroup: group1.id)
        XCTAssertTrue(settings.actionGroups[0].actions.isEmpty)
        settings.removeCustomAction(custom.id, fromGroup: group1.id)
        XCTAssertTrue(settings.actionGroups[0].customActionIDs.isEmpty)

        // Deleting a group preserves underlying enabledActions and customActions
        settings.removeActionGroup(id: group2.id)
        XCTAssertEqual(settings.actionGroups.count, 1)
        XCTAssertTrue(settings.enabledActions.contains(.lowercase))
        XCTAssertEqual(settings.customActions.count, 1)
    }

    // MARK: - Popup Bar Entries & Single-Level Grouping

    func testAvailableBarEntriesGroupingAndOverflowPartitioning() {
        let custom = PopCustomAction(
            name: "SearchDocs",
            urlTemplate: "https://example.com/docs?q={text}"
        )
        let staleCustomID = UUID()
        let enabled: [PopActionKind] = [.copy, .uppercase, .lowercase, .titleCase, .cleanURL]

        // No groups -> identical flat order as availableBarItems
        let flat = PopTextTransformEngine.availableBarItems(
            for: "https://modiv.app?utm_source=x",
            enabledActions: enabled,
            customActions: [custom]
        )
        let ungroupedEntries = PopTextTransformEngine.availableBarEntries(
            for: "https://modiv.app?utm_source=x",
            enabledActions: enabled,
            customActions: [custom],
            actionGroups: []
        )
        XCTAssertEqual(ungroupedEntries, flat.map { .action($0) })

        // With groups: grouped actions move inside .group, stale custom IDs ignored, empty groups omitted
        let caseGroup = PopActionGroup(name: "Case", actions: [.uppercase, .lowercase], customActionIDs: [staleCustomID])
        let emptyGroup = PopActionGroup(name: "Empty", actions: [.smartCalc])
        let urlGroup = PopActionGroup(name: "Links", actions: [.cleanURL], customActionIDs: [custom.id])

        let entries = PopTextTransformEngine.availableBarEntries(
            for: "https://modiv.app?utm_source=x",
            enabledActions: enabled,
            customActions: [custom],
            actionGroups: [caseGroup, emptyGroup, urlGroup]
        )

        // Ungrouped: copy, titleCase. Groups: Case (uppercase, lowercase), Links (cleanURL, custom)
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries[0], .action(.builtIn(.copy)))
        XCTAssertEqual(entries[1], .action(.builtIn(.titleCase)))
        if case .group(let g, let members) = entries[2] {
            XCTAssertEqual(g.name, "Case")
            XCTAssertEqual(members, [.builtIn(.uppercase), .builtIn(.lowercase)])
        } else {
            XCTFail("Expected Case group at index 2")
        }
        if case .group(let g, let members) = entries[3] {
            XCTAssertEqual(g.name, "Links")
            XCTAssertEqual(members, [.builtIn(.cleanURL), .custom(custom)])
        } else {
            XCTFail("Expected Links group at index 3")
        }

        // Plain text context: cleanURL is filtered out, Links keeps only custom
        let plainEntries = PopTextTransformEngine.availableBarEntries(
            for: "hello world",
            enabledActions: enabled,
            customActions: [custom],
            actionGroups: [caseGroup, emptyGroup, urlGroup]
        )
        if case .group(_, let members) = plainEntries.last {
            XCTAssertEqual(members, [.custom(custom)])
        } else {
            XCTFail("Expected Links group at end for plain text")
        }

        // Partitioning with small slot count puts extra entries into overflow
        let partitioned = PopActionLayout.partitionEntries(entries: entries, maxVisibleSlots: 3)
        XCTAssertTrue(partitioned.hasOverflow)
        XCTAssertEqual(partitioned.primary.count, 2)
        XCTAssertEqual(partitioned.overflow.count, 2)
    }

    // MARK: - 10-Language Localization Parity

    func testPopActionsGroupsLocalizationAll10LanguagesMatchKeysAndPlaceholders() {
        let enKeys = Set(L10nPopActionsGroupsTables.enTable.keys)
        XCTAssertFalse(enKeys.isEmpty)

        for lang in ResolvedLanguage.allCases {
            let table = L10nPopActionsGroupsTables.table(for: lang)
            XCTAssertEqual(Set(table.keys), enKeys, "Key mismatch for \(lang.rawValue)")
            for key in enKeys {
                XCTAssertTrue(key.hasPrefix("popactions.groups."), "Unexpected key prefix: \(key)")
                let value = L10n.t(key, lang: lang)
                XCTAssertNotEqual(value, key, "Missing \(lang.rawValue) value for \(key)")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty \(lang.rawValue) value for \(key)")
            }
            XCTAssertTrue(table["popactions.groups.member_count_fmt"]?.contains("%d") == true, "Missing %d in \(lang.rawValue)")
        }
    }
}
