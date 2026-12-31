import Foundation

// MARK: - Precomputed Effective Mouse Config (Zero-Allocation EventTap Lookup)

/// 특정 전면 앱(또는 전역)에 대해 최종 합성된 MX 마우스 동작 설정.
/// `CGEventTap` 및 HID++ 콜백 핫패스에서는 이 사전 계산 구조체만 메모리에서 O(1) 참조한다.
public struct MXEffectiveMouseConfig: Sendable, Equatable {
    public let scrollMode: MXScrollEngineMode
    public let scrollSpeedMultiplier: Double
    public let thumbWheelRole: MXThumbWheelRole
    public let backAction: MXButtonAction
    public let forwardAction: MXButtonAction
    public let middleAction: MXButtonAction
    public let tiltLeftAction: MXButtonAction
    public let tiltRightAction: MXButtonAction
    public let thumbGestures: MXGestureMap
    public let matchedProfileBundleID: String?

    public init(
        scrollMode: MXScrollEngineMode,
        scrollSpeedMultiplier: Double,
        thumbWheelRole: MXThumbWheelRole,
        backAction: MXButtonAction,
        forwardAction: MXButtonAction,
        middleAction: MXButtonAction,
        tiltLeftAction: MXButtonAction,
        tiltRightAction: MXButtonAction,
        thumbGestures: MXGestureMap,
        matchedProfileBundleID: String?
    ) {
        self.scrollMode = scrollMode
        self.scrollSpeedMultiplier = scrollSpeedMultiplier
        self.thumbWheelRole = thumbWheelRole
        self.backAction = backAction
        self.forwardAction = forwardAction
        self.middleAction = middleAction
        self.tiltLeftAction = tiltLeftAction
        self.tiltRightAction = tiltRightAction
        self.thumbGestures = thumbGestures
        self.matchedProfileBundleID = matchedProfileBundleID
    }
}

/// 앱별 프로필을 O(1)로 조회하기 위한 불변 사전 계산 테이블.
public struct MXProfileLookupTable: Sendable, Equatable {
    public let globalConfig: MXEffectiveMouseConfig
    private let byNormalizedBundleID: [String: MXEffectiveMouseConfig]

    public init(settings: MXMouseSettings) {
        let global = MXEffectiveMouseConfig(
            scrollMode: settings.scrollEngineMode,
            scrollSpeedMultiplier: settings.scrollSpeedMultiplier,
            thumbWheelRole: settings.thumbWheelRole,
            backAction: settings.backAction,
            forwardAction: settings.forwardAction,
            middleAction: settings.middleAction,
            tiltLeftAction: settings.tiltLeftAction,
            tiltRightAction: settings.tiltRightAction,
            thumbGestures: settings.thumbGestures,
            matchedProfileBundleID: nil
        )
        self.globalConfig = global

        var map: [String: MXEffectiveMouseConfig] = [:]
        map.reserveCapacity(settings.appProfiles.count)
        for profile in settings.appProfiles where profile.enabled {
            let key = MXAppProfile.normalizeBundleID(profile.bundleID)
            guard !key.isEmpty, map[key] == nil else { continue }
            map[key] = MXEffectiveMouseConfig(
                scrollMode: profile.scrollMode ?? global.scrollMode,
                scrollSpeedMultiplier: profile.scrollSpeedMultiplier ?? global.scrollSpeedMultiplier,
                thumbWheelRole: profile.thumbWheelRole ?? global.thumbWheelRole,
                backAction: profile.backAction ?? global.backAction,
                forwardAction: profile.forwardAction ?? global.forwardAction,
                middleAction: profile.middleAction ?? global.middleAction,
                tiltLeftAction: profile.tiltLeftAction ?? global.tiltLeftAction,
                tiltRightAction: profile.tiltRightAction ?? global.tiltRightAction,
                thumbGestures: profile.thumbGestures ?? global.thumbGestures,
                matchedProfileBundleID: profile.bundleID
            )
        }
        self.byNormalizedBundleID = map
    }

    public func resolve(forBundleID bundleID: String?) -> MXEffectiveMouseConfig {
        guard let raw = bundleID else { return globalConfig }
        let key = MXAppProfile.normalizeBundleID(raw)
        guard !key.isEmpty else { return globalConfig }
        return byNormalizedBundleID[key] ?? globalConfig
    }
}

// MARK: - Pure Testable Thumb Wheel Accumulator

public struct MXThumbWheelAccumulator: Sendable, Equatable {
    public var residual: Int = 0

