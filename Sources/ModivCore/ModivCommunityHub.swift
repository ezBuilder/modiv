import Foundation

/// GitHub 기반 $0 서버리스 공식 저장소·공지·자동 업데이트·피드백 엔드포인트 상수.
public enum ModivCommunityConfig {
    public static let githubOwner = "ezBuilder"
    public static let githubRepo = "modiv"
    public static let supportEmail = "builder.ez+modiv@gmail.com"

    public static var repoWebURL: URL {
        URL(string: "https://github.com/\(githubOwner)/\(githubRepo)")!
    }

    public static var releasesWebURL: URL {
        URL(string: "https://github.com/\(githubOwner)/\(githubRepo)/releases")!
    }

    public static var sponsorsWebURL: URL {
        URL(string: "https://github.com/sponsors/\(githubOwner)")!
    }

    public static var repoAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)")!
    }

    public static var latestReleaseAPIURL: URL {
        URL(string: "https://api.github.com/repos/\(githubOwner)/\(githubRepo)/releases/latest")!
    }

    /// 26종 플래그십 모듈별 대체 유료 앱 연간 추정 절감액(USD).
    public static let moduleAnnualSavingsUSD: [String: Int] = [
        FlagshipCatalog.clipboardID: 30,
        FlagshipCatalog.statsID: 22,
        FlagshipCatalog.cleanerID: 50,
        FlagshipCatalog.captureID: 61,
        FlagshipCatalog.shelfID: 48,
        FlagshipCatalog.displayID: 22,
        FlagshipCatalog.audioID: 56,
        FlagshipCatalog.powerID: 19,
        FlagshipCatalog.windowID: 10,
        FlagshipCatalog.meetingID: 108,
        FlagshipCatalog.inputID: 8,
        FlagshipCatalog.devportsID: 15,
        FlagshipCatalog.mxMouseID: 30,
        FlagshipCatalog.autoFolderID: 70,
        FlagshipCatalog.expanderID: 40,
        FlagshipCatalog.soulverID: 35,
        FlagshipCatalog.presenterID: 45,
        FlagshipCatalog.wellnessID: 26,
        FlagshipCatalog.timeTrackID: 108,
        FlagshipCatalog.netGuardID: 96,
        FlagshipCatalog.linkRouterID: 22,
        FlagshipCatalog.pdfStudioID: 90,
        FlagshipCatalog.mediaConvID: 56,
        FlagshipCatalog.popActionsID: 24,
        FlagshipCatalog.voiceNoteID: 96,
        FlagshipCatalog.dialogJumpID: 40
    ]

    public static func estimatedAnnualSavingsUSD<C: Collection>(for installedIDs: C) -> Int where C.Element == String {
        Set(installedIDs).reduce(0) { $0 + (moduleAnnualSavingsUSD[$1] ?? 0) }
    }

    public static var announcementsRawURL: URL {
        URL(string: "https://raw.githubusercontent.com/\(githubOwner)/\(githubRepo)/main/catalog/announcements.json")!
    }

    public static var curatedStoreRawURL: URL {
        URL(string: "https://raw.githubusercontent.com/\(githubOwner)/\(githubRepo)/main/catalog/store.json")!
    }

    public static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    public static var currentBuildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1"
    }

    public static var macOSVersionString: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    public static var hardwareArchString: String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #else
        return "Intel (x86_64)"
        #endif
    }
}

// MARK: - 1. Announcements Feed (Remote JSON + Vault Read-State)

public enum ModivAnnouncementSeverity: String, Codable, Sendable, Equatable {
    case info
    case release
    case warning
    case event
}

