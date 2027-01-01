import CoreAudio
import Foundation

// MARK: - Multi-Output Group Models

public enum MultiOutputDeactivationReason: Equatable, Sendable {
    case manual
    case deviceDisconnected(missingUIDs: [String])
    case appTermination
    case fallbackOnFailure
}

public enum MultiOutputError: Error, Equatable, Sendable {
    case requiresTwoDevices
    case containsAggregateDevice
    case missingSelectedDevice(String)
    case aggregateCreationFailed(Int32)
    case defaultSwitchFailed
}

public struct MultiOutputGroupSession: Codable, Equatable, Sendable {
    public let aggregateDeviceID: UInt32
    public let aggregateDeviceUID: String
    public let groupName: String
    public let memberUIDs: [String]
    public let masterUID: String
    public let previousDefaultOutputUID: String?
    public let createdAt: Date

    public init(
        aggregateDeviceID: UInt32,
        aggregateDeviceUID: String,
        groupName: String,
        memberUIDs: [String],
        masterUID: String,
        previousDefaultOutputUID: String?,
        createdAt: Date = Date()
    ) {
        self.aggregateDeviceID = aggregateDeviceID
        self.aggregateDeviceUID = aggregateDeviceUID
        self.groupName = groupName
        self.memberUIDs = memberUIDs
        self.masterUID = masterUID
        self.previousDefaultOutputUID = previousDefaultOutputUID
        self.createdAt = createdAt
    }
}

public protocol MultiOutputAudioBackend: AnyObject, Sendable {
    func listOutputDevices() -> [AudioDeviceInfo]
    func currentDefaultOutputDevice() -> AudioDeviceInfo?
    func setDefaultOutputDevice(id: AudioDeviceID) -> Bool
    func createAggregateDevice(description: [String: Any]) -> Result<AudioDeviceID, MultiOutputError>
    func destroyAggregateDevice(id: AudioDeviceID) -> Bool
}

// MARK: - Live CoreAudio Backend

public final class CoreAudioMultiOutputBackend: MultiOutputAudioBackend, @unchecked Sendable {
    private let audioBroker: AudioBroker

    public init(audioBroker: AudioBroker = .shared) {
        self.audioBroker = audioBroker
    }

    public func listOutputDevices() -> [AudioDeviceInfo] {
        audioBroker.listDevices().filter { $0.isOutput }
    }

    public func currentDefaultOutputDevice() -> AudioDeviceInfo? {
        let defaultID = audioBroker.defaultDeviceID(isInput: false)
        return audioBroker.listDevices().first { $0.id == defaultID }
    }

    public func setDefaultOutputDevice(id: AudioDeviceID) -> Bool {
        audioBroker.setDefaultDevice(id, isInput: false)
    }

    public func createAggregateDevice(description: [String: Any]) -> Result<AudioDeviceID, MultiOutputError> {
        var devID: AudioDeviceID = 0
        let err = AudioHardwareCreateAggregateDevice(description as CFDictionary, &devID)
        guard err == noErr, devID != 0 else {
            return .failure(.aggregateCreationFailed(err))
        }
        return .success(devID)
    }

    public func destroyAggregateDevice(id: AudioDeviceID) -> Bool {
        guard id != 0 else { return true }
        return AudioHardwareDestroyAggregateDevice(id) == noErr
    }
}

// MARK: - Multi-Output Group Manager

/// Manages CoreAudio stacked (multi-output) aggregate devices so two or more outputs
/// play simultaneously. Automatically restores the original default output device and
/// destroys the temporary aggregate device on manual deactivation, device disconnect,
/// or app termination (teardown / deinit).
public final class AudioMultiOutputManager: @unchecked Sendable {
    public static let shared = AudioMultiOutputManager()
    public static let aggregateUIDPrefix = "app.ezbuilder.modiv.multioutput."
    public static let deviceObserverID = "audio.multi_output.monitor"

    private let backend: MultiOutputAudioBackend
    private let lock = NSLock()
    private var activeSession: MultiOutputGroupSession?
    private var onDeactivated: (@Sendable (MultiOutputDeactivationReason, String?) -> Void)?

    public init(backend: MultiOutputAudioBackend = CoreAudioMultiOutputBackend()) {
        self.backend = backend
    }

