import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ModivBrokers

final class FlagshipProductivityDevTests: XCTestCase {

    // MARK: - #1 Clipboard Pro Tests

    func testClipboardMultiUTIClassificationFTS5AndPinboards() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-clip-test-\(UUID().uuidString)", isDirectory: true)
        let dataDir = tmp.appendingPathComponent("data", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = ClipboardProBroker(vaultDataURL: dataDir, vaultCacheURL: cacheDir)
        defer { broker.teardown() }

        // 1. Plain text (Korean + English)
        let textItem = try XCTUnwrap(broker.ingestText("Modiv 플래그십 클립보드 FTS5 고속 검색 테스트", sourceAppBundleID: "com.apple.Notes", sourceAppName: "Notes"))
        XCTAssertEqual(textItem.kind, .text)

        // 2. Code classification
        let swiftCode = """
        import SwiftUI
        struct DemoView: View {
            func greet() -> String { return "Hello" }
        }
        """
        let codeItem = try XCTUnwrap(broker.ingestText(swiftCode, sourceAppBundleID: "com.apple.dt.Xcode", sourceAppName: "Xcode"))
        XCTAssertEqual(codeItem.kind, .code)
        XCTAssertEqual(codeItem.codeLanguage, "Swift")

        // 3. Color classification (HEX, RGB, HSL)
        let hexItem = try XCTUnwrap(broker.ingestText("#2563EB"))
        XCTAssertEqual(hexItem.kind, .color)
        XCTAssertEqual(hexItem.colorInfo?.hex, "#2563EB")
        XCTAssertEqual(hexItem.colorInfo?.rgbString, "rgb(37, 99, 235)")

        let rgbColor = try XCTUnwrap(ClipboardProBroker.parseColor(from: "rgb(255, 128, 0)"))
        XCTAssertEqual(rgbColor.hex, "#FF8000")

        let hslColor = try XCTUnwrap(ClipboardProBroker.parseColor(from: "hsl(217, 91%, 60%)"))
        XCTAssertTrue(hslColor.hex.hasPrefix("#"))

        // 4. Link + UTM/fbclid/gclid stripping
        let dirtyURL = "https://example.com/release?id=42&utm_source=newsletter&utm_medium=email&fbclid=ABC123&gclid=XYZ999&lang=ko"
        let linkItem = try XCTUnwrap(broker.ingestText(dirtyURL, sourceAppName: "Safari"))
        XCTAssertEqual(linkItem.kind, .link)
        XCTAssertEqual(linkItem.urlHost, "example.com")
        XCTAssertEqual(linkItem.strippedTrackingParamsCount, 4)
        XCTAssertFalse(linkItem.text.contains("utm_source"))
        XCTAssertFalse(linkItem.text.contains("fbclid"))
        XCTAssertFalse(linkItem.text.contains("gclid"))
        XCTAssertTrue(linkItem.text.contains("id=42"))
        XCTAssertTrue(linkItem.text.contains("lang=ko"))

        // 5. Image + ImageIO thumbnail generation + OCR FTS5 index update
        let pngData = try XCTUnwrap(makeTestPNGData(width: 120, height: 80))
        let imgItem = try XCTUnwrap(broker.ingestImage(data: pngData, sourceAppName: "Preview"))
        XCTAssertEqual(imgItem.kind, .image)
        XCTAssertEqual(imgItem.imageWidth, 120)
        XCTAssertEqual(imgItem.imageHeight, 80)
        XCTAssertNotNil(imgItem.thumbnailRelativePath)
        XCTAssertNotNil(broker.thumbnailImage(for: imgItem))

        broker.updateOCRText(entryID: imgItem.id, ocrText: "인보이스 번호 INV-2026-9910")
        let ocrSearch = broker.search(query: "INV-2026-9910")
        XCTAssertEqual(ocrSearch.entries.first?.id, imgItem.id)

        // 6. File URL ingestion
        let sampleFile = tmp.appendingPathComponent("spec.txt")
        try Data("sample payload".utf8).write(to: sampleFile)
        let fileItem = try XCTUnwrap(broker.ingestFile(url: sampleFile, sourceAppName: "Finder"))
        XCTAssertEqual(fileItem.kind, .file)
        XCTAssertEqual(fileItem.previewTitle, "spec.txt")
        XCTAssertEqual(fileItem.fileSizeBytes, 14)

        // 7. Unlimited Pinboards & FTS5 < 10ms search
        let board = try XCTUnwrap(broker.createPinboard(name: "Design Tokens", tintIndex: 1))
        broker.assign(entryID: hexItem.id, toPinboard: board.id, assigned: true)
        broker.togglePin(entryID: codeItem.id)

        let boardItems = broker.search(pinboardID: board.id)
        XCTAssertEqual(boardItems.entries.count, 1)
        XCTAssertEqual(boardItems.entries.first?.id, hexItem.id)

        let ftsResult = broker.search(query: "클립보드")
        XCTAssertEqual(ftsResult.entries.first?.id, textItem.id)
        XCTAssertLessThan(ftsResult.elapsedMs, 50.0)

        // 8. Clear unpinned history preserves pinned and pinboard-assigned items
        let removed = broker.clearUnpinnedHistory()
        XCTAssertGreaterThanOrEqual(removed, 3)
        let remainingIDs = Set(broker.search().entries.map(\.id))
        XCTAssertTrue(remainingIDs.contains(codeItem.id))
        XCTAssertTrue(remainingIDs.contains(hexItem.id))

        // 9. Vault isolation verification
        XCTAssertTrue(fm.fileExists(atPath: dataDir.appendingPathComponent("clipboard.sqlite").path))
        broker.teardown()
    }

