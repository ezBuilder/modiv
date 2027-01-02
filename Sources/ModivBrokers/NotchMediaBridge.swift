import AppKit
import Foundation

// MARK: - Hybrid Media Provider (Apple Events First + Safe Fallback)

/// Abstraction over media state/commands so unit tests can verify priority & fallback deterministically.
public protocol NotchMediaProvider: Sendable {
    var sourceTag: String { get }
    func fetchNowPlaying() -> NotchMediaSnapshot?
    func sendCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool
}

/// Priority 1: Public Apple Events for Apple Music and Spotify.
/// Rationale: macOS 15.4+ `mediaremoted` enforces private entitlements
/// (`com.apple.mediaremote.now-playing-read-access`) so third-party apps cannot read
/// `MRMediaRemoteGetNowPlayingInfo` directly. Public Apple Events + DistributedNotificationCenter
/// (`com.apple.Music.playerInfo`, `com.spotify.client.PlaybackStateChanged`) provide a stable,
/// zero-polling replacement without spawning external perl/helper processes.
public final class AppleEventsMediaProvider: NotchMediaProvider, @unchecked Sendable {
    public let sourceTag = "apple_events"

    private let players: [(bundleID: String, appName: String)] = [
        ("com.apple.Music", "Music"),
        ("com.spotify.client", "Spotify")
    ]

    public init() {}

    public func fetchNowPlaying() -> NotchMediaSnapshot? {
        for player in players {
            guard NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first != nil else {
                continue
            }
            let artworkLine = (player.bundleID == "com.spotify.client")
                ? """
                set tArtURL to ""
                try
                    set tArtURL to artwork url of current track
                end try
                """
                : """
                set tArtURL to ""
                """
            let src = """
            tell application "\(player.appName)"
                if player state is playing or player state is paused then
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tPlaying to (player state is playing)
                    set tDuration to 0
                    set tPos to 0
                    try
                        set tDuration to duration of current track
                        set tPos to player position
                    end try
                    \(artworkLine)
                    return tName & "||" & tArtist & "||" & tAlbum & "||" & (tPlaying as string) & "||" & (tDuration as string) & "||" & (tPos as string) & "||" & tArtURL
                end if
            end tell
            """
            if let script = NSAppleScript(source: src) {
                var err: NSDictionary?
                let result = script.executeAndReturnError(&err)
                if err == nil, let raw = result.stringValue, !raw.isEmpty {
                    let parts = raw.components(separatedBy: "||")
                    if parts.count >= 4 {
                        let rawDuration = parts.count >= 5 ? (Double(parts[4]) ?? 0) : 0
                        // Spotify reports duration in milliseconds; Music reports in seconds.
                        let duration = (player.bundleID == "com.spotify.client" && rawDuration > 10_000)
                            ? (rawDuration / 1000.0)
                            : rawDuration
                        let elapsed = parts.count >= 6 ? (Double(parts[5]) ?? 0) : 0
                        let artURLRaw = parts.count >= 7 ? parts[6].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                        let artData: Data? = (player.bundleID == "com.apple.Music")
                            ? fetchMusicArtworkData()
                            : nil
                        return NotchMediaSnapshot(
                            title: parts[0],
                            artist: parts[1],
                            album: parts[2],
                            isPlaying: parts[3].lowercased() == "true",
                            bundleID: player.bundleID,
                            duration: max(0, duration),
                            elapsed: max(0, elapsed),
                            source: sourceTag,
                            artworkData: artData,
                            artworkURL: artURLRaw.isEmpty ? nil : artURLRaw
                        )
                    }
                }
            }
        }
        return nil
    }

    private func fetchMusicArtworkData() -> Data? {
        let src = """
        tell application "Music"
            if (count of artworks of current track) > 0 then
                return raw data of artwork 1 of current track
            end if
        end tell
        """
        guard let script = NSAppleScript(source: src) else { return nil }
        var err: NSDictionary?
        let desc = script.executeAndReturnError(&err)
        guard err == nil else { return nil }
        let data = desc.data
        return data.isEmpty ? nil : data
    }