    deinit {
        teardown()
    }

    public var currentSession: MultiOutputGroupSession? {
        lock.lock()
        defer { lock.unlock() }
        return activeSession
    }

    public var isActive: Bool {
        currentSession != nil
    }

    /// Filters out temporary Modiv multi-output aggregate devices so users cannot nest them.
    public static func selectableOutputs(from devices: [AudioDeviceInfo]) -> [AudioDeviceInfo] {
        devices.filter { $0.isOutput && !$0.uid.hasPrefix(aggregateUIDPrefix) }
    }

    /// Builds a CoreAudio stacked multi-output device dictionary.
    /// Setting `kAudioAggregateDeviceIsStackedKey` to `1` mirrors audio to all sub-devices.
    public static func buildAggregateDescription(
        name: String,
        uid: String,
        orderedMemberUIDs: [String]
    ) -> [String: Any] {
        let masterUID = orderedMemberUIDs.first ?? ""
        let subDevices: [[String: Any]] = orderedMemberUIDs.enumerated().map { idx, devUID in
            [
                kAudioSubDeviceUIDKey: devUID,
                kAudioSubDeviceDriftCompensationKey: idx == 0 ? 0 : 1
            ]
        }
        return [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: false,
            kAudioAggregateDeviceIsStackedKey: 1,
            kAudioAggregateDeviceMainSubDeviceKey: masterUID,
            kAudioAggregateDeviceSubDeviceListKey: subDevices
        ]
    }

    /// Selects the safest output device to restore when deactivating a multi-output group.
    public static func pickRestoreDevice(
        previousUID: String?,
        memberUIDs: [String],
        connectedOutputs: [AudioDeviceInfo]
    ) -> AudioDeviceInfo? {
        let eligible = selectableOutputs(from: connectedOutputs)
        if let prev = previousUID,
           let match = eligible.first(where: { $0.uid == prev }) {
            return match
        }
        for uid in memberUIDs {
            if let match = eligible.first(where: { $0.uid == uid }) {
                return match
            }
        }
        return eligible.first
    }

    public func setDeactivationHandler(_ handler: (@Sendable (MultiOutputDeactivationReason, String?) -> Void)?) {
        lock.lock()
        onDeactivated = handler
        lock.unlock()
    }

    @discardableResult
    public func activateGroup(
        deviceUIDs: [String],
        groupName: String? = nil,
        registerDeviceObserver: Bool = true
    ) -> Result<MultiOutputGroupSession, MultiOutputError> {
        var seen = Set<String>()
        let uniqueUIDs = deviceUIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }

        guard uniqueUIDs.count >= 2 else {
            return .failure(.requiresTwoDevices)
        }
        if uniqueUIDs.contains(where: { $0.hasPrefix(Self.aggregateUIDPrefix) }) {
            return .failure(.containsAggregateDevice)
        }

        let connected = backend.listOutputDevices()
        let connectedByUID = Dictionary(uniqueKeysWithValues: connected.map { ($0.uid, $0) })
        for uid in uniqueUIDs where connectedByUID[uid] == nil {
            return .failure(.missingSelectedDevice(uid))
        }

        // Remember the original non-aggregate default output before tearing down any prior group.
        let priorSession = currentSession
        let currentDefault = backend.currentDefaultOutputDevice()
        let originalDefaultUID: String?
        if let priorSession {
            originalDefaultUID = priorSession.previousDefaultOutputUID
            _ = deactivateInternal(reason: .manual, notify: false, overrideRestoreUID: nil)
        } else if let currentDefault, !currentDefault.uid.hasPrefix(Self.aggregateUIDPrefix) {
            originalDefaultUID = currentDefault.uid
        } else {
            originalDefaultUID = nil
        }