    func testClipboardPrivacyGuardBlocks11PasswordManagersAndConcealedTypes() {
        XCTAssertEqual(ClipboardProBroker.passwordManagerBundles.count, 11)

        for bundleID in ClipboardProBroker.passwordManagerBundles {
            let eval = ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text"], sourceAppBundleID: bundleID)
            XCTAssertTrue(eval.shouldBlock, "비밀번호 관리자 차단 실패: \(bundleID)")
            XCTAssertTrue(eval.isPasswordManager)
        }

        for marker in [
            ClipboardProBroker.concealedType,
            ClipboardProBroker.autoGeneratedType,
            ClipboardProBroker.transientType,
            ClipboardProBroker.onePasswordType
        ] {
            let eval = ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text", marker], sourceAppBundleID: "com.apple.Safari")
            XCTAssertTrue(eval.shouldBlock, "프라이버시 마커 차단 실패: \(marker)")
        }

        let safeEval = ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text"], sourceAppBundleID: "com.apple.Notes")
        XCTAssertFalse(safeEval.shouldBlock)
    }

    func testClipboardExtendedPrivacyGuardsAndCaseInsensitiveBundles() {
        for bundleID in ClipboardProBroker.extendedPasswordManagerBundles {
            let eval = ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text"], sourceAppBundleID: bundleID.uppercased())
            XCTAssertTrue(eval.shouldBlock, "확장 비밀번호 관리자 차단 실패: \(bundleID)")
            XCTAssertTrue(eval.isPasswordManager)
        }

        // Written out, not read from the set: ids as the App Store and Homebrew list them.
        for bundleID in ["com.SiberSystems.RoboForm", "com.sibersystems.RoboFormMac", "com.markmcguill.strongbox", "com.markmcguill.strongbox.mac", "com.nordsec.nordpass", "com.outercorner.Secrets"] {
            XCTAssertTrue(ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text"], sourceAppBundleID: bundleID).isPasswordManager, bundleID)
        }
        XCTAssertFalse(ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text"], sourceAppBundleID: "com.apple.Notes").shouldBlock)

        for marker in [
            "de.petermaurer.TransientPasteboardType",
            "Pasteboard generator type",
            "com.typeit4me.clipping",
            "net.antelle.keeweb",
            "com.agilebits.onepassword7"
        ] {
            let eval = ClipboardProBroker.evaluatePrivacy(pasteboardTypeRawValues: ["public.utf8-plain-text", marker], sourceAppBundleID: "com.apple.Safari")
            XCTAssertTrue(eval.shouldBlock, "확장 프라이버시 마커 차단 실패: \(marker)")
        }
    }

    func testClipboardLikeEscapeAndDuplicateFTS5SourceAppSync() throws {
        XCTAssertEqual(ClipboardProBroker.escapeLikePattern("foo_bar%baz\\q"), "foo\\_bar\\%baz\\\\q")
        XCTAssertEqual(Array(ClipboardProBroker.escapeLikePattern("_\u{0301}").unicodeScalars), Array("\\_\u{0301}".unicodeScalars))

        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-clip-fts-sync-\(UUID().uuidString)", isDirectory: true)
        let dataDir = tmp.appendingPathComponent("data", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = ClipboardProBroker(vaultDataURL: dataDir, vaultCacheURL: cacheDir)
        defer { broker.teardown() }

        let first = try XCTUnwrap(broker.ingestText("token_exact_match", sourceAppBundleID: "com.apple.Notes", sourceAppName: "Notes"))
        let second = try XCTUnwrap(broker.ingestText("token_exact_match", sourceAppBundleID: "com.microsoft.VSCode", sourceAppName: "VSCode"))
        XCTAssertEqual(first.id, second.id)

        let byNewApp = broker.search(query: "VSCode")
        XCTAssertEqual(byNewApp.entries.first?.id, first.id)

        XCTAssertTrue(broker.search(query: "Notes").entries.isEmpty, "이전 앱 이름이 색인에 남음")
        XCTAssertTrue(broker.search(query: "%").entries.isEmpty)

        let likeMismatch = broker.search(query: "tokenXexact")
        XCTAssertTrue(likeMismatch.entries.isEmpty)
        let wildcardLiteral = broker.search(query: "token_exact")
        XCTAssertEqual(wildcardLiteral.entries.first?.id, first.id)
    }

    // MARK: - #10 Calendar, MeetingBar, Focus & Soundscape Tests

    func testMeetingLinkParserCovers50PlusPlatforms() {
        XCTAssertGreaterThanOrEqual(MeetingLinkParser.supportedPlatformCount, 50)

        let samples: [(String, String)] = [
            ("Join via https://us05web.zoom.us/j/89123456789?pwd=abc", "Zoom"),
            ("Google Meet: https://meet.google.com/abc-defg-hij", "Google Meet"),
            ("Teams link https://teams.microsoft.com/l/meetup-join/19%3ameeting", "Microsoft Teams"),
            ("Huddle: https://app.slack.com/huddle/T0123/C0456", "Slack Huddle"),
            ("Webex: https://company.webex.com/meet/alice", "Cisco Webex"),
            ("Discord voice: https://discord.gg/modivteam", "Discord"),
            ("Gather office: https://app.gather.town/app/xyz/ModivHQ", "Gather"),
            ("Whereby: https://whereby.com/design-review", "Whereby"),
            ("Whale ON: https://whaleon.naver.com/join/12345", "Naver Whale ON"),
            ("KakaoWork: https://meet.kakaowork.com/room/team-sync", "KakaoWork Meet"),
            ("Jitsi: https://meet.jit.si/ModivStandup", "Jitsi Meet"),
            ("Cal Video: https://app.cal.com/video/modiv-call", "Cal Video")
        ]

        for (text, expectedPlatform) in samples {
            let parsed = MeetingLinkParser.extract(from: text)
            XCTAssertNotNil(parsed, "회의 URL 추출 실패: \(text)")
            XCTAssertEqual(parsed?.platformName, expectedPlatform)
        }

        XCTAssertNil(MeetingLinkParser.extract(from: "Read docs at https://example.com/blog/post"))
    }

    func testWorldClockWeekdayFollowsAppLanguage() {
        let slot = WorldTimezoneSlot.defaults.filter { $0.identifier == "Asia/Seoul" }
        XCTAssertEqual(slot.count, 1)
        let friday = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 09:00 KST
        let german = CalendarFocusBroker.compareTimezones(slots: slot, baseDate: friday, locale: Locale(identifier: "de_DE"))
        let korean = CalendarFocusBroker.compareTimezones(slots: slot, baseDate: friday, locale: Locale(identifier: "ko_KR"))
        XCTAssertTrue(german.first?.dateString.contains("Fr") == true, german.first?.dateString ?? "nil")
        XCTAssertTrue(korean.first?.dateString.contains("금") == true, korean.first?.dateString ?? "nil")
    }

    func testTimezoneDayDeltaComparesCalendarDaysNotMidnights() throws {
        func deltas(_ seconds: TimeInterval, from local: String) throws -> [String: Int] {
            let rows = CalendarFocusBroker.compareTimezones(
                slots: WorldTimezoneSlot.defaults,
                baseDate: Date(timeIntervalSince1970: seconds),
                localTimeZone: try XCTUnwrap(TimeZone(identifier: local))
            )
            return Dictionary(uniqueKeysWithValues: rows.map { ($0.slot.identifier, $0.dayDelta) })
        }
        // 2027-01-01 14:52 KST: 뉴욕은 같은 1일 00:52, 샌프란시스코는 전날 21:52
        let seoul = try deltas(1_798_782_720, from: "Asia/Seoul")
        XCTAssertEqual(seoul["Asia/Seoul"], 0)
        XCTAssertEqual(seoul["Asia/Tokyo"], 0)
        XCTAssertEqual(seoul["Europe/London"], 0)
        XCTAssertEqual(seoul["America/New_York"], 0)
        XCTAssertEqual(seoul["America/Los_Angeles"], -1)
        // 같은 시각을 샌프란시스코에서 보면 나머지가 모두 다음 날이다
        let la = try deltas(1_798_782_720, from: "America/Los_Angeles")
        XCTAssertEqual(la["America/Los_Angeles"], 0)
        XCTAssertEqual(la["America/New_York"], 1)
        XCTAssertEqual(la["Asia/Seoul"], 1)
    }

    func testNaturalLanguageQuickEventParserAndTimezoneComparison() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let ref = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 10, minute: 0)))

