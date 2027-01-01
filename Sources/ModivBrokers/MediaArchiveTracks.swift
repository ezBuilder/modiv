import AVFoundation
import CoreMedia
import Foundation

// MARK: - Media Track Selection Models & Pure Logic (Round 79)

public enum MediaTrackKind: String, Codable, Sendable, Equatable, CaseIterable {
    case audio
    case subtitle
}

public enum MediaOutputContainer: String, Codable, Sendable, Equatable, CaseIterable, Identifiable {
    case mp4, mov, m4a
    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var supportsSubtitles: Bool {
        self != .m4a
    }

    public static func from(fileExtension raw: String) -> MediaOutputContainer? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "mp4", "m4v": return .mp4
        case "mov", "qt": return .mov
        case "m4a": return .m4a
        default: return nil
        }
    }

    public static func from(avFileType: AVFileType) -> MediaOutputContainer {
        switch avFileType {
        case .m4a: return .m4a
        case .mov: return .mov
        default: return .mp4
        }
    }
}

public struct MediaTrackDescriptor: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let kind: MediaTrackKind
    public let trackID: Int32?
    public let displayName: String
    public let languageCode: String?
    public let extendedLanguageTag: String?
    public let isDefault: Bool
    public let isForced: Bool

    public init(
        id: String, kind: MediaTrackKind, trackID: Int32? = nil,
        displayName: String, languageCode: String? = nil,
        extendedLanguageTag: String? = nil, isDefault: Bool = false, isForced: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.trackID = trackID
        self.displayName = displayName
        self.languageCode = languageCode
        self.extendedLanguageTag = extendedLanguageTag
        self.isDefault = isDefault
        self.isForced = isForced
    }

    public var labelForDisplay: String {
        MediaTrackPlanner.formatTrackLabel(
            displayName: displayName, languageCode: languageCode,
            extendedLanguageTag: extendedLanguageTag, fallbackIndex: 0, kind: kind
        )
    }
}

public struct MediaAssetTrackInventory: Sendable, Equatable {
    public let url: URL
    public let audioTracks: [MediaTrackDescriptor]
    public let subtitleTracks: [MediaTrackDescriptor]

    public init(url: URL, audioTracks: [MediaTrackDescriptor] = [], subtitleTracks: [MediaTrackDescriptor] = []) {
        self.url = url.standardizedFileURL
        self.audioTracks = audioTracks
        self.subtitleTracks = subtitleTracks
    }

    public var hasMultipleAudioTracks: Bool { audioTracks.count > 1 }
    public var hasSubtitleTracks: Bool { !subtitleTracks.isEmpty }
    public var isEmpty: Bool { audioTracks.isEmpty && subtitleTracks.isEmpty }
}

public struct MediaTrackSelection: Codable, Sendable, Equatable {
    /// `nil` preserves existing default export behavior (keep all tracks as-is).
    public var keepAudioTrackIDs: Set<String>?
    /// `nil` preserves existing default export behavior (keep all tracks as-is).
    public var keepSubtitleTrackIDs: Set<String>?

    public init(keepAudioTrackIDs: Set<String>? = nil, keepSubtitleTrackIDs: Set<String>? = nil) {
        self.keepAudioTrackIDs = keepAudioTrackIDs
        self.keepSubtitleTrackIDs = keepSubtitleTrackIDs
    }

    public static let keepDefault = MediaTrackSelection()
    public var isDefault: Bool { keepAudioTrackIDs == nil && keepSubtitleTrackIDs == nil }
}

public enum MediaTrackSubtitleWarning: Sendable, Equatable {
    case containerDoesNotSupportSubtitles(container: MediaOutputContainer, selectedCount: Int)
}

public struct MediaTrackValidationResult: Sendable, Equatable {
    public let shouldBlock: Bool
    public let subtitleWarning: MediaTrackSubtitleWarning?
    public let droppedSubtitleCount: Int
    public let isExplicitAudioMute: Bool
}

public enum MediaTrackPlanner {
    public static func normalizedLanguageCode(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let lower = trimmed.lowercased()
        return (lower == "und" || lower == "undetermined") ? nil : lower
    }

