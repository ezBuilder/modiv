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

    func testUpdateReleaseSelectionRejectsWrongRepositoryVersionAndArchitecture() throws {
        let architecture = ModivCommunityClient.updateArchitecture
        let name = "Modiv-1.2.3-\(architecture).dmg"
        let base = "https://github.com/ezBuilder/modiv/releases"
        func fixture(html: String, tag: String, asset: String, url: String) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": html,
                "assets": [["name": asset, "browser_download_url": url, "size": 42]]])
        }
        let correct = try fixture(html: "\(base)/tag/v1.2.3", tag: "v1.2.3", asset: name,
                                  url: "\(base)/download/v1.2.3/\(name)")
        XCTAssertNotNil(ModivCommunityClient.parseGitHubReleaseJSON(correct))
        let wrongRepository = try fixture(html: "https://github.com/another-owner/modiv/releases/tag/v1.2.3", tag: "v1.2.3", asset: name,
                                    url: "\(base)/download/v1.2.3/\(name)")
        XCTAssertNil(ModivCommunityClient.parseGitHubReleaseJSON(wrongRepository))
        let wrongAssetRepository = try fixture(html: "\(base)/tag/v1.2.3", tag: "v1.2.3", asset: name,
                                    url: "https://github.com/another-owner/modiv/releases/download/v1.2.3/\(name)")
        XCTAssertNil(ModivCommunityClient.parseGitHubReleaseJSON(wrongAssetRepository))
        let wrongTag = try fixture(html: "\(base)/tag/v1.2.3", tag: "v1.2.3-beta", asset: name,
                                    url: "\(base)/download/v1.2.3/\(name)")
        XCTAssertNil(ModivCommunityClient.parseGitHubReleaseJSON(wrongTag))
        let wrongVersion = try fixture(html: "\(base)/tag/v1.2.3", tag: "v1.2.3", asset: "Modiv-9.0.0-\(architecture).dmg",
                                       url: "\(base)/download/v1.2.3/Modiv-9.0.0-\(architecture).dmg")
        XCTAssertNil(ModivCommunityClient.parseGitHubReleaseJSON(wrongVersion))
        let wrongPlatform = try fixture(html: "\(base)/tag/v1.2.3", tag: "v1.2.3", asset: "Modiv-1.2.3-windows.zip",
                                        url: "\(base)/download/v1.2.3/Modiv-1.2.3-windows.zip")
        XCTAssertNil(ModivCommunityClient.parseGitHubReleaseJSON(wrongPlatform))
    }

    func testUpdateRedirectPolicyRejectsUnapprovedDestinations() {
        XCTAssertTrue(UpdateRedirectPolicy.allows(URL(string: "https://release-assets.githubusercontent.com/download")!))
        XCTAssertFalse(UpdateRedirectPolicy.allows(URL(string: "http://github.com/file")!))
        XCTAssertFalse(UpdateRedirectPolicy.allows(URL(string: "https://github.com.attacker.example/file")!))
        XCTAssertFalse(UpdateRedirectPolicy.allows(URL(string: "https://github.com:444/file")!))
        XCTAssertFalse(UpdateRedirectPolicy.allows(URL(string: "https://user@github.com/file")!))
    }

    func testReleaseFeedUsesConfiguredUpstreamRepository() {
        XCTAssertEqual(ModivCommunityConfig.githubOwner, "ezBuilder")
        XCTAssertEqual(ModivCommunityConfig.latestReleaseAPIURL.absoluteString,
                       "https://api.github.com/repos/ezBuilder/modiv/releases/latest")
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