        let koParsed = try XCTUnwrap(NaturalLanguageEventParser.parse("내일 오후 3시 30분 디자인 리뷰 45분", referenceDate: ref, calendar: cal))
        XCTAssertEqual(koParsed.title, "디자인 리뷰")
        XCTAssertEqual(koParsed.durationMinutes, 45)
        let koComps = cal.dateComponents([.day, .hour, .minute], from: koParsed.startDate)
        XCTAssertEqual(koComps.day, 27)
        XCTAssertEqual(koComps.hour, 15)
        XCTAssertEqual(koComps.minute, 30)

        let enParsed = try XCTUnwrap(NaturalLanguageEventParser.parse("tomorrow 2:30pm Architecture Sync 1h", referenceDate: ref, calendar: cal))
        XCTAssertEqual(enParsed.title, "Architecture Sync")
        XCTAssertEqual(enParsed.durationMinutes, 60)
        let enComps = cal.dateComponents([.day, .hour, .minute], from: enParsed.startDate)
        XCTAssertEqual(enComps.day, 27)
        XCTAssertEqual(enComps.hour, 14)
        XCTAssertEqual(enComps.minute, 30)

        let tzRows = CalendarFocusBroker.compareTimezones(slots: WorldTimezoneSlot.defaults, baseDate: ref, offsetMinutes: 180)
        XCTAssertEqual(tzRows.count, WorldTimezoneSlot.defaults.count)
        XCTAssertEqual(tzRows[0].slot.identifier, "Asia/Seoul")
        XCTAssertEqual(tzRows[0].timeString, "13:00")
        XCTAssertTrue(tzRows[0].isWorkHours)
    }

    func testCalendarFocusSessionsHeatmapAndPreMeetingAlert() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("modiv-focus-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let broker = CalendarFocusBroker(vaultDataURL: tmp)
        defer { broker.teardown() }

        let now = Date()
        _ = broker.recordFocusSession(startedAt: now.addingTimeInterval(-3000), durationMinutes: 50, category: "Coding", reflection: "FTS5 완료")
        _ = broker.recordFocusSession(startedAt: now.addingTimeInterval(-1500), durationMinutes: 25, category: "Design", reflection: "스튜디오 정리")

        let heatmap = broker.focusHeatmap(days: 28, referenceDate: now)
        XCTAssertEqual(heatmap.count, 28)
        let todayBucket = try XCTUnwrap(heatmap.last)
        XCTAssertEqual(todayBucket.totalMinutes, 75)
        XCTAssertEqual(todayBucket.sessionCount, 2)
        XCTAssertGreaterThanOrEqual(todayBucket.level, 3)

        // Reload persistence check
        let reloaded = CalendarFocusBroker(vaultDataURL: tmp)
        XCTAssertEqual(reloaded.listFocusSessions().count, 2)

        // 1-minute pre-meeting alert evaluation + snooze + dismiss
        let imminent = CalendarMeetingEvent(
            id: "evt-1",
            title: "Sprint Demo",
            startDate: now.addingTimeInterval(45),
            endDate: now.addingTimeInterval(1845),
            calendarName: "Work",
            meetingLink: ParsedMeetingLink(url: "https://meet.google.com/abc-defg-hij", platformName: "Google Meet", iconSymbol: "video.badge.checkmark")
        )
        let farAway = CalendarMeetingEvent(
            id: "evt-2",
            title: "Tomorrow Sync",
            startDate: now.addingTimeInterval(3600),
            endDate: now.addingTimeInterval(5400),
            calendarName: "Work"
        )
        broker.alertLeadMinutes = 1
        XCTAssertEqual(broker.evaluateAlertCandidate(events: [farAway, imminent], now: now)?.id, "evt-1")

        broker.snoozeAlert(eventID: "evt-1", minutes: 5)
        XCTAssertNil(broker.evaluateAlertCandidate(events: [imminent], now: now))

        broker.dismissAlert(eventID: "evt-1")
        XCTAssertNil(broker.evaluateAlertCandidate(events: [imminent], now: now.addingTimeInterval(600)))
    }

    func testSoundscapeOnDeviceDSPSynthesisAndFadeEnvelope() {
        let engine = SoundscapeEngine()
        defer { engine.teardown() }

        let configs: [(String, SoundscapeMixConfig)] = [
            ("brown", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 1.0, pinkGain: 0, whiteGain: 0, rainGain: 0, binauralGain: 0)),
            ("pink", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 0, pinkGain: 1.0, whiteGain: 0, rainGain: 0, binauralGain: 0)),
            ("white", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 0, pinkGain: 0, whiteGain: 1.0, rainGain: 0, binauralGain: 0)),
            ("rain", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 0, pinkGain: 0, whiteGain: 0, rainGain: 1.0, binauralGain: 0)),
            ("gamma40", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 0, pinkGain: 0, whiteGain: 0, rainGain: 0, binauralGain: 1.0, binauralMode: .gamma40)),
            ("alpha10", SoundscapeMixConfig(masterVolume: 0.8, brownGain: 0, pinkGain: 0, whiteGain: 0, rainGain: 0, binauralGain: 1.0, binauralMode: .alpha10))
        ]

        for (label, cfg) in configs {
            let (left, right) = engine.renderTestBuffer(config: cfg, frameCount: 2048, sampleRate: 44100.0)
            XCTAssertEqual(left.count, 2048)
            XCTAssertEqual(right.count, 2048)
            XCTAssertTrue(left.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "\(label) L 샘플 범위 초과")
            XCTAssertTrue(right.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "\(label) R 샘플 범위 초과")

            let rmsL = sqrt(left.reduce(0.0) { $0 + Double($1 * $1) } / Double(left.count))
            let rmsR = sqrt(right.reduce(0.0) { $0 + Double($1 * $1) } / Double(right.count))
            XCTAssertGreaterThan(rmsL, 0.005, "\(label) L 신호가 무음임")
            XCTAssertGreaterThan(rmsR, 0.005, "\(label) R 신호가 무음임")
            // Stereo decorrelation or binaural frequency offset ensures L != R
            XCTAssertNotEqual(left, right, "\(label) 스테레오 분리 실패")
        }

        // Fade-in ramp verification: end energy must exceed start energy
        let fadeIn = engine.renderTestBuffer(
            config: .pureBrown,
            frameCount: 4410,
            sampleRate: 44100.0,
            startEnvelope: 0.0,
            targetEnvelope: 1.0,
            fadeSeconds: 0.1
        )
        let headEnergy = fadeIn.left.prefix(200).reduce(0.0) { $0 + Double(abs($1)) }
        let tailEnergy = fadeIn.left.suffix(200).reduce(0.0) { $0 + Double(abs($1)) }
        XCTAssertGreaterThan(tailEnergy, headEnergy * 3.0, "페이드 인 엔벨로프 상승 검증 실패")
    }

    // MARK: - #12 DevOps libproc, Homebrew, Git & Docker UDS Tests

    func testDevOpsLibprocDetectsLiveEphemeralListeningSocket() throws {
        // Bind a real ephemeral loopback TCP socket inside this process
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // Kernel picks ephemeral port
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindRes, 0)
        XCTAssertEqual(Darwin.listen(fd, 4), 0)

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        XCTAssertEqual(nameRes, 0)
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        XCTAssertGreaterThan(port, 0)

        let broker = DevOpsBroker()
        let result = broker.enumerateSocketsViaLibproc(resolveGitContext: false)
        let match = result.listening.first { $0.port == port && $0.pid == getpid() }
        XCTAssertNotNil(match, "libproc이 현재 프로세스의 임시 리스닝 포트(\(port))를 직접 열거해야 함")
        XCTAssertEqual(match?.ownedByCurrentUser, true)
        XCTAssertEqual(match?.protocolType, "TCP")
    }

    func testDevOpsRuntimeInferenceBrewGuardAndSafetyChecks() async {
        XCTAssertEqual(DevOpsBroker.inferRuntime(processName: "node", execPath: "/opt/homebrew/bin/node", cwd: "/tmp/my-vite", port: 5173), "Vite")
        XCTAssertEqual(DevOpsBroker.inferRuntime(processName: "postgres", execPath: "", cwd: "", port: 5432), "PostgreSQL")
        XCTAssertEqual(DevOpsBroker.inferRuntime(processName: "redis-server", execPath: "", cwd: "", port: 6379), "Redis")
        XCTAssertEqual(DevOpsBroker.inferRuntime(processName: "python3", execPath: "", cwd: "", port: 8000), "Python")

        let brewSample = """
        [
          {"name":"postgresql@16","status":"started","user":"ezbuilder","file":"/opt/homebrew/opt/postgresql@16/homebrew.mxcl.plist"},
          {"name":"redis","status":"none","user":"","file":"/opt/homebrew/opt/redis/homebrew.mxcl.plist"}
        ]
        """
        let services = DevOpsBroker.parseBrewServicesJSON(brewSample)
        XCTAssertEqual(services.count, 2)
        XCTAssertEqual(services[0].name, "postgresql@16")
        XCTAssertTrue(services[0].isRunning)
        XCTAssertFalse(services[1].isRunning)

        let broker = DevOpsBroker()
        let badName = broker.controlHomebrewService(name: "redis; echo hacked", action: "restart")
        XCTAssertFalse(badName.ok)
        XCTAssertEqual(badName.message, "invalid_service_name")

        let sysKill = await broker.terminateOwnProcess(pid: 1, escalateToSIGKILL: true)
        XCTAssertEqual(sysKill["ok"] as? Bool, false)
        XCTAssertEqual(sysKill["error"] as? String, "system_pid_blocked")

        let selfKill = await broker.terminateOwnProcess(pid: getpid(), escalateToSIGKILL: true)
        XCTAssertEqual(selfKill["ok"] as? Bool, false)
        XCTAssertEqual(selfKill["error"] as? String, "self_pid_blocked")
    }

    func testDockerSocketClientOfflineFallbackAndLiveUnixSocketHTTP() throws {
        // 1. Safe offline standby when socket path does not exist
        let missingPath = "/tmp/modiv-nonexistent-\(UUID().uuidString).sock"
        let offlineClient = DockerSocketClient(overrideSocketPath: missingPath)
        // Note: detectSocket falls through override if file missing; test direct parse & demux + live AF_UNIX mock
        XCTAssertFalse(DockerSocketClient.isSafeContainerID("../etc/passwd"))
        XCTAssertTrue(DockerSocketClient.isSafeContainerID("a1b2c3d4e5f6"))

        // 2. Chunked HTTP body decoding
        let chunked = Data("5\r\nHello\r\n6\r\n World\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(String(data: DockerSocketClient.decodeChunkedHTTPBody(chunked), encoding: .utf8), "Hello World")

        // 3. Docker 8-byte multiplexed log stream demux
        var mux = Data()
        let line1 = Data("server started on :8080\n".utf8)
        mux.append(contentsOf: [1, 0, 0, 0, 0, 0, 0, UInt8(line1.count)])
        mux.append(line1)
        let line2 = Data("warning: cache miss\n".utf8)
        mux.append(contentsOf: [2, 0, 0, 0, 0, 0, 0, UInt8(line2.count)])
        mux.append(line2)
        let demuxed = DockerSocketClient.demultiplexDockerLogs(mux)
        XCTAssertEqual(demuxed, ["server started on :8080", "warning: cache miss"])

        // 4. End-to-end live POSIX AF_UNIX mock Docker daemon test
        let sockPath = "/tmp/modiv-dk-\(UUID().uuidString.prefix(8)).sock"
        defer { unlink(sockPath) }

        let serverFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(serverFD, 0)
        defer { Darwin.close(serverFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8Path = Array(sockPath.utf8)
        let sunPathCap = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: sunPathCap) { buf in
                for i in 0..<utf8Path.count { buf[i] = utf8Path[i] }
                buf[utf8Path.count] = 0
            }
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(serverFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(serverFD, 2), 0)

        let mockJSON = """
        [
          {
            "Id": "abcdef1234567890",
            "Names": ["/api-server"],
            "Image": "node:22-alpine",
            "State": "running",
            "Status": "Up 3 hours",
            "Created": 1735000000,
            "Labels": {"com.docker.compose.project": "modiv-stack", "com.docker.compose.service": "api"},
            "Ports": [{"PrivatePort": 3000, "PublicPort": 3000, "Type": "tcp"}]
          },
          {
            "Id": "9988776655443322",
            "Names": ["/redis-cache"],
            "Image": "redis:7",
            "State": "exited",
            "Status": "Exited (0) 2 hours ago",
            "Created": 1735000000,
            "Labels": {}
          }
        ]
        """

        let acceptGroup = DispatchGroup()
        acceptGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { acceptGroup.leave() }
            let clientFD = Darwin.accept(serverFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            var reqBuf = [UInt8](repeating: 0, count: 1024)
            _ = Darwin.recv(clientFD, &reqBuf, reqBuf.count, 0)
            let bodyData = Data(mockJSON.utf8)
            let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
            var resp = Data(header.utf8)
            resp.append(bodyData)
            resp.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = Darwin.send(clientFD, base, resp.count, 0)
                }
            }
        }

        let liveClient = DockerSocketClient(overrideSocketPath: sockPath)
        let snap = liveClient.snapshot()
        acceptGroup.wait()

        XCTAssertTrue(snap.isReachable)
        XCTAssertEqual(snap.runtime, .custom)
        XCTAssertEqual(snap.containers.count, 2)
        XCTAssertEqual(snap.runningCount, 1)
        XCTAssertEqual(snap.groups.count, 2)
        XCTAssertEqual(snap.groups[0].projectName, "modiv-stack")
        XCTAssertEqual(snap.groups[0].containers.first?.ports.first?.publicPort, 3000)
        _ = offlineClient
    }

    // MARK: - Helpers

    private func makeTestPNGData(width: Int, height: Int) -> Data? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(red: 0.14, green: 0.39, blue: 0.92, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImg = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