        let masterUID = uniqueUIDs[0]
        let resolvedName: String
        if let groupName, !groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedName = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let names = uniqueUIDs.compactMap { connectedByUID[$0]?.name }.prefix(2)
            resolvedName = "Modiv Multi-Output (" + names.joined(separator: " + ") + ")"
        }
        let aggUID = Self.aggregateUIDPrefix + UUID().uuidString.prefix(8)
        let desc = Self.buildAggregateDescription(
            name: resolvedName,
            uid: aggUID,
            orderedMemberUIDs: uniqueUIDs
        )

        let aggID: AudioDeviceID
        switch backend.createAggregateDevice(description: desc) {
        case .success(let createdID):
            aggID = createdID
        case .failure(let err):
            return .failure(err)
        }

        guard backend.setDefaultOutputDevice(id: aggID) else {
            _ = backend.destroyAggregateDevice(id: aggID)
            if let origUID = originalDefaultUID,
               let origDev = backend.listOutputDevices().first(where: { $0.uid == origUID }) {
                _ = backend.setDefaultOutputDevice(id: origDev.id)
            }
            return .failure(.defaultSwitchFailed)
        }

        let session = MultiOutputGroupSession(
            aggregateDeviceID: aggID,
            aggregateDeviceUID: aggUID,
            groupName: resolvedName,
            memberUIDs: uniqueUIDs,
            masterUID: masterUID,
            previousDefaultOutputUID: originalDefaultUID
        )

        lock.lock()
        activeSession = session
        lock.unlock()

        if registerDeviceObserver {
            AudioBroker.shared.setDeviceListObserver(id: Self.deviceObserverID) { [weak self] in
                self?.handleDeviceListChanged()
            }
        }
        return .success(session)
    }

    @discardableResult
    public func deactivate(reason: MultiOutputDeactivationReason = .manual) -> String? {
        deactivateInternal(reason: reason, notify: true, overrideRestoreUID: nil)
    }

    /// Re-checks connected devices; if any member of the active multi-output group was removed,
    /// restores the original (or best remaining) output device and destroys the aggregate device.
    @discardableResult
    public func handleDeviceListChanged(connectedDevices: [AudioDeviceInfo]? = nil) -> Bool {
        lock.lock()
        guard let session = activeSession else {
            lock.unlock()
            return false
        }
        lock.unlock()

        let list = (connectedDevices ?? backend.listOutputDevices()).filter { $0.isOutput }
        let connectedUIDs = Set(list.map(\.uid))
        let missing = session.memberUIDs.filter { !connectedUIDs.contains($0) }
        guard !missing.isEmpty else {
            return false
        }

        _ = deactivateInternal(
            reason: .deviceDisconnected(missingUIDs: missing),
            notify: true,
            overrideRestoreUID: nil
        )
        return true
    }

    /// Removes any leftover Modiv multi-output aggregate devices left behind by an abnormal exit.
    @discardableResult
    public func cleanupOrphanedAggregateDevices() -> Int {
        let activeID = currentSession?.aggregateDeviceID
        var removed = 0
        for dev in backend.listOutputDevices() where dev.uid.hasPrefix(Self.aggregateUIDPrefix) {
            if dev.id == activeID { continue }
            if backend.destroyAggregateDevice(id: dev.id) {
                removed += 1
            }
        }
        return removed
    }

    public func teardown() {
        AudioBroker.shared.setDeviceListObserver(id: Self.deviceObserverID, handler: nil)
        _ = deactivateInternal(reason: .appTermination, notify: false, overrideRestoreUID: nil)
        _ = cleanupOrphanedAggregateDevices()
    }

    private func deactivateInternal(
        reason: MultiOutputDeactivationReason,
        notify: Bool,
        overrideRestoreUID: String?
    ) -> String? {
        lock.lock()
        guard let session = activeSession else {
            lock.unlock()
            return nil
        }
        activeSession = nil
        let handler = onDeactivated
        lock.unlock()

        let connected = backend.listOutputDevices()
        let restoreDev = Self.pickRestoreDevice(
            previousUID: overrideRestoreUID ?? session.previousDefaultOutputUID,
            memberUIDs: session.memberUIDs,
            connectedOutputs: connected
        )
        if let restoreDev {
            _ = backend.setDefaultOutputDevice(id: restoreDev.id)
        }
        _ = backend.destroyAggregateDevice(id: session.aggregateDeviceID)

        if case .appTermination = reason {
            // Keep observer teardown owned by caller.
        } else {
            AudioBroker.shared.setDeviceListObserver(id: Self.deviceObserverID, handler: nil)
        }

        if notify {
            handler?(reason, restoreDev?.name)
        }
        return restoreDev?.name
    }
}
