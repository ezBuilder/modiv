import Foundation

// MARK: - Per-App Pointer & Scroll Profile Models

/// 앱별 포인터·스크롤 프로필.
/// `nil`로 둔 필드는 전역 `PointerSettings` 값을 그대로 상속한다.
public struct PointerAppProfile: Identifiable, Codable, Sendable, Equatable {
    public var id: UUID
    public var bundleID: String
    public var appName: String
    public var enabled: Bool

    public var reverseExternalMouseWheel: Bool?
    public var reverseHorizontalWheel: Bool?
    public var smoothScrollEnabled: Bool?
    public var smoothStepPx: Double?
    public var smoothFriction: Double?
    public var smoothSpeedMultiplier: Double?
    public var button4Action: SideButtonAction?
    public var button5Action: SideButtonAction?
    public var middleButtonAction: SideButtonAction?

    public init(
        id: UUID = UUID(),
        bundleID: String,
        appName: String = "",
        enabled: Bool = true,
        reverseExternalMouseWheel: Bool? = nil,
        reverseHorizontalWheel: Bool? = nil,
        smoothScrollEnabled: Bool? = nil,
        smoothStepPx: Double? = nil,
        smoothFriction: Double? = nil,
        smoothSpeedMultiplier: Double? = nil,
        button4Action: SideButtonAction? = nil,
        button5Action: SideButtonAction? = nil,
        middleButtonAction: SideButtonAction? = nil
    ) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.enabled = enabled
        self.reverseExternalMouseWheel = reverseExternalMouseWheel
        self.reverseHorizontalWheel = reverseHorizontalWheel
        self.smoothScrollEnabled = smoothScrollEnabled
        self.smoothStepPx = smoothStepPx
        self.smoothFriction = smoothFriction
        self.smoothSpeedMultiplier = smoothSpeedMultiplier
        self.button4Action = button4Action
        self.button5Action = button5Action
        self.middleButtonAction = middleButtonAction
    }

    public static func normalizeBundleID(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var normalizedBundleID: String {
        Self.normalizeBundleID(bundleID)
    }

    public var overrideCount: Int {
        var count = 0
        if reverseExternalMouseWheel != nil { count += 1 }
        if reverseHorizontalWheel != nil { count += 1 }
        if smoothScrollEnabled != nil { count += 1 }
        if smoothStepPx != nil { count += 1 }
        if smoothFriction != nil { count += 1 }
        if smoothSpeedMultiplier != nil { count += 1 }
        if button4Action != nil { count += 1 }
        if button5Action != nil { count += 1 }
        if middleButtonAction != nil { count += 1 }
        return count
    }
}

/// 이벤트 탭 콜백에서 즉시 참조할 수 있도록 사전에 병합·계산된 실효 포인터 설정.
public struct EffectivePointerConfig: Sendable, Equatable {
    public let isExcluded: Bool
    public let matchedProfileBundleID: String?
    public let reverseExternalMouseWheel: Bool
    public let reverseHorizontalWheel: Bool
    public let smoothScrollEnabled: Bool
    public let smoothStepPx: Double
    public let smoothFriction: Double
    public let smoothSpeedMultiplier: Double
    public let button4Action: SideButtonAction
    public let button5Action: SideButtonAction
    public let middleButtonAction: SideButtonAction

    public init(
        isExcluded: Bool,
        matchedProfileBundleID: String?,
        reverseExternalMouseWheel: Bool,
        reverseHorizontalWheel: Bool,
        smoothScrollEnabled: Bool,
        smoothStepPx: Double,
        smoothFriction: Double,
        smoothSpeedMultiplier: Double,
        button4Action: SideButtonAction,
        button5Action: SideButtonAction,
        middleButtonAction: SideButtonAction
    ) {
        self.isExcluded = isExcluded
        self.matchedProfileBundleID = matchedProfileBundleID
        self.reverseExternalMouseWheel = reverseExternalMouseWheel
        self.reverseHorizontalWheel = reverseHorizontalWheel
        self.smoothScrollEnabled = smoothScrollEnabled
        self.smoothStepPx = smoothStepPx
        self.smoothFriction = smoothFriction
        self.smoothSpeedMultiplier = smoothSpeedMultiplier
        self.button4Action = button4Action
        self.button5Action = button5Action
        self.middleButtonAction = middleButtonAction
    }

    public static func global(from settings: PointerSettings) -> EffectivePointerConfig {
        EffectivePointerConfig(
            isExcluded: false,
            matchedProfileBundleID: nil,
            reverseExternalMouseWheel: settings.reverseExternalMouseWheel,
            reverseHorizontalWheel: settings.reverseHorizontalWheel,
            smoothScrollEnabled: settings.smoothScrollEnabled,
            smoothStepPx: settings.smoothStepPx,
            smoothFriction: settings.smoothFriction,
            smoothSpeedMultiplier: settings.smoothSpeedMultiplier,
            button4Action: settings.button4Action,
            button5Action: settings.button5Action,
            middleButtonAction: settings.middleButtonAction
        )
    }

