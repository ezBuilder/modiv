import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - MediaArchiveFlagshipModule (#23 Permute + Keka + Supercharge Replacement)

@MainActor
public struct MediaArchiveFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.mediaConvID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(MediaArchiveStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(MediaArchivePopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        L10n.t("mediaconv.menubar.summary", lang: AppLanguage.system.resolved())
    }

    public func estimatedMemoryBytes() -> UInt64 { MediaArchiveBroker.shared.estimatedMemoryBytes() }
    public func activate(host: PluginHost) {}
    public func suspend() {}
    public func teardown() {
        MediaConversionQueue.shared.cancelAll()
    }
}

private enum MediaArchiveTab: String, CaseIterable, Identifiable {
    case media
    case archive
    case tweaks

    var id: String { rawValue }
    var localizationKey: String {
        switch self {
        case .media: return "mediaconv.tab.media"
        case .archive: return "mediaconv.tab.archive"
        case .tweaks: return "mediaconv.tab.tweaks"
        }
    }
}

struct MediaArchiveStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var tab: MediaArchiveTab = .media
    @State private var targetFormat: MediaImageFormat = .jpeg
    @State private var quality: Double = 0.85
    @State private var stripExif: Bool = true
    @State private var videoPreset: VideoTranscodePreset = .hd720
    @State private var trimStartText: String = ""
    @State private var trimEndText: String = ""
    @State private var targetSizeMBText: String = ""
    @State private var trackInventory: MediaAssetTrackInventory? = nil
    @State private var selectedAudioTrackIDs: Set<String>? = nil
    @State private var selectedSubtitleTrackIDs: Set<String>? = nil
    @State private var splitRangesText: String = ""
    @State private var splitAudioOnly: Bool = false
    @State private var mergeClips: [URL] = []
    @State private var mergeAudioOnly: Bool = false
    @State private var archiveFormat: CleanArchiveFormat = .zipClean
    @State private var archivePassword: String = ""
    @State private var extractPassword: String = ""
    @State private var inspectedReport: ZipInspectionReport?
    @State private var tweaks: MacSuperchargeState = MediaArchiveBroker.shared.readCurrentTweaks()

    @State private var statusMessage: String = ""
    @State private var statusTone: StatusPill.Tone = .ok
    @State private var statusIcon: String = "checkmark.circle.fill"

    @State private var queueItems: [MediaQueueItem] = MediaConversionQueue.shared.items
    @State private var queueRunning: Bool = MediaConversionQueue.shared.isRunning
    @State private var isDropTargeted: Bool = false
    @State private var activeTaskLabel: String? = nil
    @State private var activeTaskProgress: Double? = nil
    @State private var activeCancelHandle: MediaExportCancellationToken? = nil
    @State private var detectedFFmpeg: FFmpegInstallation? = MediaArchiveFFmpeg.detectInstallation()

    private var isBusy: Bool { activeTaskLabel != nil }

    private var lang: ResolvedLanguage { appState.lang }
    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(MediaArchiveTab.allCases) { item in
                    let active = tab == item
                    Button { tab = item } label: {
                        Text(t(item.localizationKey))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(active ? .white : M.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(active ? M.primaryFill : M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if let workingLabel = activeTaskLabel {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(workingLabel)
                        .font(M.Fonts.label)
                        .foregroundStyle(M.accent)
                    if let pct = activeTaskProgress {
                        Text("\(Int((min(1, max(0, pct)) * 100).rounded()))%")
                            .font(M.Fonts.mono(11))
                            .foregroundStyle(M.accent)
                    }
                    Spacer()
                    if let cancelHandle = activeCancelHandle {
                        Button(t("mediaconv.ffmpeg.cancel")) {
                            cancelHandle.cancel()
                        }
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.inkSoft)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(M.accent.opacity(0.10), in: M.shape(10))
            } else if !statusMessage.isEmpty {
                StatusPill(label: statusMessage, icon: statusIcon, tone: statusTone)
            }

            ScrollView(.vertical, showsIndicators: false) {
                switch tab {
                case .media:
                    mediaSection
                case .archive:
                    archiveSection
                case .tweaks:
                    tweaksSection
                }
            }
        }
        .onAppear {
            tweaks = MediaArchiveBroker.shared.readCurrentTweaks()
            detectedFFmpeg = MediaArchiveFFmpeg.detectInstallation()
            MediaConversionQueue.shared.setStateObserver { items, running in
                DispatchQueue.main.async {
                    self.queueItems = items
                    self.queueRunning = running
                }
            }
        }
    }

    private func setStatus(_ message: String, tone: StatusPill.Tone, toast: Bool = true) {
        statusMessage = message
        statusTone = tone
        switch tone {
        case .ok: statusIcon = "checkmark.circle.fill"
        case .warn: statusIcon = "exclamationmark.triangle.fill"
        case .danger: statusIcon = "xmark.circle.fill"
        case .accent: statusIcon = "arrow.triangle.2.circlepath"
        case .neutral: statusIcon = "info.circle.fill"
        }
        if toast {
            appState.showToast(message)
        }
    }

    private func currentTrackSelection() -> MediaTrackSelection {
        MediaTrackSelection(
            keepAudioTrackIDs: selectedAudioTrackIDs,
            keepSubtitleTrackIDs: selectedSubtitleTrackIDs
        )
    }

    private func currentVideoOptions() -> VideoExportOptions {
        let startVal = Double(trimStartText.trimmingCharacters(in: .whitespacesAndNewlines))
        let endVal = Double(trimEndText.trimmingCharacters(in: .whitespacesAndNewlines))
        let targetVal = Double(targetSizeMBText.trimmingCharacters(in: .whitespacesAndNewlines))
        return VideoExportOptions(
            preset: videoPreset,
            trimStartSeconds: startVal,
            trimEndSeconds: endVal,
            targetSizeMB: targetVal,
            trackSelection: currentTrackSelection()
        )
    }

    private func clearTrackSelection() {
        trackInventory = nil
        selectedAudioTrackIDs = nil
        selectedSubtitleTrackIDs = nil
    }

    private func toggleTrack(_ track: MediaTrackDescriptor, in inventory: MediaAssetTrackInventory) {
        switch track.kind {
        case .audio:
            var current = selectedAudioTrackIDs ?? Set(inventory.audioTracks.map(\.id))
            if current.contains(track.id) {
                current.remove(track.id)
            } else {
                current.insert(track.id)
            }
            let allIDs = Set(inventory.audioTracks.map(\.id))
            selectedAudioTrackIDs = (current == allIDs) ? nil : current
        case .subtitle:
            var current = selectedSubtitleTrackIDs ?? Set(inventory.subtitleTracks.map(\.id))
            if current.contains(track.id) {
                current.remove(track.id)
            } else {
                current.insert(track.id)
            }
            let allIDs = Set(inventory.subtitleTracks.map(\.id))
            selectedSubtitleTrackIDs = (current == allIDs) ? nil : current
        }
    }

    private func isTrackSelected(_ track: MediaTrackDescriptor) -> Bool {
        switch track.kind {
        case .audio:
            guard let selected = selectedAudioTrackIDs else { return true }
            return selected.contains(track.id)
        case .subtitle:
            guard let selected = selectedSubtitleTrackIDs else { return true }
            return selected.contains(track.id)
        }
    }

    private func currentQueueConfig() -> MediaQueueJobConfig {
        MediaQueueJobConfig(
            imageFormat: targetFormat,
            imageQuality: quality,
            imageMaxDimension: nil,
            stripMetadata: stripExif,
            videoOptions: currentVideoOptions(),
            extractAudioOnlyForVideo: false
        )
    }

    private func warningSummary(_ warnings: [MediaArchiveWarning]) -> String? {
        for warn in warnings {
            switch warn {
            case .multiFrameDropped(let count):
                return tf("mediaconv.warn.multi_frame", count)
            case .targetSizeMissed(_, let actualBytes):
                return tf("mediaconv.warn.target_missed", M.formatBytes(actualBytes))
            case .renamedToAvoidOverwrite(_, let actualName):
                return tf("mediaconv.warn.renamed", actualName)
            case .subtitlesDroppedForContainer(let container, let count):
                return tf("mediaconv.warn.subtitles_dropped", container.uppercased(), count)
            }
        }
        return nil
    }

    // MARK: - Media Section

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: t("mediaconv.image.title"),
                icon: "photo.stack",
                tint: M.accent
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(MediaImageFormat.allCases) { fmt in
                            let active = targetFormat == fmt
                            Button { targetFormat = fmt } label: {
                                Text(fmt.fileExtension.uppercased())
                                    .font(M.Fonts.mono(11.5))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(active ? .white : M.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                    .background(active ? M.primaryFill : M.over, in: M.shape(9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack {
                        Text(t("mediaconv.image.quality")).font(M.Fonts.label).foregroundStyle(M.ink)
                        Slider(value: $quality, in: 0.3...1.0, step: 0.05).tint(M.accent)
                        Text("\(Int((quality * 100).rounded()))%").font(M.Fonts.metric).foregroundStyle(M.accent)
                    }
                    FlagshipToggleRow(
                        icon: "location.slash.fill",
                        title: t("mediaconv.image.strip_exif"),
                        subtitle: t("mediaconv.image.strip_exif_sub"),
                        isOn: $stripExif
                    )
                    Action("arrow.2.squarepath", t("mediaconv.image.choose_convert"), kind: .primary, expand: true) {
                        guard !isBusy else { return }
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.image]
                        if panel.runModal() == .OK, let url = panel.url {
                            let fmt = targetFormat
                            let q = quality
                            let strip = stripExif
                            let out = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)_conv.\(fmt.fileExtension)")
                            activeTaskLabel = t("mediaconv.status.image_working")
                            DispatchQueue.global(qos: .userInitiated).async {
                                let result = MediaArchiveBroker.shared.convertImageDetailed(
                                    inputURL: url,
                                    outputURL: out,
                                    format: fmt,
                                    quality: q,
                                    stripMetadata: strip
                                )
                                DispatchQueue.main.async {
                                    activeTaskLabel = nil
                                    switch result {
                                    case .success(let res):
                                        let base = tf("mediaconv.status.image_done", res.width, res.height, M.formatBytes(res.outputBytes))
                                        if let warn = warningSummary(res.warnings) {
                                            setStatus("\(base) · \(warn)", tone: .warn)
                                        } else {
                                            setStatus(base, tone: .ok)
                                        }
                                    case .failure(let err):
                                        setStatus(t(err.localizationKey), tone: .danger)
                                    }
                                }
                            }
                        }
                    }
                    .disabled(isBusy)
                }
            }

            FlagshipSectionCard(
                title: t("mediaconv.video.title"),
                icon: "film.stack",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(VideoTranscodePreset.allCases) { p in
                            let active = videoPreset == p
                            Button { videoPreset = p } label: {
                                Text(t(p.localizationKey))
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(active ? .white : M.ink)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 28)
                                    .background(active ? M.primaryFill : M.over, in: M.shape(8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        numericInputField(label: t("mediaconv.video.trim_start"), text: $trimStartText)
                        numericInputField(label: t("mediaconv.video.trim_end"), text: $trimEndText)
                        numericInputField(label: t("mediaconv.video.target_mb"), text: $targetSizeMBText)
                    }

                    trackSelectionPanel

                    HStack(spacing: 8) {
                        Action("video.badge.checkmark", t("mediaconv.video.transcode_mp4"), kind: .primary, expand: true) {
                            guard !isBusy else { return }
                            let selectedURL: URL?
                            if let loaded = trackInventory?.url {
                                selectedURL = loaded
                            } else {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.movie]
                                selectedURL = (panel.runModal() == .OK) ? panel.url : nil
                            }
                            if let url = selectedURL {
                                let out = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)_modiv.mp4")
                                let opts = currentVideoOptions()
                                activeTaskLabel = t("mediaconv.status.mp4_working")
                                MediaArchiveBroker.shared.transcodeVideoMP4Detailed(
                                    inputURL: url,
                                    outputURL: out,
                                    options: opts
                                ) { result in
                                    DispatchQueue.main.async {
                                        activeTaskLabel = nil
                                        switch result {
                                        case .success(let res):
                                            let base = tf("mediaconv.status.mp4_done", M.formatBytes(res.outputBytes))
                                            if let warn = warningSummary(res.warnings) {
                                                setStatus("\(base) · \(warn)", tone: .warn)
                                            } else {
                                                setStatus(base, tone: .ok)
                                            }
                                        case .failure(let err):
                                            setStatus(t(err.localizationKey), tone: .danger)
                                        }
                                    }
                                }
                            }
                        }
                        .disabled(isBusy)
                        Action("waveform", t("mediaconv.video.extract_m4a"), kind: .soft, expand: true) {
                            guard !isBusy else { return }
                            let selectedURL: URL?
                            if let loaded = trackInventory?.url {
                                selectedURL = loaded
                            } else {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.movie, .audio]
                                selectedURL = (panel.runModal() == .OK) ? panel.url : nil
                            }
                            if let url = selectedURL {
                                let opts = currentVideoOptions()
                                if let inventory = trackInventory, inventory.url == url.standardizedFileURL {
                                    let validation = MediaTrackPlanner.validateTrackSelection(
                                        selection: opts.trackSelection,
                                        inventory: inventory,
                                        container: .m4a
                                    )
                                    if validation.shouldBlock {
                                        if validation.subtitleWarning != nil {
                                            setStatus(tf("mediaconv.tracks.subtitle_container_block", "M4A"), tone: .warn)
                                        } else {
                                            setStatus(t("mediaconv.error.no_audio_track"), tone: .danger)
                                        }
                                        return
                                    }
                                }
                                // 원본이 .m4a여도 겹치지 않는 기본 출력 이름 사용 (Broker에서도 동일 파일 보호)
                                let out = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)_audio.m4a")
                                activeTaskLabel = t("mediaconv.status.m4a_working")
                                MediaArchiveBroker.shared.extractAudioM4ADetailed(
                                    inputURL: url,
                                    outputURL: out,
                                    options: opts
                                ) { result in
                                    DispatchQueue.main.async {
                                        activeTaskLabel = nil
                                        switch result {
                                        case .success(let res):
                                            let base = tf("mediaconv.status.m4a_done", M.formatBytes(res.outputBytes))
                                            if let warn = warningSummary(res.warnings) {
                                                setStatus("\(base) · \(warn)", tone: .warn)
                                            } else {
                                                setStatus(base, tone: .ok)
                                            }
                                        case .failure(let err):
                                            setStatus(t(err.localizationKey), tone: .danger)
                                        }
                                    }
                                }
                            }
                        }
                        .disabled(isBusy)
                    }

                    externalFFmpegSection
                }
            }

            splitSection
            mergeSection
            queueSection
        }
    }

    private var externalFFmpegSection: some View {
        let extraFormats = FFmpegOutputFormat.visibleFormats(detectedExecutablePath: detectedFFmpeg?.executablePath)
        return VStack(alignment: .leading, spacing: 6) {
            if let ffmpeg = detectedFFmpeg, !extraFormats.isEmpty {
                HStack(spacing: 6) {
                    Glyph("bolt.horizontal.circle", 12)
                        .foregroundStyle(M.accent)
                    Text(t("mediaconv.ffmpeg.title"))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.ink)
                    Spacer()
                    Text(tf("mediaconv.ffmpeg.detected", URL(fileURLWithPath: ffmpeg.executablePath).lastPathComponent))
                        .font(M.Fonts.mono(10.5))
                        .foregroundStyle(M.inkSoft)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    ForEach(extraFormats) { fmt in
                        Button {
                            startExternalFFmpegExport(format: fmt, executablePath: ffmpeg.executablePath)
                        } label: {
                            Text(t(fmt.localizationKey))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.ink)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                        .disabled(isBusy)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Glyph("info.circle", 12)
                        .foregroundStyle(M.inkSoft)
                    Text(t("mediaconv.ffmpeg.not_found_hint"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.inkSoft)
                }
            }
        }
        .padding(.top, 2)
    }

    private func startExternalFFmpegExport(format: FFmpegOutputFormat, executablePath: String) {
        guard !isBusy else { return }
        let selectedURL: URL?
        if let loaded = trackInventory?.url {
            selectedURL = loaded
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = format.requiresVideo ? [.movie] : [.movie, .audio]
            selectedURL = (panel.runModal() == .OK) ? panel.url : nil
        }
        guard let url = selectedURL else { return }
        let out = MediaArchiveFFmpeg.defaultOutputURL(for: url, format: format)
        let opts = currentVideoOptions()
        activeTaskLabel = tf("mediaconv.ffmpeg.working", format.displayName)
        activeTaskProgress = 0
        let cancelHandle = MediaArchiveBroker.shared.exportWithExternalFFmpegDetailed(
            executablePath: executablePath,
            inputURL: url,
            outputURL: out,
            format: format,
            options: opts,
            progress: { fraction in
                DispatchQueue.main.async {
                    activeTaskProgress = fraction
                }
            },
            completion: { result in
                DispatchQueue.main.async {
                    activeTaskLabel = nil
                    activeTaskProgress = nil
                    activeCancelHandle = nil
                    switch result {
                    case .success(let res):
                        let base = tf("mediaconv.ffmpeg.done", format.displayName, M.formatBytes(res.outputBytes))
                        if let warn = warningSummary(res.warnings) {
                            setStatus("\(base) · \(warn)", tone: .warn)
                        } else {
                            setStatus(base, tone: .ok)
                        }
                    case .failure(let err):
                        setStatus(t(err.localizationKey), tone: err == .cancelled ? .neutral : .danger)
                    }
                }
            }
        )
        activeCancelHandle = cancelHandle
    }

    private var trackSelectionPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Glyph("waveform.and.magnifyingglass", 12)
                    .foregroundStyle(M.accent)
                Text(t("mediaconv.tracks.title"))
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
                if trackInventory != nil {
                    Action("arrow.counterclockwise", t("mediaconv.tracks.clear_btn"), kind: .soft) {
                        clearTrackSelection()
                    }
                }
                Action("list.bullet.rectangle", t("mediaconv.tracks.inspect_btn"), kind: .soft) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.movie, .audio]
                    if panel.runModal() == .OK, let url = panel.url {
                        let inv = MediaArchiveBroker.shared.inspectMediaTracks(inputURL: url)
                        trackInventory = inv
                        selectedAudioTrackIDs = nil
                        selectedSubtitleTrackIDs = nil
                    }
                }
            }

            if let inventory = trackInventory {
                Text(tf("mediaconv.tracks.selected_file", inventory.url.lastPathComponent))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)

                trackGroupRow(
                    title: t("mediaconv.tracks.audio_label"),
                    emptyLabel: t("mediaconv.tracks.none_audio"),
                    tracks: inventory.audioTracks,
                    inventory: inventory
                )

                trackGroupRow(
                    title: t("mediaconv.tracks.subtitle_label"),
                    emptyLabel: t("mediaconv.tracks.none_subtitle"),
                    tracks: inventory.subtitleTracks,
                    inventory: inventory
                )

                let m4aValidation = MediaTrackPlanner.validateTrackSelection(
                    selection: currentTrackSelection(),
                    inventory: inventory,
                    container: .m4a
                )
                if case .containerDoesNotSupportSubtitles(_, let count) = m4aValidation.subtitleWarning {
                    StatusPill(
                        label: tf("mediaconv.tracks.subtitle_container_warn", "M4A", count),
                        icon: "exclamationmark.triangle.fill",
                        tone: .warn
                    )
                }
            } else {
                Text(t("mediaconv.tracks.default_hint"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.over, in: M.shape(10))
    }

    private func trackGroupRow(
        title: String,
        emptyLabel: String,
        tracks: [MediaTrackDescriptor],
        inventory: MediaAssetTrackInventory
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            if tracks.isEmpty {
                Text(emptyLabel)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub.opacity(0.8))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tracks) { track in
                        let selected = isTrackSelected(track)
                        Button {
                            toggleTrack(track, in: inventory)
                        } label: {
                            HStack(spacing: 6) {
                                Glyph(selected ? "checkmark.circle.fill" : "circle", 12)
                                    .foregroundStyle(selected ? M.accent : M.sub)
                                Text(track.labelForDisplay)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(selected ? M.ink : M.sub)
                                    .lineLimit(1)
                                Spacer()
                                if track.isDefault {
                                    Text(t("mediaconv.tracks.default_badge"))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(M.accent.opacity(0.12), in: Capsule())
                                }
                                if track.isForced {
                                    Text(t("mediaconv.tracks.forced_badge"))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.warn)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(M.warn.opacity(0.12), in: Capsule())
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(selected ? M.accent.opacity(0.10) : Color.clear, in: M.shape(7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func numericInputField(label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            TextField(t("mediaconv.video.optional_placeholder"), text: text)
                .textFieldStyle(.plain)
                .font(M.Fonts.mono(11.5))
                .foregroundStyle(M.ink)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(M.over, in: M.shape(8))
        }
        .frame(maxWidth: .infinity)
    }

    private var splitSection: some View {
        FlagshipSectionCard(
            title: t("mediaconv.split.title"),
            icon: "scissors",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("mediaconv.split.ranges_label"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                    TextField(t("mediaconv.split.ranges_placeholder"), text: $splitRangesText)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.mono(11.5))
                        .foregroundStyle(M.ink)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(M.over, in: M.shape(8))
                }
                FlagshipToggleRow(
                    icon: "waveform",
                    title: t("mediaconv.split.audio_only"),
                    subtitle: "M4A",
                    isOn: $splitAudioOnly
                )
                Action("scissors", t("mediaconv.split.choose_file"), kind: .soft, expand: true) {
                    guard !isBusy else { return }
                    let parsedRanges: [MediaTimeRange]
                    switch MediaSplitMergePlanner.parseSplitRanges(from: splitRangesText) {
                    case .success(let list):
                        parsedRanges = list
                    case .failure(let err):
                        setStatus(t(err.localizationKey), tone: .danger)
                        return
                    }
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.movie, .audio]
                    if panel.runModal() == .OK, let url = panel.url {
                        let outDir = url.deletingLastPathComponent()
                        let audioOnly = splitAudioOnly
                        let preset = videoPreset
                        activeTaskLabel = t("mediaconv.split.working")
                        MediaArchiveBroker.shared.splitMediaDetailed(
                            inputURL: url,
                            outputDirectory: outDir,
                            ranges: parsedRanges,
                            outputAsAudioOnly: audioOnly,
                            preset: preset
                        ) { result in
                            DispatchQueue.main.async {
                                activeTaskLabel = nil
                                switch result {
                                case .success(let res):
                                    let base = tf("mediaconv.split.done", res.outputURLs.count, M.formatBytes(res.totalBytes))
                                    if let warn = warningSummary(res.warnings) {
                                        setStatus("\(base) · \(warn)", tone: .warn)
                                    } else {
                                        setStatus(base, tone: .ok)
                                    }
                                case .failure(let err):
                                    setStatus(t(err.localizationKey), tone: .danger)
                                }
                            }
                        }
                    }
                }
                .disabled(isBusy)
            }
        }
    }

    private var mergeSection: some View {
        FlagshipSectionCard(
            title: t("mediaconv.merge.title"),
            icon: "rectangle.stack.badge.plus",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Action("plus.circle", t("mediaconv.merge.add_clips"), kind: .soft) {
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = true
                        panel.allowedContentTypes = [.movie, .audio]
                        if panel.runModal() == .OK, !panel.urls.isEmpty {
                            mergeClips.append(contentsOf: panel.urls)
                        }
                    }
                    if !mergeClips.isEmpty {
                        Action("trash", t("mediaconv.merge.clear_clips"), kind: .soft) {
                            mergeClips.removeAll()
                        }
                    }
                    Spacer()
                    Text(tf("mediaconv.merge.clips_count", mergeClips.count))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }
                if !mergeClips.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(mergeClips.enumerated()), id: \.offset) { idx, clipURL in
                            HStack(spacing: 6) {
                                Text("\(idx + 1).")
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.sub)
                                Text(clipURL.lastPathComponent)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                    .padding(10)
                    .background(M.over, in: M.shape(9))
                }
                FlagshipToggleRow(
                    icon: "waveform",
                    title: t("mediaconv.split.audio_only"),
                    subtitle: "M4A",
                    isOn: $mergeAudioOnly
                )
                Action("rectangle.stack", t("mediaconv.merge.run"), kind: .primary, expand: true) {
                    guard !isBusy else { return }
                    guard mergeClips.count >= 2, let first = mergeClips.first else {
                        setStatus(t("mediaconv.error.merge_requires_two"), tone: .danger)
                        return
                    }
                    let ext = mergeAudioOnly ? "m4a" : "mp4"
                    let outURL = first.deletingLastPathComponent().appendingPathComponent("merged_modiv.\(ext)")
                    let clips = mergeClips
                    let audioOnly = mergeAudioOnly
                    let preset = videoPreset
                    activeTaskLabel = t("mediaconv.merge.working")
                    MediaArchiveBroker.shared.mergeMediaClipsDetailed(
                        clipURLs: clips,
                        outputURL: outURL,
                        outputAsAudioOnly: audioOnly,
                        preset: preset
                    ) { result in
                        DispatchQueue.main.async {
                            activeTaskLabel = nil
                            switch result {
                            case .success(let res):
                                let base = tf("mediaconv.merge.done", res.clipCount, M.formatBytes(res.outputBytes))
                                if let warn = warningSummary(res.warnings) {
                                    setStatus("\(base) · \(warn)", tone: .warn)
                                } else {
                                    setStatus(base, tone: .ok)
                                }
                            case .failure(let err):
                                setStatus(t(err.localizationKey), tone: .danger)
                            }
                        }
                    }
                }
                .disabled(isBusy || mergeClips.count < 2)
            }
        }
    }

    private var queueSection: some View {
        FlagshipSectionCard(
            title: t("mediaconv.queue.title"),
            icon: "tray.full.fill",
            tint: FlagshipPalette.cyan
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Action("plus.circle", t("mediaconv.queue.add_files"), kind: .soft) {
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = true
                        panel.allowedContentTypes = [.image, .movie, .audio]
                        if panel.runModal() == .OK, !panel.urls.isEmpty {
                            MediaConversionQueue.shared.enqueue(urls: panel.urls)
                        }
                    }
                    if queueRunning {
                        Action("stop.circle", t("mediaconv.queue.cancel_all"), kind: .soft) {
                            MediaConversionQueue.shared.cancelAll()
                        }
                    } else {
                        let hasPending = queueItems.contains { $0.status == .pending }
                        if hasPending {
                            Action("play.fill", t("mediaconv.queue.start"), kind: .primary) {
                                MediaConversionQueue.shared.start(config: currentQueueConfig()) { summary in
                                    DispatchQueue.main.async {
                                        let msg = tf("mediaconv.queue.summary", summary.succeeded, summary.failed, summary.cancelled)
                                        let tone: StatusPill.Tone = summary.failed > 0 ? .warn : .ok
                                        setStatus(msg, tone: tone)
                                    }
                                }
                            }
                        }
                        let hasFailed = queueItems.contains {
                            if case .failed = $0.status { return true }
                            return false
                        }
                        if hasFailed {
                            Action("arrow.clockwise", t("mediaconv.queue.retry_failed"), kind: .soft) {
                                MediaConversionQueue.shared.retryFailed(config: currentQueueConfig()) { summary in
                                    DispatchQueue.main.async {
                                        let msg = tf("mediaconv.queue.summary", summary.succeeded, summary.failed, summary.cancelled)
                                        let tone: StatusPill.Tone = summary.failed > 0 ? .warn : .ok
                                        setStatus(msg, tone: tone)
                                    }
                                }
                            }
                        }
                    }
                    Spacer()
                    if !queueItems.isEmpty && !queueRunning {
                        Action("trash", t("mediaconv.queue.clear_done"), kind: .soft) {
                            MediaConversionQueue.shared.clearCompleted()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if queueItems.isEmpty {
                        HStack(spacing: 8) {
                            Glyph("arrow.down.doc", 14).foregroundStyle(M.sub)
                            Text(t("mediaconv.queue.drop_hint"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(isDropTargeted ? M.accent.opacity(0.14) : M.over, in: M.shape(10))
                    } else {
                        ForEach(queueItems) { item in
                            queueRow(item)
                        }
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDroppedProviders(providers)
                }
            }
        }
    }

    private func queueRow(_ item: MediaQueueItem) -> some View {
        HStack(spacing: 8) {
            Glyph(iconName(for: item.kind), 13)
                .foregroundStyle(M.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                if item.status == .running {
                    ProgressView(value: item.progress, total: 1.0)
                        .tint(M.accent)
                } else if case .failed(let err) = item.status {
                    Text(t(err.localizationKey))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.danger)
                        .lineLimit(1)
                } else if let warn = warningSummary(item.warnings) {
                    Text(warn)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                        .lineLimit(1)
                }
            }
            Spacer()
            queueStatusPill(item)
            if item.status == .pending || item.status == .running {
                Button {
                    MediaConversionQueue.shared.cancelItem(id: item.id)
                } label: {
                    Glyph("xmark", 10).foregroundStyle(M.sub)
                        .frame(width: 22, height: 22)
                        .background(M.over, in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    MediaConversionQueue.shared.removeItem(id: item.id)
                } label: {
                    Glyph("xmark", 10).foregroundStyle(M.sub)
                        .frame(width: 22, height: 22)
                        .background(M.over, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(M.over, in: M.shape(9))
    }

    private func queueStatusPill(_ item: MediaQueueItem) -> some View {
        switch item.status {
        case .pending:
            return StatusPill(label: t("mediaconv.queue.status.pending"), tone: .neutral)
        case .running:
            return StatusPill(label: tf("mediaconv.queue.status.running", Int((item.progress * 100).rounded())), tone: .accent)
        case .succeeded:
            return StatusPill(label: t("mediaconv.queue.status.succeeded"), tone: .ok)
        case .failed:
            return StatusPill(label: t("mediaconv.queue.status.failed"), tone: .danger)
        case .cancelled:
            return StatusPill(label: t("mediaconv.queue.status.cancelled"), tone: .warn)
        }
    }

    private func iconName(for kind: MediaQueueItemKind) -> String {
        switch kind {
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .unsupported: return "questionmark.square"
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    MediaConversionQueue.shared.enqueue(urls: [url])
                } else if let url = item as? URL {
                    MediaConversionQueue.shared.enqueue(urls: [url])
                }
            }
        }
        return accepted
    }

    // MARK: - Archive Section

    private var archiveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: t("mediaconv.archive.create_title"),
                icon: "archivebox.fill",
                tint: FlagshipPalette.cyan
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ForEach(CleanArchiveFormat.allCases) { fmt in
                            let active = archiveFormat == fmt
                            Button { archiveFormat = fmt } label: {
                                Text(t(fmt.localizationKey))
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(active ? .white : M.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 32)
                                    .background(active ? M.primaryFill : M.over, in: M.shape(10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if archiveFormat == .zipClean {
                        VStack(alignment: .leading, spacing: 4) {
                            SecureField(t("mediaconv.archive.password_placeholder"), text: $archivePassword)
                                .textFieldStyle(.plain)
                                .font(M.Fonts.label)
                                .foregroundStyle(M.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(M.over, in: M.shape(10))
                            Text(t("mediaconv.archive.password_hint"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                        }
                    }
                    Action("doc.zipper", t("mediaconv.archive.choose_folder"), kind: .primary, expand: true) {
                        guard !isBusy else { return }
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        if panel.runModal() == .OK, let dir = panel.url {
                            let fmt = archiveFormat
                            let secret = (fmt == .zipClean && !archivePassword.isEmpty) ? archivePassword : nil
                            archivePassword = ""
                            let out = dir.deletingLastPathComponent().appendingPathComponent("\(dir.lastPathComponent).\(fmt.fileExtension)")
                            activeTaskLabel = t("mediaconv.status.archive_working")
                            DispatchQueue.global(qos: .userInitiated).async {
                                let result = MediaArchiveBroker.shared.createCleanArchiveDetailed(
                                    sourceDir: dir,
                                    outputURL: out,
                                    format: fmt,
                                    password: secret
                                )
                                DispatchQueue.main.async {
                                    activeTaskLabel = nil
                                    switch result {
                                    case .success(let res):
                                        let base = tf("mediaconv.status.archive_done", res.outputURL.lastPathComponent)
                                        if let warn = warningSummary(res.warnings) {
                                            setStatus("\(base) · \(warn)", tone: .warn)
                                        } else {
                                            setStatus(base, tone: .ok)
                                        }
                                    case .failure(let err):
                                        setStatus(t(err.localizationKey), tone: .danger)
                                    }
                                }
                            }
                        }
                    }
                    .disabled(isBusy)
                }
            }

            FlagshipSectionCard(
                title: t("mediaconv.archive.inspect_title"),
                icon: "shield.lefthalf.filled",
                tint: M.ok
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Action("doc.text.magnifyingglass", t("mediaconv.archive.inspect_btn"), kind: .soft) {
                            guard !isBusy else { return }
                            let panel = NSOpenPanel()
                            panel.allowedContentTypes = [.zip]
                            if panel.runModal() == .OK, let url = panel.url {
                                activeTaskLabel = t("mediaconv.status.inspect_working")
                                DispatchQueue.global(qos: .userInitiated).async {
                                    let report = MediaArchiveBroker.shared.inspectZipArchive(archiveURL: url)
                                    DispatchQueue.main.async {
                                        activeTaskLabel = nil
                                        inspectedReport = report
                                        if let err = report.blockingError {
                                            setStatus(t(err.localizationKey), tone: report.status == .empty ? .warn : .danger, toast: false)
                                        }
                                    }
                                }
                            }
                        }
                        .disabled(isBusy)

                        if let report = inspectedReport {
                            zipStatusPill(report)
                            Spacer()
                            if report.isSafeToExtract {
                                Action("arrow.down.doc.fill", t("mediaconv.archive.safe_extract"), kind: .primary) {
                                    guard !isBusy else { return }
                                    let archiveURL = report.archiveURL
                                    let dest = archiveURL.deletingPathExtension()
                                    activeTaskLabel = t("mediaconv.status.extract_working")
                                    DispatchQueue.global(qos: .userInitiated).async {
                                        let result = MediaArchiveBroker.shared.safeExtractZipDetailed(
                                            archiveURL: archiveURL,
                                            destinationDir: dest
                                        )
                                        DispatchQueue.main.async {
                                            activeTaskLabel = nil
                                            switch result {
                                            case .success(let res):
                                                let base = tf("mediaconv.status.extract_done", res.destinationURL.lastPathComponent)
                                                if let warn = warningSummary(res.warnings) {
                                                    setStatus("\(base) · \(warn)", tone: .warn)
                                                } else {
                                                    setStatus(base, tone: .ok)
                                                }
                                            case .failure(let err):
                                                setStatus(t(err.localizationKey), tone: .danger)
                                            }
                                        }
                                    }
                                }
                                .disabled(isBusy)
                            }
                        }
                    }

                    if let report = inspectedReport, report.status == .encrypted, !report.hasAESEncryption {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                SecureField(t("mediaconv.archive.extract_password_placeholder"), text: $extractPassword)
                                    .textFieldStyle(.plain)
                                    .font(M.Fonts.label)
                                    .foregroundStyle(M.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(M.over, in: M.shape(10))
                                Action("lock.open.fill", t("mediaconv.archive.unlock_extract"), kind: .primary) {
                                    guard !isBusy else { return }
                                    let secret = extractPassword
                                    extractPassword = ""
                                    guard !secret.isEmpty else {
                                        setStatus(t("mediaconv.error.archive_password_required"), tone: .warn)
                                        return
                                    }
                                    let archiveURL = report.archiveURL
                                    let dest = archiveURL.deletingPathExtension()
                                    activeTaskLabel = t("mediaconv.status.extract_working")
                                    DispatchQueue.global(qos: .userInitiated).async {
                                        let result = MediaArchiveBroker.shared.safeExtractZipDetailed(
                                            archiveURL: archiveURL,
                                            destinationDir: dest,
                                            password: secret
                                        )
                                        DispatchQueue.main.async {
                                            activeTaskLabel = nil
                                            switch result {
                                            case .success(let res):
                                                let base = tf("mediaconv.status.extract_done", res.destinationURL.lastPathComponent)
                                                if let warn = warningSummary(res.warnings) {
                                                    setStatus("\(base) · \(warn)", tone: .warn)
                                                } else {
                                                    setStatus(base, tone: .ok)
                                                }
                                            case .failure(let err):
                                                setStatus(t(err.localizationKey), tone: .danger)
                                            }
                                        }
                                    }
                                }
                                .disabled(isBusy)
                            }
                            Text(t("mediaconv.archive.password_hint"))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                        }
                    } else if let report = inspectedReport, report.hasAESEncryption {
                        Text(t("mediaconv.archive.aes_unsupported_hint"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.danger)
                    }

                    if let report = inspectedReport, !report.entries.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(report.entries.prefix(12), id: \.name) { entry in
                                HStack {
                                    Text(entry.name)
                                        .font(M.Fonts.mono(10.5))
                                        .foregroundStyle(entry.isSymlink || ZipCentralDirectoryInspector.isUnsafeEntryPath(entry.name) ? M.danger : M.ink)
                                        .lineLimit(1)
                                    Spacer()
                                    if !entry.isDirectory {
                                        Text(M.formatBytes(entry.uncompressedSize))
                                            .font(M.Fonts.mono(10))
                                            .foregroundStyle(M.sub)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }

    private func zipStatusPill(_ report: ZipInspectionReport) -> some View {
        switch report.status {
        case .safe:
            return StatusPill(label: tf("mediaconv.zip.status.safe", report.entries.count), tone: .ok)
        case .empty:
            return StatusPill(label: t("mediaconv.zip.status.empty"), tone: .warn)
        case .unreadable:
            return StatusPill(label: t("mediaconv.zip.status.unreadable"), tone: .danger)
        case .encrypted:
            return StatusPill(label: t("mediaconv.zip.status.encrypted"), tone: .warn)
        case .unsupportedEncryption:
            return StatusPill(label: t("mediaconv.zip.status.unsupported_encryption"), tone: .danger)
        case .unsafePath:
            return StatusPill(label: t("mediaconv.zip.status.unsafe_path"), tone: .danger)
        case .containsSymlinks:
            return StatusPill(label: t("mediaconv.zip.status.symlinks"), tone: .danger)
        case .bombDetected:
            return StatusPill(label: t("mediaconv.zip.status.bomb"), tone: .danger)
        }
    }

    // MARK: - Tweaks Section (Behavior Preserved, Localized to 10 Languages)

    private var tweaksSection: some View {
        FlagshipSectionCard(
            title: t("mediaconv.tweaks.title"),
            icon: "slider.horizontal.3",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(t("mediaconv.tweaks.screenshot_format")).font(M.Fonts.label).foregroundStyle(M.ink)
                    Spacer()
                    ForEach(["png", "jpg", "pdf", "webp"], id: \.self) { fmt in
                        let active = tweaks.screenshotFormat.lowercased() == fmt
                        Button {
                            tweaks.screenshotFormat = fmt
                            _ = MediaArchiveBroker.shared.applyTweak(domain: "com.apple.screencapture", key: "type", value: fmt, typeFlag: "-string")
                        } label: {
                            Text(fmt.uppercased())
                                .font(M.Fonts.mono(10.5))
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(active ? M.primaryFill : M.over, in: M.shape(7))
                        }
                        .buttonStyle(.plain)
                    }
                }

                FlagshipToggleRow(
                    icon: "macwindow",
                    title: t("mediaconv.tweaks.disable_shadow"),
                    subtitle: "com.apple.screencapture disable-shadow",
                    isOn: Binding(get: { tweaks.disableScreenshotShadow }, set: { v in
                        tweaks.disableScreenshotShadow = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "com.apple.screencapture", key: "disable-shadow", value: v ? "true" : "false", typeFlag: "-bool")
                    })
                )
                FlagshipToggleRow(
                    icon: "doc.badge.gearshape",
                    title: t("mediaconv.tweaks.show_extensions"),
                    subtitle: "AppleShowAllExtensions",
                    isOn: Binding(get: { tweaks.showAllFileExtensions }, set: { v in
                        tweaks.showAllFileExtensions = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "-g", key: "AppleShowAllExtensions", value: v ? "true" : "false", typeFlag: "-bool")
                    })
                )
                FlagshipToggleRow(
                    icon: "folder",
                    title: t("mediaconv.tweaks.finder_pathbar"),
                    subtitle: "com.apple.finder ShowPathbar",
                    isOn: Binding(get: { tweaks.showFinderPathBar }, set: { v in
                        tweaks.showFinderPathBar = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "com.apple.finder", key: "ShowPathbar", value: v ? "true" : "false", typeFlag: "-bool")
                    })
                )
                FlagshipToggleRow(
                    icon: "menubar.dock.rectangle",
                    title: t("mediaconv.tweaks.finder_statusbar"),
                    subtitle: "com.apple.finder ShowStatusBar",
                    isOn: Binding(get: { tweaks.showFinderStatusBar }, set: { v in
                        tweaks.showFinderStatusBar = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "com.apple.finder", key: "ShowStatusBar", value: v ? "true" : "false", typeFlag: "-bool")
                    })
                )
                FlagshipToggleRow(
                    icon: "dock.rectangle",
                    title: t("mediaconv.tweaks.dock_autohide"),
                    subtitle: "com.apple.dock autohide-delay = 0",
                    isOn: Binding(get: { tweaks.fastDockAutoHide }, set: { v in
                        tweaks.fastDockAutoHide = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "com.apple.dock", key: "autohide-delay", value: v ? "0" : "0.5", typeFlag: "-float")
                    })
                )
                FlagshipToggleRow(
                    icon: "keyboard",
                    title: t("mediaconv.tweaks.key_repeat"),
                    subtitle: "ApplePressAndHoldEnabled = false",
                    isOn: Binding(get: { tweaks.enableKeyRepeat }, set: { v in
                        tweaks.enableKeyRepeat = v
                        _ = MediaArchiveBroker.shared.applyTweak(domain: "-g", key: "ApplePressAndHoldEnabled", value: v ? "false" : "true", typeFlag: "-bool")
                    })
                )

                HStack {
                    Spacer()
                    Action("arrow.counterclockwise", t("mediaconv.tweaks.reset_all"), kind: .soft) {
                        _ = MediaArchiveBroker.shared.resetAllTweaksToAppleDefaults()
                        tweaks = MediaArchiveBroker.shared.readCurrentTweaks()
                        setStatus(t("mediaconv.tweaks.reset_done"), tone: .ok)
                    }
                }
            }
        }
    }
}

struct MediaArchivePopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("arrow.2.squarepath", 15).foregroundStyle(M.accent)
                Text(L10n.t("mediaconv.popover.title", lang: lang)).font(M.Fonts.title).foregroundStyle(M.ink)
                Spacer()
            }
            Text(L10n.t("mediaconv.popover.subtitle", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
        }
        .padding(14)
    }
}