    public init(residual: Int = 0) {
        self.residual = residual
    }

    public mutating func reset() {
        residual = 0
    }

    /// 원시 회전량(rotation)을 누적해 임계치를 넘긴 이산 스텝 수를 반환한다.
    public mutating func consume(rotation: Int, thumbWheelSpeed: Double) -> Int {
        guard rotation != 0 else { return 0 }
        residual += rotation
        let stepThreshold = max(12, Int(36.0 / max(0.3, thumbWheelSpeed)))
        var steps = 0
        while residual >= stepThreshold {
            residual -= stepThreshold
            steps += 1
        }
        while residual <= -stepThreshold {
            residual += stepThreshold
            steps -= 1
        }
        return steps
    }
}

// MARK: - Versioned Profile Backup Archive, Validation & Diff Preview

public struct MXProfileBackupArchive: Codable, Sendable, Equatable {
    public static let currentSchemaVersion: Int = 1
    public static let expectedFormat: String = "modiv.mxmouse.profile-backup"

    public var schemaVersion: Int
    public var format: String
    public var exportedAtISO8601: String
    public var settings: MXMouseSettings

    public init(
        schemaVersion: Int = MXProfileBackupArchive.currentSchemaVersion,
        format: String = MXProfileBackupArchive.expectedFormat,
        exportedAtISO8601: String = ISO8601DateFormatter().string(from: Date()),
        settings: MXMouseSettings
    ) {
        self.schemaVersion = schemaVersion
        self.format = format
        self.exportedAtISO8601 = exportedAtISO8601
        self.settings = settings
    }
}

public enum MXProfileBackupError: Error, Sendable, Equatable {
    case invalidJSON
    case unsupportedFormat(found: String)
    case invalidSchemaVersion(found: Int)
    case newerSchemaVersion(found: Int, maxSupported: Int)
    case outOfRange(field: String, detail: String)
    case invalidProfile(detail: String)
}

public enum MXGlobalSettingChangeKey: String, Sendable, Equatable, CaseIterable {
    case hardwareDPI
    case wheelPhysicalMode
    case smartShift
    case pointerCurve
    case scrollEngine
    case scrollSpeed
    case scrollDirection
    case thumbWheel
    case buttons
    case tiltButtons
    case thumbGestures
}

public struct MXProfileBackupPreview: Sendable, Equatable {
    public let archive: MXProfileBackupArchive
    public let globalChanges: [MXGlobalSettingChangeKey]
    public let addedProfiles: [MXAppProfile]
    public let updatedProfiles: [MXAppProfile]
    public let removedProfiles: [MXAppProfile]
    public let unchangedProfileCount: Int

    public var hasChanges: Bool {
        !globalChanges.isEmpty || !addedProfiles.isEmpty || !updatedProfiles.isEmpty || !removedProfiles.isEmpty
    }
}

public enum MXProfileBackupCodec {
    private struct HeaderProbe: Decodable {
        let schemaVersion: Int?
        let format: String?
    }