    public static func excluded(from settings: PointerSettings) -> EffectivePointerConfig {
        EffectivePointerConfig(
            isExcluded: true,
            matchedProfileBundleID: nil,
            reverseExternalMouseWheel: false,
            reverseHorizontalWheel: false,
            smoothScrollEnabled: false,
            smoothStepPx: settings.smoothStepPx,
            smoothFriction: settings.smoothFriction,
            smoothSpeedMultiplier: settings.smoothSpeedMultiplier,
            button4Action: .none,
            button5Action: .none,
            middleButtonAction: .none
        )
    }

    public static func merged(
        global settings: PointerSettings,
        profile: PointerAppProfile
    ) -> EffectivePointerConfig {
        EffectivePointerConfig(
            isExcluded: false,
            matchedProfileBundleID: profile.normalizedBundleID,
            reverseExternalMouseWheel: profile.reverseExternalMouseWheel ?? settings.reverseExternalMouseWheel,
            reverseHorizontalWheel: profile.reverseHorizontalWheel ?? settings.reverseHorizontalWheel,
            smoothScrollEnabled: profile.smoothScrollEnabled ?? settings.smoothScrollEnabled,
            smoothStepPx: profile.smoothStepPx ?? settings.smoothStepPx,
            smoothFriction: profile.smoothFriction ?? settings.smoothFriction,
            smoothSpeedMultiplier: profile.smoothSpeedMultiplier ?? settings.smoothSpeedMultiplier,
            button4Action: profile.button4Action ?? settings.button4Action,
            button5Action: profile.button5Action ?? settings.button5Action,
            middleButtonAction: profile.middleButtonAction ?? settings.middleButtonAction
        )
    }

    /// CGEvent `.mouseEventButtonNumber` 값(2=중간, 3=버튼4, 4=버튼5)에 대응하는 액션을 반환한다.
    public func action(forMouseButtonNumber buttonNumber: Int64) -> SideButtonAction? {
        guard !isExcluded else {
            switch buttonNumber {
            case 2, 3, 4: return SideButtonAction.none
            default: return nil
            }
        }
        switch buttonNumber {
        case 2: return middleButtonAction
        case 3: return button4Action
        case 4: return button5Action
        default: return nil
        }
    }
}

/// 설정 변경 시 한 번만 구성해 O(1) 조회를 제공하는 사전 계산 테이블.
/// 우선순위: `excludedBundleIDs` > 활성화된 `appProfiles` > 전역 `PointerSettings`.
public struct PointerProfileLookupTable: Sendable, Equatable {
    public let globalConfig: EffectivePointerConfig
    public let excludedConfig: EffectivePointerConfig
    public let excludedNormalizedBundleIDs: Set<String>
    public let profilesByNormalizedBundleID: [String: EffectivePointerConfig]

    public init(settings: PointerSettings) {
        self.globalConfig = EffectivePointerConfig.global(from: settings)
        self.excludedConfig = EffectivePointerConfig.excluded(from: settings)

        var excluded = Set<String>()
        for raw in settings.excludedBundleIDs {
            let norm = PointerAppProfile.normalizeBundleID(raw)
            if !norm.isEmpty {
                excluded.insert(norm)
            }
        }
        self.excludedNormalizedBundleIDs = excluded

        var map: [String: EffectivePointerConfig] = [:]
        map.reserveCapacity(settings.appProfiles.count)
        for profile in settings.appProfiles {
            guard profile.enabled else { continue }
            let norm = profile.normalizedBundleID
            guard !norm.isEmpty else { continue }
            map[norm] = EffectivePointerConfig.merged(global: settings, profile: profile)
        }
        self.profilesByNormalizedBundleID = map
    }

    public func resolve(frontmostBundleID: String?) -> EffectivePointerConfig {
        guard let raw = frontmostBundleID else {
            return globalConfig
        }
        let norm = PointerAppProfile.normalizeBundleID(raw)
        guard !norm.isEmpty else {
            return globalConfig
        }
        if excludedNormalizedBundleIDs.contains(norm) {
            return excludedConfig
        }
        if let profileConfig = profilesByNormalizedBundleID[norm] {
            return profileConfig
        }
        return globalConfig
    }
}

// MARK: - Pure Scroll Evaluation

public enum PointerScrollEvaluator {
    /// `isContinuous == false`(외장 휠 마우스)만 실효 설정에 따라 변환하고,
    /// 트랙패드(`isContinuous == true`) 및 제외 앱은 원형을 유지한다.
    public static func transformScrollDelta(
        isContinuous: Bool,
        deltaY: Double,
        deltaX: Double,
        effective: EffectivePointerConfig
    ) -> ScrollTransformResult {
        guard !isContinuous else {
            return ScrollTransformResult(
                isExternalWheel: false,
                shouldModify: false,
                deltaY: deltaY,
                deltaX: deltaX
            )
        }
        if effective.isExcluded {
            return ScrollTransformResult(
                isExternalWheel: true,
                shouldModify: false,
                deltaY: deltaY,
                deltaX: deltaX
            )
        }
        let outY = effective.reverseExternalMouseWheel ? -deltaY : deltaY
        let outX = effective.reverseHorizontalWheel ? -deltaX : deltaX
        let modified = effective.reverseExternalMouseWheel
            || effective.reverseHorizontalWheel
            || effective.smoothScrollEnabled
        return ScrollTransformResult(
            isExternalWheel: true,
            shouldModify: modified,
            deltaY: outY,
            deltaX: outX
        )
    }
}