public struct ModivAnnouncement: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let publishedAt: String
    public let version: String?
    public let severity: ModivAnnouncementSeverity
    public let pinned: Bool
    public let titleKo: String
    public let titleEn: String
    public let bodyKo: String
    public let bodyEn: String
    public let actionLabelKo: String?
    public let actionLabelEn: String?
    public let actionURL: String?
    public let minAppVersion: String?

    public func title(isKo: Bool) -> String { isKo ? titleKo : titleEn }
    public func body(isKo: Bool) -> String { isKo ? bodyKo : bodyEn }
    public func actionLabel(isKo: Bool) -> String? { isKo ? actionLabelKo : actionLabelEn }
    public func title(lang: ResolvedLanguage) -> String { title(isKo: lang == .ko) }
    public func body(lang: ResolvedLanguage) -> String { body(isKo: lang == .ko) }
    public func actionLabel(lang: ResolvedLanguage) -> String? { actionLabel(isKo: lang == .ko) }

    public init(
        id: String,
        publishedAt: String,
        version: String? = nil,
        severity: ModivAnnouncementSeverity = .info,
        pinned: Bool = false,
        titleKo: String,
        titleEn: String,
        bodyKo: String,
        bodyEn: String,
        actionLabelKo: String? = nil,
        actionLabelEn: String? = nil,
        actionURL: String? = nil,
        minAppVersion: String? = nil
    ) {
        self.id = id
        self.publishedAt = publishedAt
        self.version = version
        self.severity = severity
        self.pinned = pinned
        self.titleKo = titleKo
        self.titleEn = titleEn
        self.bodyKo = bodyKo
        self.bodyEn = bodyEn
        self.actionLabelKo = actionLabelKo
        self.actionLabelEn = actionLabelEn
        self.actionURL = actionURL
        self.minAppVersion = minAppVersion
    }
}

/// 공지사항·체인지로그 게시판 순수 페이징 유틸리티 (단위 테스트 가능).
public enum AnnouncementBoardPaginator {
    public static func totalPages(itemCount: Int, pageSize: Int) -> Int {
        guard itemCount > 0, pageSize > 0 else { return 1 }
        return (itemCount + pageSize - 1) / pageSize
    }

    public static func clampedPage(_ page: Int, itemCount: Int, pageSize: Int) -> Int {
        let maxPage = totalPages(itemCount: itemCount, pageSize: pageSize)
        return min(max(1, page), maxPage)
    }

    public static func slice<T>(_ items: [T], page: Int, pageSize: Int) -> [T] {
        guard !items.isEmpty, pageSize > 0 else { return [] }
        let safePage = clampedPage(page, itemCount: items.count, pageSize: pageSize)
        let start = (safePage - 1) * pageSize
        let end = min(items.count, start + pageSize)
        guard start < end else { return [] }
        return Array(items[start..<end])
    }

    public static func itemRange(itemCount: Int, page: Int, pageSize: Int) -> (start: Int, end: Int) {
        guard itemCount > 0, pageSize > 0 else { return (0, 0) }
        let safePage = clampedPage(page, itemCount: itemCount, pageSize: pageSize)
        let start = (safePage - 1) * pageSize + 1
        let end = min(itemCount, safePage * pageSize)
        return (start, end)
    }

    /// 최대 7개 슬롯 안에 현재 페이지 주변과 첫/끝 페이지를 깔끔히 배치한다 (nil은 '...' 생략 기호).
    public static func visiblePageSlots(current: Int, total: Int) -> [Int?] {
        guard total > 1 else { return [1] }
        if total <= 7 {
            return (1...total).map { Optional($0) }
        }
        let cur = min(max(1, current), total)
        var slots: [Int?] = [1]
        let left = max(2, cur - 1)
        let right = min(total - 1, cur + 1)
        if left > 2 { slots.append(nil) }
        for p in left...right { slots.append(p) }
        if right < total - 1 { slots.append(nil) }
        slots.append(total)
        return slots
    }
}

public struct ModivAnnouncementFeed: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let updatedAt: String
    public let items: [ModivAnnouncement]

    public init(schemaVersion: Int = 1, updatedAt: String, items: [ModivAnnouncement]) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.items = items
    }
}

// MARK: - 2. GitHub Releases Auto-Update Model

public struct ModivAppReleaseInfo: Codable, Sendable, Equatable {
    public let version: String
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let publishedAt: String
    public let htmlURL: URL
    public let downloadURL: URL?
    public let assetName: String?
    public let assetSizeBytes: Int64
    public let sha256URL: URL?

