import Foundation

/// Persisted configuration for hiding unused output and input devices from Audio lists.
public struct AudioHiddenDevicesConfig: Codable, Sendable, Equatable {
    public var hiddenOutputUIDs: [String]
    public var hiddenInputUIDs: [String]

    public static let empty = AudioHiddenDevicesConfig()

    public init(hiddenOutputUIDs: [String] = [], hiddenInputUIDs: [String] = []) {
        self.hiddenOutputUIDs = Self.normalizeUIDs(hiddenOutputUIDs)
        self.hiddenInputUIDs = Self.normalizeUIDs(hiddenInputUIDs)
    }

    private enum CodingKeys: String, CodingKey {
        case hiddenOutputUIDs
        case hiddenInputUIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOutputs = try container.decodeIfPresent([String].self, forKey: .hiddenOutputUIDs) ?? []
        let rawInputs = try container.decodeIfPresent([String].self, forKey: .hiddenInputUIDs) ?? []
        self.init(hiddenOutputUIDs: rawOutputs, hiddenInputUIDs: rawInputs)
    }

    public static func normalizeUIDs(_ uids: [String]) -> [String] {
        let cleaned = uids.compactMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return Array(Set(cleaned)).sorted()
    }

    public static func decodeCompatible(from raw: String?) -> AudioHiddenDevicesConfig {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(AudioHiddenDevicesConfig.self, from: data) else {
            return .empty
        }
        return decoded
    }

    public func encodedJSONString() -> String? {
        let normalized = AudioHiddenDevicesConfig(
            hiddenOutputUIDs: hiddenOutputUIDs,
            hiddenInputUIDs: hiddenInputUIDs
        )
        guard let data = try? JSONEncoder().encode(normalized) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func hiddenUIDs(isInput: Bool) -> [String] {
        isInput ? hiddenInputUIDs : hiddenOutputUIDs
    }

    public func isHidden(uid: String, isInput: Bool) -> Bool {
        let trimmed = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return hiddenUIDs(isInput: isInput).contains(trimmed)
    }

    public mutating func setHidden(_ hidden: Bool, uid: String, isInput: Bool) {
        let trimmed = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var list = hiddenUIDs(isInput: isInput)
        if hidden {
            list.append(trimmed)
            list = Self.normalizeUIDs(list)
        } else {
            list.removeAll { $0 == trimmed }
        }

        if isInput {
            hiddenInputUIDs = list
        } else {
            hiddenOutputUIDs = list
        }
    }

    public var totalHiddenCount: Int {
        hiddenOutputUIDs.count + hiddenInputUIDs.count
    }

    public var isEmpty: Bool {
        hiddenOutputUIDs.isEmpty && hiddenInputUIDs.isEmpty
    }
}

/// Pure filtering and state-transition helpers for hiding Audio output/input devices.
public enum AudioHiddenDevicesFilter {
    public enum ToggleOutcome: Equatable, Sendable {
        case hidden
        case shown
        case blockedCurrentDevice
        case invalidUID
    }

    public static func isActiveDevice(_ device: AudioDeviceInfo, isInput: Bool) -> Bool {
        isInput ? device.isDefaultInput : device.isDefaultOutput
    }

    public static func canHide(device: AudioDeviceInfo, isInput: Bool) -> Bool {
        let trimmedUID = device.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUID.isEmpty else { return false }
        return !isActiveDevice(device, isInput: isInput)
    }

    /// Returns devices in the requested direction, excluding hidden devices except the active default device.
    public static func visibleDevices(
        from devices: [AudioDeviceInfo],
        config: AudioHiddenDevicesConfig,
        isInput: Bool
    ) -> [AudioDeviceInfo] {
        devices.filter { device in
            let matchesDirection = isInput ? device.isInput : device.isOutput
            guard matchesDirection else { return false }
            if isActiveDevice(device, isInput: isInput) {
                return true
            }
            return !config.isHidden(uid: device.uid, isInput: isInput)
        }
    }

    /// Returns currently connected non-active devices that are hidden for the requested direction.
    public static func hiddenConnectedDevices(
        from devices: [AudioDeviceInfo],
        config: AudioHiddenDevicesConfig,
        isInput: Bool
    ) -> [AudioDeviceInfo] {
        devices.filter { device in
            let matchesDirection = isInput ? device.isInput : device.isOutput
            guard matchesDirection else { return false }
            if isActiveDevice(device, isInput: isInput) {
                return false
            }
            return config.isHidden(uid: device.uid, isInput: isInput)
        }
    }

    /// Returns saved hidden UIDs for devices that are not currently connected in the requested direction.
    public static func disconnectedHiddenUIDs(
        from devices: [AudioDeviceInfo],
        config: AudioHiddenDevicesConfig,
        isInput: Bool
    ) -> [String] {
        let connectedUIDs = Set(
            devices
                .filter { isInput ? $0.isInput : $0.isOutput }
                .map { $0.uid.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        return config.hiddenUIDs(isInput: isInput).filter { !connectedUIDs.contains($0) }
    }

    /// Toggles visibility for a device while preventing the currently active device from being hidden.
    @discardableResult
    public static func toggle(
        device: AudioDeviceInfo,
        isInput: Bool,
        config: inout AudioHiddenDevicesConfig
    ) -> ToggleOutcome {
        let trimmedUID = device.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUID.isEmpty else {
            return .invalidUID
        }

        if config.isHidden(uid: trimmedUID, isInput: isInput) {
            config.setHidden(false, uid: trimmedUID, isInput: isInput)
            return .shown
        }

        guard !isActiveDevice(device, isInput: isInput) else {
            return .blockedCurrentDevice
        }

        config.setHidden(true, uid: trimmedUID, isInput: isInput)
        return .hidden
    }

    @discardableResult
    public static func unhide(
        uid: String,
        isInput: Bool,
        config: inout AudioHiddenDevicesConfig
    ) -> Bool {
        guard config.isHidden(uid: uid, isInput: isInput) else {
            return false
        }
        config.setHidden(false, uid: uid, isInput: isInput)
        return true
    }

    public static func unhideAll(config: inout AudioHiddenDevicesConfig) {
        config = .empty
    }
}