    public static func encodeBackup(
        settings: MXMouseSettings,
        exportedAt: Date = Date()
    ) throws -> Data {
        try validateSettingsRanges(settings)
        let archive = MXProfileBackupArchive(
            schemaVersion: MXProfileBackupArchive.currentSchemaVersion,
            format: MXProfileBackupArchive.expectedFormat,
            exportedAtISO8601: ISO8601DateFormatter().string(from: exportedAt),
            settings: settings
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(archive)
    }

    public static func decodeAndPreview(
        data: Data,
        against current: MXMouseSettings
    ) -> Result<MXProfileBackupPreview, MXProfileBackupError> {
        let decoder = JSONDecoder()

        guard let header = try? decoder.decode(HeaderProbe.self, from: data) else {
            return .failure(.invalidJSON)
        }
        guard let format = header.format else {
            return .failure(.invalidJSON)
        }
        guard format == MXProfileBackupArchive.expectedFormat else {
            return .failure(.unsupportedFormat(found: format))
        }
        guard let version = header.schemaVersion else {
            return .failure(.invalidJSON)
        }
        if version < 1 {
            return .failure(.invalidSchemaVersion(found: version))
        }
        if version > MXProfileBackupArchive.currentSchemaVersion {
            return .failure(.newerSchemaVersion(
                found: version,
                maxSupported: MXProfileBackupArchive.currentSchemaVersion
            ))
        }

        guard let archive = try? decoder.decode(MXProfileBackupArchive.self, from: data) else {
            return .failure(.invalidJSON)
        }

        do {
            try validateSettingsRanges(archive.settings)
        } catch let err as MXProfileBackupError {
            return .failure(err)
        } catch {
            return .failure(.invalidJSON)
        }

        let preview = buildPreview(archive: archive, against: current)
        return .success(preview)
    }

    public static func validateSettingsRanges(_ s: MXMouseSettings) throws {
        if !(200...8000).contains(s.hardwareDPI) {
            throw MXProfileBackupError.outOfRange(field: "hardwareDPI", detail: "\(s.hardwareDPI) (200...8000)")
        }
        if !(1...100).contains(s.smartShiftSensitivity) {
            throw MXProfileBackupError.outOfRange(field: "smartShiftSensitivity", detail: "\(s.smartShiftSensitivity) (1...100)")
        }
        if !(1...100).contains(s.smartShiftTorque) {
            throw MXProfileBackupError.outOfRange(field: "smartShiftTorque", detail: "\(s.smartShiftTorque) (1...100)")
        }
        if !s.pointerSpeedGain.isFinite || !(0.25...3.0).contains(s.pointerSpeedGain) {
            throw MXProfileBackupError.outOfRange(field: "pointerSpeedGain", detail: "\(s.pointerSpeedGain) (0.25...3.0)")
        }
        if !s.macOSPointerScaling.isFinite || !(0.0...3.0).contains(s.macOSPointerScaling) {
            throw MXProfileBackupError.outOfRange(field: "macOSPointerScaling", detail: "\(s.macOSPointerScaling) (0.0...3.0)")
        }
        if !s.customAccelSlope.isFinite || !(0.0...2.0).contains(s.customAccelSlope) {
            throw MXProfileBackupError.outOfRange(field: "customAccelSlope", detail: "\(s.customAccelSlope) (0.0...2.0)")
        }
        if !s.customAccelThreshold.isFinite || !(1.0...20.0).contains(s.customAccelThreshold) {
            throw MXProfileBackupError.outOfRange(field: "customAccelThreshold", detail: "\(s.customAccelThreshold) (1.0...20.0)")
        }
        if !s.scrollSpeedMultiplier.isFinite || !(0.05...2.0).contains(s.scrollSpeedMultiplier) {
            throw MXProfileBackupError.outOfRange(field: "scrollSpeedMultiplier", detail: "\(s.scrollSpeedMultiplier) (0.05...2.0)")
        }
        if !s.lowSpeedScrollBoost.isFinite || !(1.0...10.0).contains(s.lowSpeedScrollBoost) {
            throw MXProfileBackupError.outOfRange(field: "lowSpeedScrollBoost", detail: "\(s.lowSpeedScrollBoost) (1.0...10.0)")
        }
        if !s.scrollSmoothness.isFinite || !(0.05...0.95).contains(s.scrollSmoothness) {
            throw MXProfileBackupError.outOfRange(field: "scrollSmoothness", detail: "\(s.scrollSmoothness) (0.05...0.95)")
        }
        if !(1...20).contains(s.crispLinesPerNotch) {
            throw MXProfileBackupError.outOfRange(field: "crispLinesPerNotch", detail: "\(s.crispLinesPerNotch) (1...20)")
        }
        if !s.thumbWheelSpeed.isFinite || !(0.05...2.0).contains(s.thumbWheelSpeed) {
            throw MXProfileBackupError.outOfRange(field: "thumbWheelSpeed", detail: "\(s.thumbWheelSpeed) (0.05...2.0)")
        }
        if !(20...200).contains(s.thumbGestures.thresholdPx) {
            throw MXProfileBackupError.outOfRange(field: "thumbGestures.thresholdPx", detail: "\(s.thumbGestures.thresholdPx) (20...200)")
        }

        var seenBundleIDs = Set<String>()
        for profile in s.appProfiles {
            let norm = MXAppProfile.normalizeBundleID(profile.bundleID)
            if norm.isEmpty {
                throw MXProfileBackupError.invalidProfile(detail: "empty bundleID")
            }
            if !seenBundleIDs.insert(norm).inserted {
                throw MXProfileBackupError.invalidProfile(detail: "duplicate bundleID: \(profile.bundleID)")
            }
            if let speed = profile.scrollSpeedMultiplier {
                if !speed.isFinite || !(0.05...2.0).contains(speed) {
                    throw MXProfileBackupError.outOfRange(
                        field: "appProfiles[\(profile.bundleID)].scrollSpeedMultiplier",
                        detail: "\(speed) (0.05...2.0)"
                    )
                }
            }
            if let gestures = profile.thumbGestures {
                if !(20...200).contains(gestures.thresholdPx) {
                    throw MXProfileBackupError.outOfRange(
                        field: "appProfiles[\(profile.bundleID)].thumbGestures.thresholdPx",
                        detail: "\(gestures.thresholdPx) (20...200)"
                    )
                }
            }
        }
    }

    public static func buildPreview(
        archive: MXProfileBackupArchive,
        against current: MXMouseSettings
    ) -> MXProfileBackupPreview {
        let incoming = archive.settings
        var globalChanges: [MXGlobalSettingChangeKey] = []

        if current.hardwareDPI != incoming.hardwareDPI {
            globalChanges.append(.hardwareDPI)
        }
        if current.wheelPhysicalMode != incoming.wheelPhysicalMode {
            globalChanges.append(.wheelPhysicalMode)
        }
        if current.smartShiftEnabled != incoming.smartShiftEnabled
            || current.smartShiftSensitivity != incoming.smartShiftSensitivity
            || current.smartShiftTorque != incoming.smartShiftTorque {
            globalChanges.append(.smartShift)
        }
        if current.pointerCurveMode != incoming.pointerCurveMode
            || abs(current.pointerSpeedGain - incoming.pointerSpeedGain) > 0.0001
            || abs(current.macOSPointerScaling - incoming.macOSPointerScaling) > 0.0001
            || abs(current.customAccelSlope - incoming.customAccelSlope) > 0.0001
            || abs(current.customAccelThreshold - incoming.customAccelThreshold) > 0.0001 {
            globalChanges.append(.pointerCurve)
        }
        if current.scrollEngineMode != incoming.scrollEngineMode
            || current.crispLinesPerNotch != incoming.crispLinesPerNotch {
            globalChanges.append(.scrollEngine)
        }
        if abs(current.scrollSpeedMultiplier - incoming.scrollSpeedMultiplier) > 0.0001
            || abs(current.lowSpeedScrollBoost - incoming.lowSpeedScrollBoost) > 0.0001
            || abs(current.scrollSmoothness - incoming.scrollSmoothness) > 0.0001 {
            globalChanges.append(.scrollSpeed)
        }
        if current.invertVerticalWheel != incoming.invertVerticalWheel
            || current.invertHorizontalWheel != incoming.invertHorizontalWheel {
            globalChanges.append(.scrollDirection)
        }
        if current.thumbWheelRole != incoming.thumbWheelRole
            || abs(current.thumbWheelSpeed - incoming.thumbWheelSpeed) > 0.0001 {
            globalChanges.append(.thumbWheel)
        }
        if current.middleAction != incoming.middleAction
            || current.backAction != incoming.backAction
            || current.forwardAction != incoming.forwardAction
            || current.modeShiftAction != incoming.modeShiftAction {
            globalChanges.append(.buttons)
        }
        if current.tiltLeftAction != incoming.tiltLeftAction
            || current.tiltRightAction != incoming.tiltRightAction {
            globalChanges.append(.tiltButtons)
        }
        if current.divertThumbGesture != incoming.divertThumbGesture
            || current.thumbGestures != incoming.thumbGestures {
            globalChanges.append(.thumbGestures)
        }

        let currentByID = Dictionary(
            current.appProfiles.map { (MXAppProfile.normalizeBundleID($0.bundleID), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let incomingByID = Dictionary(
            incoming.appProfiles.map { (MXAppProfile.normalizeBundleID($0.bundleID), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var added: [MXAppProfile] = []
        var updated: [MXAppProfile] = []
        var unchanged = 0

        for prof in incoming.appProfiles {
            let key = MXAppProfile.normalizeBundleID(prof.bundleID)
            if let existing = currentByID[key] {
                if existing == prof {
                    unchanged += 1
                } else {
                    updated.append(prof)
                }
            } else {
                added.append(prof)
            }
        }

        let removed = current.appProfiles.filter {
            incomingByID[MXAppProfile.normalizeBundleID($0.bundleID)] == nil
        }

        return MXProfileBackupPreview(
            archive: archive,
            globalChanges: globalChanges,
            addedProfiles: added,
            updatedProfiles: updated,
            removedProfiles: removed,
            unchangedProfileCount: unchanged
        )
    }
}