    public init(
        version: String,
        tagName: String,
        title: String,
        releaseNotes: String,
        publishedAt: String,
        htmlURL: URL,
        downloadURL: URL?,
        assetName: String?,
        assetSizeBytes: Int64,
        sha256URL: URL? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.assetSizeBytes = assetSizeBytes
        self.sha256URL = sha256URL
    }
}

public enum ModivUpdateCheckState: Sendable, Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(ModivAppReleaseInfo)
    case downloading(progress: Double)
    case downloaded(localFileURL: URL, sha256Verified: Bool)
    case failed(String)
}

// MARK: - 3. Module Feedback & Store Request Router (GitHub Issue Forms)

public enum ModivFeedbackKind: String, CaseIterable, Identifiable, Sendable {
    case bugReport
    case featureRequest
    case newModuleRequest

    public var id: String { rawValue }

    public var templateFile: String {
        switch self {
        case .bugReport: return "bug-report.yml"
        case .featureRequest: return "feature-request.yml"
        case .newModuleRequest: return "module-request.yml"
        }
    }

    public var defaultLabels: String {
        switch self {
        case .bugReport: return "bug,triage"
        case .featureRequest: return "enhancement,triage"
        case .newModuleRequest: return "new-module-request,triage"
        }
    }
}

public enum ModivFeedbackRouter {
    /// 각 피드백 유형(신규 모듈 신청·기능 요청·버그 신고)에 맞춘 구조화 기본 템플릿을 반환한다.
    public static func defaultTemplate(kind: ModivFeedbackKind, lang: ResolvedLanguage = .ko) -> String {
        let bullet = "- "
        let numbered = "1. \n2. \n3. "
        let sections: [(key: String, blank: String)]
        switch kind {
        case .newModuleRequest:
            sections = [("feedback.module.features", numbered), ("feedback.module.keep", bullet), ("feedback.module.pain", bullet)]
        case .featureRequest:
            sections = [("feedback.feature.pain", bullet), ("feedback.feature.want", bullet), ("feedback.feature.result", bullet)]
        case .bugReport:
            sections = [("feedback.bug.expected", bullet), ("feedback.bug.actual", bullet), ("feedback.bug.steps", numbered)]
        }
        return sections.map { "[\(L10n.t($0.key, lang: lang))]\n\($0.blank)" }.joined(separator: "\n\n")
    }