    public static func formatTrackLabel(
        displayName: String?, languageCode: String?, extendedLanguageTag: String?,
        fallbackIndex: Int, kind: MediaTrackKind
    ) -> String {
        let cleanName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lang = normalizedLanguageCode(extendedLanguageTag) ?? normalizedLanguageCode(languageCode)
        if !cleanName.isEmpty {
            if let lang, !cleanName.lowercased().contains(lang) { return "\(cleanName) (\(lang))" }
            return cleanName
        }
        let base = kind == .audio ? "Audio" : "Subtitle"
        let idx = fallbackIndex > 0 ? " \(fallbackIndex)" : ""
        if let lang { return "\(base)\(idx) (\(lang))" }
        return "\(base)\(idx)"
    }

    public static func resolveKeptTracks(
        from inventory: [MediaTrackDescriptor], selectedIDs: Set<String>?
    ) -> [MediaTrackDescriptor] {
        guard let selectedIDs else { return inventory }
        return inventory.filter { selectedIDs.contains($0.id) }
    }

    public static func resolveAudioTracks(
        from inventory: MediaAssetTrackInventory, selection: MediaTrackSelection
    ) -> [MediaTrackDescriptor] {
        resolveKeptTracks(from: inventory.audioTracks, selectedIDs: selection.keepAudioTrackIDs)
    }

    public static func resolveSubtitleTracks(
        from inventory: MediaAssetTrackInventory, selection: MediaTrackSelection
    ) -> [MediaTrackDescriptor] {
        resolveKeptTracks(from: inventory.subtitleTracks, selectedIDs: selection.keepSubtitleTrackIDs)
    }

    public static func subtitleCompatibilityWarning(
        container: MediaOutputContainer, inventory: MediaAssetTrackInventory, selection: MediaTrackSelection
    ) -> MediaTrackSubtitleWarning? {
        guard !container.supportsSubtitles else { return nil }
        let keptSubs = resolveSubtitleTracks(from: inventory, selection: selection)
        guard !keptSubs.isEmpty else { return nil }
        return .containerDoesNotSupportSubtitles(container: container, selectedCount: keptSubs.count)
    }

    public static func validateTrackSelection(
        selection: MediaTrackSelection, inventory: MediaAssetTrackInventory, container: MediaOutputContainer
    ) -> MediaTrackValidationResult {
        let keptSubs = resolveSubtitleTracks(from: inventory, selection: selection)
        let warning = subtitleCompatibilityWarning(container: container, inventory: inventory, selection: selection)
        let subtitleBlocked = !container.supportsSubtitles && selection.keepSubtitleTrackIDs != nil && !keptSubs.isEmpty
        let isExplicitAudioMute = (selection.keepAudioTrackIDs?.isEmpty == true) && !inventory.audioTracks.isEmpty
        let audioBlocked = (container == .m4a) && isExplicitAudioMute
        return MediaTrackValidationResult(
            shouldBlock: subtitleBlocked || audioBlocked,
            subtitleWarning: warning,
            droppedSubtitleCount: warning == nil ? 0 : keptSubs.count,
            isExplicitAudioMute: isExplicitAudioMute
        )
    }

    /// Reads tracks from AVFoundation media selection groups first, falling back to `AVAssetTrack`.
    public static func inspectInventory(asset: AVURLAsset, url: URL) -> MediaAssetTrackInventory {
        MediaAssetTrackInventory(
            url: url,
            audioTracks: extractTracks(from: asset, characteristic: .audible, mediaTypes: [.audio], kind: .audio),
            subtitleTracks: extractTracks(from: asset, characteristic: .legible, mediaTypes: [.subtitle, .closedCaption, .text], kind: .subtitle)
        )
    }

