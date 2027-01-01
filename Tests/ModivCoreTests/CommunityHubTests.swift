import Foundation
import XCTest
@testable import ModivCore

final class CommunityHubTests: XCTestCase {
    func testSemVerComparisonHandlesPrefixAndPatchDifferences() {
        XCTAssertTrue(ModivCommunityClient.isNewerVersion("1.1.0", than: "1.0.0"))
        XCTAssertTrue(ModivCommunityClient.isNewerVersion("v2.0.0", than: "1.9.9"))
        XCTAssertTrue(ModivCommunityClient.isNewerVersion("1.0.2", than: "1.0.1"))
        XCTAssertTrue(ModivCommunityClient.isNewerVersion("1.10.0", than: "1.2.9"))
        XCTAssertFalse(ModivCommunityClient.isNewerVersion("1.0.0", than: "1.0.0"))
        XCTAssertFalse(ModivCommunityClient.isNewerVersion("0.9.9", than: "1.0.0"))
        XCTAssertFalse(ModivCommunityClient.isNewerVersion("v1.0.0-beta.1", than: "1.0.0"))
    }

    func testParseGitHubReleaseJSONExtractsDMGAndSHA256() {
        let json = """
        {
          "tag_name": "v1.2.0",
          "name": "Modiv 1.2.0 — Display DDC Pro",
          "body": "True hardware DDC sync, factory reset, and curated store packs.",
          "published_at": "2026-12-27T08:00:00Z",
          "html_url": "https://github.com/ezBuilder/modiv/releases/tag/v1.2.0",
          "assets": [
            {
              "name": "Modiv-1.2.0-arm64.dmg",
              "size": 24117248,
              "browser_download_url": "https://github.com/ezBuilder/modiv/releases/download/v1.2.0/Modiv-1.2.0-arm64.dmg"
            },
            {
              "name": "Modiv-1.2.0-arm64.dmg.sha256",
              "size": 92,
              "browser_download_url": "https://github.com/ezBuilder/modiv/releases/download/v1.2.0/Modiv-1.2.0-arm64.dmg.sha256"
            }
          ]
        }
        """
        let parsed = ModivCommunityClient.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.version, "1.2.0")
        XCTAssertEqual(parsed?.assetName, "Modiv-1.2.0-arm64.dmg")
        XCTAssertEqual(parsed?.assetSizeBytes, 24117248)
        XCTAssertNotNil(parsed?.downloadURL)
        XCTAssertNotNil(parsed?.sha256URL)
    }

    func testReleaseChecksumMatchesSelectedAssetWhenChecksumsAreReordered() throws {
        let arm = "Modiv-1.2.0-arm64.dmg"
        let intel = "Modiv-1.2.0-x86_64.dmg"
        let base = URL(string: "https://example.test/")!
        func parse(_ checksums: [String]) throws -> ModivAppReleaseInfo {
            let assets = ([arm, intel] + checksums).map {
                ["name": $0, "browser_download_url": base.appendingPathComponent($0).absoluteString]
            }
            let json = try JSONSerialization.data(withJSONObject: [
                "tag_name": "v1.2.0", "html_url": base.absoluteString, "assets": assets
            ])
            return try XCTUnwrap(ModivCommunityClient.parseGitHubReleaseJSON(json))
        }
        let release = try parse([intel + ".sha256", "checksums.txt", arm + ".sha256"])
        XCTAssertEqual(release.downloadURL?.lastPathComponent, arm)
        XCTAssertEqual(release.sha256URL?.lastPathComponent, arm + ".sha256")
        XCTAssertNil(try parse([intel + ".sha256"]).sha256URL)
        XCTAssertEqual(try parse(["SHA512-checksums.txt", "SHA256SUMS"]).sha256URL?.lastPathComponent, "SHA256SUMS")
        XCTAssertEqual(try parse([intel + ".sha256", "checksums.txt"]).sha256URL?.lastPathComponent, "checksums.txt")
    }

    func testFeedbackRouterPrefillsModuleMetadataAndIssueTemplate() {
        let bugURL = ModivFeedbackRouter.issueURL(
            kind: .bugReport,
            moduleID: "modiv.display",
            moduleName: "Display DDC Pro",
            moduleVersion: "3.0.0",
            memoryMB: 1.4
        )
        let components = URLComponents(url: bugURL, resolvingAgainstBaseURL: false)
        let params = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(params["template"], "bug-report.yml")
        XCTAssertEqual(params["labels"], "bug,triage")
        XCTAssertTrue((params["module"] ?? "").contains("modiv.display"))
        XCTAssertTrue((params["environment"] ?? "").contains("macOS"))
        XCTAssertTrue((params["environment"] ?? "").contains("1.4 MB"))

        let reqURL = ModivFeedbackRouter.issueURL(
            kind: .newModuleRequest,
            prefillTitle: "Bartender 대체 메뉴바 정리",
            referenceApp: "Bartender",
            referenceURL: "https://www.macbartender.com"
        )
        let reqComps = URLComponents(url: reqURL, resolvingAgainstBaseURL: false)
        let reqParams = Dictionary(uniqueKeysWithValues: (reqComps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(reqParams["template"], "module-request.yml")
        XCTAssertEqual(reqParams["labels"], "new-module-request,triage")
        XCTAssertEqual(reqParams["target_apps"], "Bartender")
        XCTAssertEqual(reqParams["reference_url"], "https://www.macbartender.com")
        XCTAssertTrue((reqParams["core_features"] ?? "").contains("[필수 핵심 기능]"))

        let featURL = ModivFeedbackRouter.issueURL(
            kind: .featureRequest,
            moduleID: "modiv.window",
            moduleName: "Window Studio",
            referenceApp: "Rectangle Pro",
            referenceURL: "https://rectangleapp.com/pro"
        )
        let featComps = URLComponents(url: featURL, resolvingAgainstBaseURL: false)
        let featParams = Dictionary(uniqueKeysWithValues: (featComps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(featParams["template"], "feature-request.yml")
        XCTAssertTrue((featParams["reference_app"] ?? "").contains("Rectangle Pro"))
        XCTAssertTrue((featParams["proposal"] ?? "").contains("[원하는 동작 방식"))

        let mailURL = ModivFeedbackRouter.supportMailURL(subject: "Feedback", lang: .ko)
        let mailComps = URLComponents(url: mailURL, resolvingAgainstBaseURL: false)
        let mailParams = Dictionary(uniqueKeysWithValues: (mailComps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertTrue((mailParams["body"] ?? "").contains("[실행 환경]"))
        XCTAssertTrue((mailParams["body"] ?? "").contains("[기준이 되는 실제 앱"))
    }

    func testAnnouncementsCatalogJSONDecodesCleanlyAndJitterBounded() throws {
        let catalogURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("catalog/announcements.json")
        let data = try Data(contentsOf: catalogURL)
        let feed = try JSONDecoder().decode(ModivAnnouncementFeed.self, from: data)
        XCTAssertEqual(feed.schemaVersion, 1)
        XCTAssertFalse(feed.items.isEmpty)
        XCTAssertFalse(feed.items[0].titleKo.isEmpty)
        XCTAssertFalse(feed.items[0].titleEn.isEmpty)

        let j1 = ModivCommunityClient.deterministicCheckJitterSeconds(seed: "mac-studio-01")
        let j2 = ModivCommunityClient.deterministicCheckJitterSeconds(seed: "mac-studio-01")
        XCTAssertEqual(j1, j2)
        XCTAssertGreaterThanOrEqual(j1, 0)
        XCTAssertLessThan(j1, 600)
    }

    func testParseStarCountAndEstimatedAnnualSavings() {
        let json = Data(#"{"full_name":"ezBuilder/modiv","stargazers_count":1420}"#.utf8)
        XCTAssertEqual(ModivCommunityClient.parseStarCountJSON(json), 1420)
        XCTAssertNil(ModivCommunityClient.parseStarCountJSON(Data("{}".utf8)))

        let totalAll = ModivCommunityConfig.estimatedAnnualSavingsUSD(for: FlagshipCatalog.ids)
        XCTAssertEqual(totalAll, 1227)

        let starter = ModivCommunityConfig.estimatedAnnualSavingsUSD(for: [
            FlagshipCatalog.clipboardID,
            FlagshipCatalog.displayID,
            FlagshipCatalog.mxMouseID,
            FlagshipCatalog.clipboardID
        ])
        XCTAssertEqual(starter, 82)
    }

    func testAnnouncementsCatalogHasMultiPageChangelogAndPaginatorWorks() throws {
        let catalogURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("catalog/announcements.json")
        let data = try Data(contentsOf: catalogURL)
        let feed = try JSONDecoder().decode(ModivAnnouncementFeed.self, from: data)
        XCTAssertGreaterThanOrEqual(feed.items.count, 20)
        XCTAssertEqual(feed.items[0].version, "v1.0.2")
        XCTAssertTrue(feed.items[0].bodyKo.contains("## "))
        XCTAssertGreaterThan(feed.items[0].bodyKo.count, 600)

        let total = AnnouncementBoardPaginator.totalPages(itemCount: feed.items.count, pageSize: 8)
        XCTAssertGreaterThanOrEqual(total, 3)

        let p1 = AnnouncementBoardPaginator.slice(feed.items, page: 1, pageSize: 8)
        let p2 = AnnouncementBoardPaginator.slice(feed.items, page: 2, pageSize: 8)
        let pLast = AnnouncementBoardPaginator.slice(feed.items, page: 99, pageSize: 8)
        XCTAssertEqual(p1.count, 8)
        XCTAssertEqual(p2.count, 8)
        XCTAssertFalse(pLast.isEmpty)
        XCTAssertNotEqual(p1[0].id, p2[0].id)

        let r2 = AnnouncementBoardPaginator.itemRange(itemCount: 24, page: 2, pageSize: 8)
        XCTAssertEqual(r2.start, 9)
        XCTAssertEqual(r2.end, 16)

        let slots = AnnouncementBoardPaginator.visiblePageSlots(current: 10, total: 20)
        XCTAssertEqual(slots.first ?? nil, 1)
        XCTAssertEqual(slots.last ?? nil, 20)
        XCTAssertTrue(slots.contains(nil))
        XCTAssertTrue(slots.contains(10))
    }
}