    /// 앱/모듈 메타데이터·기준 앱·구조화 템플릿이 자동 입력된 GitHub Issue Form URL을 생성한다.
    public static func issueURL(
        kind: ModivFeedbackKind,
        moduleID: String? = nil,
        moduleName: String? = nil,
        moduleVersion: String? = nil,
        memoryMB: Double? = nil,
        prefillTitle: String? = nil,
        referenceApp: String? = nil,
        referenceURL: String? = nil,
        bodyText: String? = nil,
        lang: ResolvedLanguage = .ko
    ) -> URL {
        var components = URLComponents(string: "https://github.com/\(ModivCommunityConfig.githubOwner)/\(ModivCommunityConfig.githubRepo)/issues/new")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "template", value: kind.templateFile),
            URLQueryItem(name: "labels", value: kind.defaultLabels)
        ]

        if let title = prefillTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            let prefix: String = {
                switch kind {
                case .bugReport: return "[Bug] "
                case .featureRequest: return "[Feature] "
                case .newModuleRequest: return "[Module Request] "
                }
            }()
            let finalTitle = title.hasPrefix("[") ? title : "\(prefix)\(title)"
            items.append(URLQueryItem(name: "title", value: finalTitle))
        } else if let moduleName, !moduleName.isEmpty {
            let prefix = (kind == .bugReport) ? "[Bug] \(moduleName): " : "[Feature] \(moduleName): "
            items.append(URLQueryItem(name: "title", value: prefix))
        }

        if let moduleID, !moduleID.isEmpty {
            let modText = [moduleName, "(\(moduleID))", moduleVersion.map { "v\($0)" }]
                .compactMap { $0 }
                .joined(separator: " ")
            items.append(URLQueryItem(name: "module", value: modText))
        } else if let moduleName, !moduleName.isEmpty {
            items.append(URLQueryItem(name: "module", value: moduleName))
        }

        let cleanRefApp = referenceApp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanRefURL = referenceURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedBody = (bodyText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? bodyText!.trimmingCharacters(in: .whitespacesAndNewlines)
            : defaultTemplate(kind: kind, lang: lang)

        switch kind {
        case .newModuleRequest:
            if !cleanRefApp.isEmpty {
                items.append(URLQueryItem(name: "target_apps", value: cleanRefApp))
            }
            if !cleanRefURL.isEmpty {
                items.append(URLQueryItem(name: "reference_url", value: cleanRefURL))
            }
            items.append(URLQueryItem(name: "core_features", value: resolvedBody))
        case .featureRequest:
            let combinedRef = [cleanRefApp, cleanRefURL.isEmpty ? nil : "(\(cleanRefURL))"]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !combinedRef.isEmpty {
                items.append(URLQueryItem(name: "reference_app", value: combinedRef))
            }
            items.append(URLQueryItem(name: "proposal", value: resolvedBody))
        case .bugReport:
            items.append(URLQueryItem(name: "description", value: resolvedBody))
        }

        let envLine: String = {
            var parts = [
                "Modiv v\(ModivCommunityConfig.currentAppVersion) (\(ModivCommunityConfig.currentBuildNumber))",
                ModivCommunityConfig.macOSVersionString,
                ModivCommunityConfig.hardwareArchString
            ]
            if let mb = memoryMB, mb > 0 {
                parts.append(String(format: "Module RAM %.1f MB", mb))
            }
            return parts.joined(separator: " · ")
        }()
        items.append(URLQueryItem(name: "environment", value: envLine))

        components.queryItems = items
        return components.url ?? ModivCommunityConfig.repoWebURL
    }

    public static func supportMailURL(subject: String, lang: ResolvedLanguage = .ko) -> URL {
        let env = "Modiv v\(ModivCommunityConfig.currentAppVersion) · \(ModivCommunityConfig.macOSVersionString) · \(ModivCommunityConfig.hardwareArchString)"
        func heading(_ key: String) -> String { "[\(L10n.t(key, lang: lang))]" }
        let body = [
            "\(heading("feedback.mail.env"))\n\(env)",
            "\(heading("feedback.mail.topic")) (\(L10n.t("feedback.mail.topic_options", lang: lang)))\n- ",
            "\(heading("feedback.mail.reference"))\n- \(L10n.t("feedback.mail.app_link", lang: lang)): ",
            "\(heading("feedback.mail.details"))\n- "
        ].joined(separator: "\n\n")
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = ModivCommunityConfig.supportEmail
        c.queryItems = [
            URLQueryItem(name: "subject", value: "[Modiv] \(subject)"),
            URLQueryItem(name: "body", value: body)
        ]
        return c.url ?? URL(string: "mailto:\(ModivCommunityConfig.supportEmail)")!
    }
}

// MARK: - 4. SemVer Comparison & GitHub Releases + Announcements Client

/// Evidence that an asset matched its release checksum. This does not establish publisher identity.
public struct VerifiedUpdateArtifact: Sendable {
    public let localURL: URL
    public let sha256: String
    public let assetName: String
    fileprivate init(localURL: URL, sha256: String, assetName: String) {
        self.localURL = localURL
        self.sha256 = sha256
        self.assetName = assetName
    }
}

/// Reject redirects before URLSession follows them. A checksum still does not authenticate a publisher.
final class UpdateRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["github.com", "api.github.com", "objects.githubusercontent.com",
                "release-assets.githubusercontent.com"].contains(host)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, Self.allows(url) else { completionHandler(nil); return }
        completionHandler(request)
    }
}