    private static func extractTracks(
        from asset: AVURLAsset, characteristic: AVMediaCharacteristic,
        mediaTypes: [AVMediaType], kind: MediaTrackKind
    ) -> [MediaTrackDescriptor] {
        let avTracks = mediaTypes.flatMap { asset.tracks(withMediaType: $0) }
        if let group = asset.mediaSelectionGroup(forMediaCharacteristic: characteristic), !group.options.isEmpty {
            var matchedIDs = Set<CMPersistentTrackID>()
            let defaultOpt = group.defaultOption
            return group.options.enumerated().map { idx, option in
                let matched = avTracks.first { track in
                    if matchedIDs.contains(track.trackID) { return false }
                    if let o = option.extendedLanguageTag, let t = track.extendedLanguageTag,
                       o.caseInsensitiveCompare(t) == .orderedSame { return true }
                    if let o = option.locale?.language.languageCode?.identifier, let t = track.languageCode,
                       o.caseInsensitiveCompare(t) == .orderedSame { return true }
                    return false
                } ?? (avTracks.count == group.options.count && idx < avTracks.count ? avTracks[idx] : nil)
                if let matched { matchedIDs.insert(matched.trackID) }
                let lang = normalizedLanguageCode(option.locale?.language.languageCode?.identifier ?? matched?.languageCode)
                let tag = normalizedLanguageCode(option.extendedLanguageTag ?? matched?.extendedLanguageTag)
                let rawName = option.displayName(with: Locale.current)
                let id = matched.map { "\(kind.rawValue):\($0.trackID)" } ?? "\(kind.rawValue):opt:\(idx):\(tag ?? lang ?? "und")"
                return MediaTrackDescriptor(
                    id: id, kind: kind, trackID: matched?.trackID,
                    displayName: rawName.isEmpty ? formatTrackLabel(displayName: nil, languageCode: lang, extendedLanguageTag: tag, fallbackIndex: idx + 1, kind: kind) : rawName,
                    languageCode: lang, extendedLanguageTag: tag,
                    isDefault: option == defaultOpt,
                    isForced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
                )
            }
        }
        return avTracks.enumerated().map { idx, track in
            let lang = normalizedLanguageCode(track.languageCode)
            let tag = normalizedLanguageCode(track.extendedLanguageTag)
            return MediaTrackDescriptor(
                id: "\(kind.rawValue):\(track.trackID)", kind: kind, trackID: track.trackID,
                displayName: formatTrackLabel(displayName: nil, languageCode: lang, extendedLanguageTag: tag, fallbackIndex: idx + 1, kind: kind),
                languageCode: lang, extendedLanguageTag: tag, isDefault: idx == 0, isForced: false
            )
        }
    }

    public static func resolveSelectedAudioAVTracks(
        in asset: AVURLAsset, url: URL, selection: MediaTrackSelection
    ) -> [AVAssetTrack] {
        let allAudio = asset.tracks(withMediaType: .audio)
        guard let selectedIDs = selection.keepAudioTrackIDs else { return allAudio }
        let allowed = Set(inspectInventory(asset: asset, url: url).audioTracks.filter { selectedIDs.contains($0.id) }.compactMap(\.trackID))
        return allAudio.filter { allowed.contains($0.trackID) }
    }

    public static func buildFilteredComposition(
        asset: AVURLAsset, url: URL, includeVideo: Bool, selection: MediaTrackSelection
    ) -> AVMutableComposition? {
        let duration = asset.duration
        guard duration.isValid && CMTimeGetSeconds(duration) > 0 else { return nil }
        let range = CMTimeRange(start: .zero, duration: duration)
        let composition = AVMutableComposition()
        let inventory = inspectInventory(asset: asset, url: url)

        if includeVideo {
            for src in asset.tracks(withMediaType: .video) {
                guard let dst = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try? dst.insertTimeRange(range, of: src, at: .zero)
                dst.preferredTransform = src.preferredTransform
            }
        }

        let audioToKeep: [AVAssetTrack]
        if let selectedAudio = selection.keepAudioTrackIDs {
            let allowed = Set(inventory.audioTracks.filter { selectedAudio.contains($0.id) }.compactMap(\.trackID))
            audioToKeep = asset.tracks(withMediaType: .audio).filter { allowed.contains($0.trackID) }
        } else {
            audioToKeep = asset.tracks(withMediaType: .audio)
        }
        for src in audioToKeep {
            guard let dst = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try? dst.insertTimeRange(range, of: src, at: .zero)
            dst.languageCode = src.languageCode
            dst.extendedLanguageTag = src.extendedLanguageTag
        }

        if includeVideo {
            let allSubs = [AVMediaType.subtitle, .closedCaption, .text].flatMap { asset.tracks(withMediaType: $0) }
            let subsToKeep: [AVAssetTrack]
            if let selectedSubs = selection.keepSubtitleTrackIDs {
                let allowed = Set(inventory.subtitleTracks.filter { selectedSubs.contains($0.id) }.compactMap(\.trackID))
                subsToKeep = allSubs.filter { allowed.contains($0.trackID) }
            } else {
                subsToKeep = allSubs
            }
            for src in subsToKeep {
                guard let dst = composition.addMutableTrack(withMediaType: src.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try? dst.insertTimeRange(range, of: src, at: .zero)
                dst.languageCode = src.languageCode
                dst.extendedLanguageTag = src.extendedLanguageTag
            }
        }
        return composition
    }
}