    public func sendCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
        let verb: String
        switch command {
        case .play: verb = "play"
        case .pause: verb = "pause"
        case .togglePlayPause: verb = "playpause"
        case .stop: verb = "stop"
        case .nextTrack: verb = "next track"
        case .previousTrack: verb = "previous track"
        }
        for player in players where NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).first != nil {
            let src = "tell application \"\(player.appName)\" to \(verb)"
            if let script = NSAppleScript(source: src) {
                var err: NSDictionary?
                script.executeAndReturnError(&err)
                if err == nil { return true }
            }
        }
        return false
    }
}

/// Priority 2: Safe fallback via `PrivateAPIGuards` (gracefully degrades on macOS 15.4+ without crashing).
public final class PrivateGuardMediaProvider: NotchMediaProvider, @unchecked Sendable {
    public let sourceTag = "mediaremote_fallback"

    public init() {}

    public func fetchNowPlaying() -> NotchMediaSnapshot? {
        guard let info = PrivateAPIGuards.shared.fetchNowPlaying(timeoutSeconds: 0.12),
              !info.title.isEmpty else {
            return nil
        }
        return NotchMediaSnapshot(
            title: info.title,
            artist: info.artist,
            album: info.album,
            isPlaying: info.isPlaying,
            bundleID: info.bundleID,
            duration: info.duration,
            elapsed: info.elapsed,
            source: info.source
        )
    }

    public func sendCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
        PrivateAPIGuards.shared.sendMediaCommand(command)
    }
}

/// On-demand hybrid media bridge:
/// - Queries public Apple Events first (macOS 15.4+ safe), then falls back to `PrivateAPIGuards`.
/// - Throttles repeated queries within `minRefreshInterval` to keep idle CPU near 0%.
public final class NotchMediaBridge: @unchecked Sendable {
    public static let shared = NotchMediaBridge()

    private let lock = NSLock()
    private let primary: any NotchMediaProvider
    private let fallback: any NotchMediaProvider
    private let minRefreshInterval: TimeInterval
    private var cachedSnapshot: NotchMediaSnapshot = NotchMediaSnapshot()
    private var lastRefreshTime: TimeInterval = 0

    public init(
        primary: any NotchMediaProvider = AppleEventsMediaProvider(),
        fallback: any NotchMediaProvider = PrivateGuardMediaProvider(),
        minRefreshInterval: TimeInterval = 0.8
    ) {
        self.primary = primary
        self.fallback = fallback
        self.minRefreshInterval = max(0, minRefreshInterval)
    }

    public func fetchNowPlaying(force: Bool = false, now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> NotchMediaSnapshot {
        lock.lock()
        if !force && lastRefreshTime > 0 && (now - lastRefreshTime) < minRefreshInterval {
            let cached = cachedSnapshot
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved: NotchMediaSnapshot
        if let primarySnap = primary.fetchNowPlaying(), primarySnap.hasTrack {
            resolved = primarySnap
        } else if let fallbackSnap = fallback.fetchNowPlaying(), fallbackSnap.hasTrack {
            resolved = fallbackSnap
        } else {
            resolved = NotchMediaSnapshot()
        }

        lock.lock()
        cachedSnapshot = resolved
        lastRefreshTime = now
        lock.unlock()
        return resolved
    }

    @discardableResult
    public func sendCommand(_ command: PrivateAPIGuards.MediaRemoteCommand) -> Bool {
        let ok = primary.sendCommand(command) || fallback.sendCommand(command)
        if ok {
            lock.lock()
            lastRefreshTime = 0
            lock.unlock()
        }
        return ok
    }

    public func invalidateCache() {
        lock.lock()
        lastRefreshTime = 0
        lock.unlock()
    }

    /// Starts event-driven DistributedNotificationCenter observers for Apple Music and Spotify
    /// so track changes update immediately with 0% background polling CPU.
    public func startObservingPlayerNotifications(onChange: @escaping @Sendable () -> Void) -> [NSObjectProtocol] {
        let names: [Notification.Name] = [
            Notification.Name("com.apple.Music.playerInfo"),
            Notification.Name("com.spotify.client.PlaybackStateChanged")
        ]
        let center = DistributedNotificationCenter.default()
        return names.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.invalidateCache()
                onChange()
            }
        }
    }

    public func stopObservingPlayerNotifications(_ tokens: [NSObjectProtocol]) {
        let center = DistributedNotificationCenter.default()
        for token in tokens {
            center.removeObserver(token)
        }
    }
}