public final class ModivCommunityClient: @unchecked Sendable {
    public static let shared = ModivCommunityClient()

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 60
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: cfg)
        }
    }

    /// SemVer 비교 (`lhs > rhs`이면 true). `v1.2.0` 같은 접두사 및 프리릴리스 접미사를 안전 처리한다.
    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let parse: (String) -> [Int] = { raw in
            let cleaned = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
                .split(separator: "-").first.map(String.init) ?? raw
            return cleaned.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parse(candidate)
        let b = parse(current)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    /// DEV-STANDARD 지터 준수: 기기별 고정 0~600초 지터를 계산해 다수 클라이언트 동시 기상 스파이크를 방지한다.
    public static func deterministicCheckJitterSeconds(seed: String) -> TimeInterval {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return TimeInterval(hash % 600)
    }

    #if arch(arm64)
    public static let updateArchitecture = "arm64"
    #else
    public static let updateArchitecture = "x86_64"
    #endif

    private static func validVersion(_ version: String, tag: String) -> Bool {
        tag == "v\(version)" && version.range(of: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#, options: .regularExpression) != nil
    }

    private static func releaseURL(tag: String, filename: String? = nil) -> URL {
        let base = "https://github.com/\(ModivCommunityConfig.githubOwner)/\(ModivCommunityConfig.githubRepo)/releases"
        return URL(string: filename.map { "\(base)/download/\(tag)/\($0)" } ?? "\(base)/tag/\(tag)")!
    }

    /// Accept exactly one asset for the configured repository, platform and version.
    public static func parseGitHubReleaseJSON(_ data: Data) -> ModivAppReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String, tag.hasPrefix("v"),
              let htmlString = obj["html_url"] as? String, let html = URL(string: htmlString) else { return nil }
        let version = String(tag.dropFirst())
        guard validVersion(version, tag: tag), html == releaseURL(tag: tag),
              let assets = obj["assets"] as? [[String: Any]] else { return nil }
        let names = ["Modiv-\(version)-\(updateArchitecture).dmg", "Modiv-\(version)-\(updateArchitecture).zip"]
        let matches = assets.filter { names.contains(($0["name"] as? String) ?? "") }
        guard matches.count == 1, let asset = matches.first, let name = asset["name"] as? String,
              let urlString = asset["browser_download_url"] as? String,
              let url = URL(string: urlString), url == releaseURL(tag: tag, filename: name) else { return nil }
        let checksums = assets.filter { ($0["name"] as? String) == name + ".sha256" }
        var checksumURL: URL?
        if checksums.count == 1, let text = checksums[0]["browser_download_url"] as? String,
           let candidate = URL(string: text), candidate == releaseURL(tag: tag, filename: name + ".sha256") {
            checksumURL = candidate
        }
        return ModivAppReleaseInfo(version: version, tagName: tag,
            title: (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Modiv \(tag)",
            releaseNotes: (obj["body"] as? String) ?? "", publishedAt: (obj["published_at"] as? String) ?? "",
            htmlURL: html, downloadURL: url, assetName: name,
            assetSizeBytes: (asset["size"] as? NSNumber)?.int64Value ?? 0, sha256URL: checksumURL)
    }

    public static func defaultOfflineAnnouncements() -> [ModivAnnouncement] {
        // 1순위: 앱 번들 내장 announcements.json, 2순위: 개발 워크스페이스 catalog/announcements.json
        let candidateURLs: [URL] = [
            Bundle.main.url(forResource: "announcements", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("catalog/announcements.json")
        ].compactMap { $0 }

        for url in candidateURLs {
            if let data = try? Data(contentsOf: url),
               let feed = try? JSONDecoder().decode(ModivAnnouncementFeed.self, from: data),
               !feed.items.isEmpty {
                return feed.items
            }
        }

        return [
            ModivAnnouncement(
                id: "modiv-v1-0-0-release",
                publishedAt: "2026-12-27",
                version: "v1.0.0",
                severity: .release,
                pinned: true,
                titleKo: "Modiv v1.0.0 정식 출시 및 전체 체인지로그",
                titleEn: "Modiv v1.0.0 Official Release & Full Changelog",
                bodyKo: "MX 마우스 프로, 디스플레이 DDC Pro, 창 스냅·코어 엔진 분리 등 26종 네이티브 모듈을 무료 오픈소스로 제공합니다.",
                bodyEn: "26 native flagship studios including MX Mouse Pro, Display DDC Pro, Window Snap, and Core Engine separation are now open source and free.",
                actionLabelKo: "릴리스 페이지 열기",
                actionLabelEn: "Open Release",
                actionURL: ModivCommunityConfig.releasesWebURL.absoluteString
            )
        ]
    }

    public func fetchAnnouncements(from url: URL = ModivCommunityConfig.announcementsRawURL) async -> [ModivAnnouncement] {
        var req = URLRequest(url: url)
        req.setValue("Modiv/\(ModivCommunityConfig.currentAppVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return Self.defaultOfflineAnnouncements()
            }
            let feed = try JSONDecoder().decode(ModivAnnouncementFeed.self, from: data)
            return feed.items.isEmpty ? Self.defaultOfflineAnnouncements() : feed.items
        } catch {
            return Self.defaultOfflineAnnouncements()
        }
    }

    /// GitHub 저장소 API JSON에서 stargazers_count를 파싱한다 (순수 함수).
    public static func parseStarCountJSON(_ data: Data) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let count = obj["stargazers_count"] as? Int,
              count >= 0 else {
            return nil
        }
        return count
    }

    public func fetchGitHubStarCount(from url: URL = ModivCommunityConfig.repoAPIURL) async -> Int? {
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Modiv/\(ModivCommunityConfig.currentAppVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseStarCountJSON(data)
        } catch {
            return nil
        }
    }

    public func checkLatestAppRelease(from url: URL = ModivCommunityConfig.latestReleaseAPIURL) async -> Result<ModivAppReleaseInfo?, Error> {
        guard url == ModivCommunityConfig.latestReleaseAPIURL else {
            return .failure(NSError(domain: "ModivUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Unapproved release feed."]))
        }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Modiv/\(ModivCommunityConfig.currentAppVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await session.data(for: req, delegate: UpdateRedirectPolicy())
            if let http = resp as? HTTPURLResponse, http.statusCode == 404 {
                return .success(nil)
            }
            guard let http = resp as? HTTPURLResponse, let finalURL = http.url,
                  UpdateRedirectPolicy.allows(finalURL), (200...299).contains(http.statusCode) else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                return .failure(NSError(domain: "ModivUpdater", code: code, userInfo: [NSLocalizedDescriptionKey: "GitHub Releases HTTP \(code)"]))
            }
            guard let release = Self.parseGitHubReleaseJSON(data) else {
                return .failure(NSError(domain: "ModivUpdater", code: 422,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid release response or no compatible release asset."]))
            }
            return .success(release)
        } catch {
            return .failure(error)
        }
    }

    /// A checksum provides integrity evidence, not publisher authentication.
    /// Reject ambiguous or malformed entries rather than searching for a digest substring.
    public static func checksum(_ text: String, forFilename filename: String) -> String? {
        guard !filename.isEmpty, filename == URL(fileURLWithPath: filename).lastPathComponent else { return nil }
        var matches: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = String(parts[0])
            let rawName = String(parts[1]).trimmingCharacters(in: .whitespaces)
            let name = rawName.hasPrefix("*") ? String(rawName.dropFirst()) : rawName
            guard name == filename else { continue }
            guard hash.count == 64, hash.unicodeScalars.allSatisfy({
                (48...57).contains($0.value) || (65...70).contains($0.value) || (97...102).contains($0.value)
            }) else { return nil }
            matches.append(hash.lowercased())
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Downloads an asset only when its exact filename has one valid matching checksum.
    public func downloadReleaseAsset(_ release: ModivAppReleaseInfo) async throws -> VerifiedUpdateArtifact {
        guard let downloadURL = release.downloadURL else {
            throw NSError(domain: "ModivUpdater", code: 404, userInfo: [NSLocalizedDescriptionKey: "Downloadable DMG/ZIP asset not attached to release."])
        }
        guard Self.validVersion(release.version, tag: release.tagName),
              let name = release.assetName,
              ["Modiv-\(release.version)-\(Self.updateArchitecture).dmg", "Modiv-\(release.version)-\(Self.updateArchitecture).zip"].contains(name),
              release.htmlURL == Self.releaseURL(tag: release.tagName),
              downloadURL == Self.releaseURL(tag: release.tagName, filename: name) else {
            throw NSError(domain: "ModivUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Blocked non-HTTPS update download URL."])
        }
        var req = URLRequest(url: downloadURL)
        req.setValue("Modiv/\(ModivCommunityConfig.currentAppVersion)", forHTTPHeaderField: "User-Agent")
        let (tmpURL, resp) = try await session.download(for: req, delegate: UpdateRedirectPolicy())
        guard let http = resp as? HTTPURLResponse, let finalURL = http.url,
              UpdateRedirectPolicy.allows(finalURL), (200...299).contains(http.statusCode) else {
            throw NSError(domain: "ModivUpdater", code: 502, userInfo: [NSLocalizedDescriptionKey: "Failed downloading update package."])
        }

        let fm = FileManager.default
        let safeVersion = release.version.replacingOccurrences(of: "[^0-9A-Za-z._-]", with: "_", options: .regularExpression)
        let destDir = fm.temporaryDirectory.appendingPathComponent("ModivUpdate-\(safeVersion)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        // 경로 탈출(../) 방지를 위해 반드시 lastPathComponent만 사용
        let rawName = release.assetName ?? "Modiv-\(safeVersion).dmg"
        let safeFilename = URL(fileURLWithPath: rawName).lastPathComponent
        guard !safeFilename.isEmpty, safeFilename != ".", safeFilename != "..",
              rawName == safeFilename, downloadURL.lastPathComponent == safeFilename else {
            throw NSError(domain: "ModivUpdater", code: 400, userInfo: [NSLocalizedDescriptionKey: "Invalid update asset filename."])
        }
        let destURL = destDir.appendingPathComponent(safeFilename)
        try? fm.removeItem(at: destURL)
        try fm.moveItem(at: tmpURL, to: destURL)

        guard let shaURL = release.sha256URL else {
            try? fm.removeItem(at: destDir)
            throw NSError(domain: "ModivUpdater", code: 422, userInfo: [NSLocalizedDescriptionKey: "Missing SHA-256 checksum."])
        }
        let actualHash: String
        do {
            guard shaURL == Self.releaseURL(tag: release.tagName, filename: safeFilename + ".sha256") else {
                try? fm.removeItem(at: destURL)
                throw NSError(domain: "ModivUpdater", code: 403, userInfo: [NSLocalizedDescriptionKey: "Blocked non-HTTPS SHA-256 checksum URL."])
            }
            // .sha256 에셋이 선언된 경우 조회 실패·불일치 모두 fail-closed 차단
            let (shaData, shaResp) = try await session.data(from: shaURL, delegate: UpdateRedirectPolicy())
            guard let shaHTTP = shaResp as? HTTPURLResponse, let shaFinalURL = shaHTTP.url,
                  UpdateRedirectPolicy.allows(shaFinalURL), (200...299).contains(shaHTTP.statusCode),
                  let shaText = String(data: shaData, encoding: .utf8) else {
                try? fm.removeItem(at: destURL)
                throw NSError(domain: "ModivUpdater", code: 422, userInfo: [NSLocalizedDescriptionKey: "Failed fetching advertised SHA-256 checksum."])
            }
            let fileData = try Data(contentsOf: destURL)
            actualHash = MarketplaceClient.sha256Hex(of: fileData).lowercased()
            guard Self.checksum(shaText, forFilename: safeFilename) == actualHash else {
                throw NSError(domain: "ModivUpdater", code: 422, userInfo: [NSLocalizedDescriptionKey: "Missing, ambiguous, or mismatched SHA-256 checksum for update package."])
            }
        } catch {
            try? fm.removeItem(at: destDir)
            throw error
        }

        return VerifiedUpdateArtifact(localURL: destURL, sha256: actualHash, assetName: safeFilename)
    }
}
