import AppKit
import ImageIO
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

/// #4 Capture, OCR, and Media Optimization official native flagship module.
@MainActor
public struct CaptureFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.captureID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(CaptureStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(CapturePopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let stats = MediaOptimizerBroker.shared.statsSnapshot()
        if stats.totalSavedBytes > 0 {
            let pct = Int(stats.overallSavingsPercent.rounded())
            return "OCR · -\(pct)%"
        }
        return "Capture"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        VisionCaptureBroker.shared.estimatedMemoryBytes() + MediaOptimizerBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let autoClip = (try? host.vault.getKV(pluginID: Self.pluginID, key: "auto_optimize_clipboard")) == "true"
        let watchPath = (try? host.vault.getKV(pluginID: Self.pluginID, key: "watch_folder")) ?? ""
        let presetRaw = (try? host.vault.getKV(pluginID: Self.pluginID, key: "optimizer_preset")) ?? OptimizationPreset.balanced.rawValue
        let preset = OptimizationPreset(rawValue: presetRaw) ?? .balanced
        let backupDir = try? host.vault.safeVaultFileURL(pluginID: Self.pluginID, bucket: "cache", relativePath: "originals")

        if autoClip {
            MediaOptimizerBroker.shared.startClipboardMonitor(
                owner: Self.pluginID,
                preset: preset,
                backupDirectory: backupDir
            )
        }
        if !watchPath.isEmpty {
            let url = URL(fileURLWithPath: watchPath)
            MediaOptimizerBroker.shared.startWatchingFolder(url, preset: preset, backupDirectory: backupDir)
        }
    }

    public func suspend() {
        MediaOptimizerBroker.shared.stopClipboardMonitor()
        MediaOptimizerBroker.shared.stopWatchingFolder()
        OverlayPanelManager.shared.hide(slot: .captureHUD)
    }

    public func teardown() {
        suspend()
        VisionCaptureBroker.shared.clearRuntimeCache()
        MediaOptimizerBroker.shared.clearHistory()
    }
}

private enum CaptureStudioTab: String, CaseIterable, Hashable {
    case gallery
    case annotator
    case ocrColor
    case optimizer

    func label(lang: ResolvedLanguage) -> String {
        switch self {
        case .gallery: return L10nCaptureTables.t("capture.tab.gallery", lang: lang)
        case .annotator: return L10nCaptureTables.t("capture.tab.annotator", lang: lang)
        case .ocrColor: return L10nCaptureTables.t("capture.tab.ocr_color", lang: lang)
        case .optimizer: return L10nCaptureTables.t("capture.tab.optimizer", lang: lang)
        }
    }
}

private struct OCRHistoryEntry: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let timestamp: Date
    let text: String
    let barcodes: [String]

    init(id: UUID = UUID(), timestamp: Date = Date(), text: String, barcodes: [String] = []) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
        self.barcodes = barcodes
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, text, barcodes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.timestamp = try c.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date(timeIntervalSince1970: 0)
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.barcodes = try c.decodeIfPresent([String].self, forKey: .barcodes) ?? []
    }
}

struct CaptureStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var tab: CaptureStudioTab = .gallery
    @State private var captures: [CaptureRecord] = []
    @State private var thumbnailCache: [UUID: CGImage] = [:]
    @State private var selectedCaptureID: UUID?
    @State private var loadedAnnotatorImage: CGImage?
    @State private var annotatorSourceToken: UUID = UUID()
    @State private var ocrEntries: [OCRHistoryEntry] = []
    @State private var sampledColors: [SampledColor] = []
    @State private var optimizationRecords: [OptimizationRecord] = []
    @State private var optimizationStats = MediaOptimizerBroker.shared.statsSnapshot()

    @State private var hideDesktopOnCapture: Bool = false
    @State private var joinOCRLines: Bool = false
    @State private var autoOptimizeClipboard: Bool = false
    @State private var watchFolderPath: String = ""
    @State private var optimizerPreset: OptimizationPreset = .balanced
    @State private var isCapturing: Bool = false
    @State private var screenRecordingGranted: Bool = PermissionCenter.shared.isGranted(.screenRecording)
    @State private var windows: [ShareableWindowSummary] = []
    @StateObject private var scrollCoordinator = ScrollCaptureCoordinator()
    @StateObject private var recordingCoordinator = ScreenRecordingCoordinator()

    private var lang: ResolvedLanguage { appState.lang }
    private let pluginID = FlagshipCatalog.captureID

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if !screenRecordingGranted {
                    FlagshipPermissionBanner(kind: .screenRecording, lang: lang) {
                        screenRecordingGranted = PermissionCenter.shared.isGranted(.screenRecording)
                    }
                }

                if scrollCoordinator.isActive {
                    scrollCaptureStatusBanner
                }
                if recordingCoordinator.isActive {
                    screenRecordingStatusBanner
                }

                quickLauncherBar

                HStack(spacing: 10) {
                    FlagshipTabBar(items: CaptureStudioTab.allCases, selection: $tab) { item in
                        item.label(lang: lang)
                    }
                    Spacer(minLength: 6)
                    if availableWidth >= 760 {
                        StatusPill(label: L10nCaptureTables.t("capture.on_device", lang: lang), tone: .accent)
                    }
                    Primary(title: L10nCaptureTables.t("capture.capture_area", lang: lang), icon: "viewfinder.circle.fill") {
                        triggerCapture(mode: .area)
                    }
                    .disabled(isCapturing)
                }

                switch tab {
                case .gallery:
                    galleryTabView
                case .annotator:
                    CaptureAnnotatorView(
                        sourceImage: loadedAnnotatorImage,
                        sourceToken: annotatorSourceToken,
                        lang: lang,
                        onExportPNG: { pngData, cgImg in
                            saveCapturedImage(pngData: pngData, image: cgImg, mode: .area, ocr: nil)
                            appState.showToast(L10nCaptureTables.t("capture.toast.exported", lang: lang))
                        },
                        onExportFailed: {
                            appState.showToast(L10nCaptureTables.t("capture.toast.export_failed", lang: lang))
                        },
                        onPinToScreen: { cgImg in
                            pinImageToScreen(cgImg)
                        },
                        onOpenProjectImage: { cgImg in
                            loadedAnnotatorImage = cgImg
                            annotatorSourceToken = UUID()
                        },
                        onProjectStatus: { message in
                            appState.showToast(message)
                        }
                    )
                case .ocrColor:
                    ocrAndColorTabView
                case .optimizer:
                    optimizerTabView
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            screenRecordingGranted = PermissionCenter.shared.isGranted(.screenRecording)
            loadPersistedState()
            refreshWindows()
        }
    }

    // MARK: - One-Click Capture Bar

    private var quickLauncherBar: some View {
        FlagshipSectionCard(
            title: L10nCaptureTables.t("capture.launcher.title", lang: lang),
            icon: "camera.viewfinder",
            tint: FlagshipPalette.rose,
            padding: 14,
            radius: 15
        ) {
            VStack(alignment: .leading, spacing: 10) {
                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    Action("rectangle.dashed", L10nCaptureTables.t("capture.action.area", lang: lang), kind: .selected) {
                        triggerCapture(mode: .area)
                    }
                    Action("arrow.up.and.down.text.horizontal", L10nCaptureTables.t("capture.action.scroll", lang: lang), kind: .selected) {
                        triggerScrollCapture()
                    }
                    .disabled(isCapturing || scrollCoordinator.isActive)
                    Action("macwindow", L10nCaptureTables.t("capture.action.window", lang: lang), kind: .soft) {
                        triggerCapture(mode: .window)
                    }
                    Action("rectangle.inset.filled", L10nCaptureTables.t("capture.action.fullscreen", lang: lang), kind: .soft) {
                        triggerFullScreenCapture(delaySeconds: 0)
                    }
                    Action("timer", L10nCaptureTables.t("capture.action.timer3s", lang: lang), kind: .soft) {
                        triggerFullScreenCapture(delaySeconds: 3)
                    }
                    Action("text.viewfinder", L10nCaptureTables.t("capture.action.ocr", lang: lang), kind: .selected) {
                        triggerCapture(mode: .ocrArea)
                    }
                    Action("eyedropper.halffull", L10nCaptureTables.t("capture.action.loupe", lang: lang), kind: .soft) {
                        triggerColorSampler()
                    }
                    Action("doc.on.clipboard", L10nCaptureTables.t("capture.action.clip_ocr", lang: lang), kind: .soft) {
                        runClipboardOCR()
                    }
                    Action("arrow.down.right.and.arrow.up.left", L10nCaptureTables.t("capture.action.compress_clip", lang: lang), kind: .soft) {
                        optimizeClipboardNow()
                    }
                    Action("record.circle.fill", L10nCaptureTables.t("capture.rec.full_screen", lang: lang), kind: .soft) {
                        recordingCoordinator.startFullScreen(lang: lang, appearance: appState.nsAppearance) { appState.showToast($0) }
                    }.disabled(recordingCoordinator.isActive)
                    Action("macwindow.badge.plus", L10nCaptureTables.t("capture.rec.window", lang: lang), kind: .soft) {
                        if let win = windows.first {
                            recordingCoordinator.startWindow(windowID: win.windowID, title: win.ownerName, lang: lang, appearance: appState.nsAppearance) { appState.showToast($0) }
                        } else { appState.showToast(L10nCaptureTables.t("capture.rec.err_target_missing", lang: lang)) }
                    }.disabled(recordingCoordinator.isActive || windows.isEmpty)
                    Action("rectangle.dashed.badge.record", L10nCaptureTables.t("capture.rec.region", lang: lang), kind: .soft) {
                        recordingCoordinator.beginRegionSelection(lang: lang, appearance: appState.nsAppearance) { appState.showToast($0) }
                    }.disabled(recordingCoordinator.isActive)
                    Action("speaker.wave.2", L10nCaptureTables.t("capture.rec.sys_audio", lang: lang), kind: recordingCoordinator.includeSystemAudio ? .selected : .soft) {
                        recordingCoordinator.includeSystemAudio.toggle()
                    }.disabled(recordingCoordinator.isActive)
                    Action("mic", L10nCaptureTables.t("capture.rec.mic", lang: lang), kind: recordingCoordinator.includeMicrophone ? .selected : .soft) {
                        recordingCoordinator.includeMicrophone.toggle()
                    }.disabled(recordingCoordinator.isActive)
                    if recordingCoordinator.lastOutputURL != nil && !recordingCoordinator.isActive {
                        Action("folder", L10nCaptureTables.t("capture.rec.reveal", lang: lang), kind: .soft) { recordingCoordinator.revealLastRecording() }
                    }
                }

                FlagshipToggleRow(
                    icon: "eye.slash",
                    tint: FlagshipPalette.indigo,
                    title: L10nCaptureTables.t("capture.hide_desktop.title", lang: lang),
                    subtitle: L10nCaptureTables.t("capture.hide_desktop.sub", lang: lang),
                    isOn: $hideDesktopOnCapture
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "hide_desktop_on_capture", value: next ? "true" : "false")
                }
            }
        }
    }

    // MARK: - Gallery Tab

    private var galleryTabView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !windows.isEmpty {
                FlagshipSectionCard(
                    title: L10nCaptureTables.t("capture.windows.title", lang: lang),
                    icon: "macwindow.on.rectangle",
                    tint: FlagshipPalette.primary,
                    padding: 14,
                    radius: 15
                ) {
                    FlowChipLayout(spacing: 6, rowSpacing: 6) {
                        ForEach(windows.prefix(8)) { win in
                            Button {
                                captureSpecificWindow(win)
                            } label: {
                                HStack(spacing: 6) {
                                    AppGlyph(bundle: win.bundleID, size: 15)
                                    Text(win.ownerName)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    Text(verbatim: "\(win.width)×\(win.height)")
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(M.sub)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 30)
                                .background(M.over, in: M.shape(9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if captures.isEmpty {
                FlagshipEmptyState(
                    icon: "photo.on.rectangle.angled",
                    title: L10nCaptureTables.t("capture.gallery.empty_title", lang: lang),
                    subtitle: L10nCaptureTables.t("capture.gallery.empty_sub", lang: lang),
                    actionTitle: L10nCaptureTables.t("capture.capture_area", lang: lang),
                    actionIcon: "viewfinder"
                ) {
                    triggerCapture(mode: .area)
                }
            } else {
                let cols = availableWidth < 680
                    ? [GridItem(.flexible(minimum: 0), spacing: 10)]
                    : [GridItem(.flexible(minimum: 0), spacing: 10), GridItem(.flexible(minimum: 0), spacing: 10)]

                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(captures) { rec in
                        captureCard(rec)
                    }
                }
            }
        }
    }

    private func captureCard(_ rec: CaptureRecord) -> some View {
        let thumb = thumbnailCache[rec.id]
        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                if let thumb {
                    Image(decorative: thumb, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 140)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .clipShape(M.shape(11))
                } else {
                    M.shape(11)
                        .fill(M.over)
                        .frame(height: 140)
                        .overlay(Glyph("photo", 24).foregroundStyle(M.quiet))
                }
                StatusPill(label: "\(rec.width)×\(rec.height)", tone: .neutral)
                    .padding(8)
            }

            HStack(spacing: 6) {
                Text(M.formatBytes(Int64(rec.byteSize)))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ink)
                Text("·")
                    .foregroundStyle(M.quiet)
                Text(rec.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
                Spacer()
                if let text = rec.ocrText, !text.isEmpty {
                    StatusPill(label: "OCR", tone: .ok)
                }
            }

            HStack(spacing: 6) {
                Action("pencil.tip", L10nCaptureTables.t("capture.card.annotate", lang: lang), kind: .selected) {
                    if let fullImg = loadCGImage(for: rec) {
                        selectedCaptureID = rec.id
                        loadedAnnotatorImage = fullImg
                        annotatorSourceToken = UUID()
                        tab = .annotator
                    }
                }
                Action("pin.fill", L10nCaptureTables.t("capture.card.pin", lang: lang), kind: .soft) {
                    if let fullImg = loadCGImage(for: rec) {
                        pinImageToScreen(fullImg)
                    }
                }
                Tool("text.viewfinder", L10nCaptureTables.t("capture.card.ocr", lang: lang), side: 28) {
                    if let fullImg = loadCGImage(for: rec) {
                        runOCR(on: fullImg, recordID: rec.id)
                    }
                }
                Tool("doc.on.doc", L10nCaptureTables.t("capture.card.copy_png", lang: lang), side: 28) {
                    if let data = try? host.vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: rec.relativePath) {
                        VisionCaptureBroker.shared.copyPNGToClipboard(data)
                        appState.showToast(L10nCaptureTables.t("capture.toast.copied_png", lang: lang))
                    }
                }
                Spacer(minLength: 2)
                Tool("trash", L10nCaptureTables.t("capture.card.delete", lang: lang), side: 28) {
                    deleteCapture(rec)
                }
            }
        }
        .padding(12)
        .elevatedCard(15)
        .task(id: rec.id) {
            await loadThumbnailIfNeeded(for: rec)
        }
    }

    // MARK: - OCR, QR & Color Loupe Tab

    private var ocrAndColorTabView: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10nCaptureTables.t("capture.color.title", lang: lang),
                icon: "eyedropper.halffull",
                tint: FlagshipPalette.rose
            ) {
                HStack(spacing: 8) {
                    Primary(title: L10nCaptureTables.t("capture.color.pick", lang: lang), icon: "eyedropper") {
                        triggerColorSampler()
                    }
                    Spacer()
                    StatusPill(
                        label: L10nCaptureTables.tf("capture.color.saved_fmt", lang: lang, sampledColors.count),
                        tone: .neutral
                    )
                }

                if sampledColors.isEmpty {
                    Text(L10nCaptureTables.t("capture.color.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 8) {
                        ForEach(sampledColors.prefix(8)) { sample in
                            colorTokenRow(sample)
                        }
                    }
                }
            }

            FlagshipSectionCard(
                title: L10nCaptureTables.t("capture.ocr.title", lang: lang),
                icon: "text.viewfinder",
                tint: FlagshipPalette.primary
            ) {
                FlagshipToggleRow(
                    icon: "text.alignleft",
                    tint: FlagshipPalette.primary,
                    title: L10nCaptureTables.t("capture.ocr.join_title", lang: lang),
                    subtitle: L10nCaptureTables.t("capture.ocr.join_sub", lang: lang),
                    isOn: $joinOCRLines
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "join_ocr_lines", value: next ? "true" : "false")
                }

                if ocrEntries.isEmpty {
                    Text(L10nCaptureTables.t("capture.ocr.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                } else {
                    ForEach(ocrEntries.prefix(10)) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                StatusPill(
                                    label: L10nCaptureTables.tf("capture.ocr.chars_fmt", lang: lang, entry.text.count),
                                    icon: "doc.plaintext",
                                    tone: .accent
                                )
                                ForEach(entry.barcodes, id: \.self) { code in
                                    Button {
                                        copyText(code)
                                        if let url = URL(string: code), url.scheme?.hasPrefix("http") == true {
                                            NSWorkspace.shared.open(url)
                                        }
                                    } label: {
                                        StatusPill(label: "QR: \(String(code.prefix(24)))", icon: "qrcode", tone: .ok)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                                Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.sub)
                                Tool("doc.on.doc", L10nCaptureTables.t("capture.ocr.copy", lang: lang), side: 24) {
                                    copyText(entry.text)
                                }
                            }
                            if !entry.text.isEmpty {
                                Text(entry.text)
                                    .font(M.Fonts.body)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(5)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(12)
                        .background(M.over, in: M.shape(12))
                    }
                }
            }
        }
    }

    private func colorTokenRow(_ sample: SampledColor) -> some View {
        HStack(spacing: 10) {
            M.shape(9)
                .fill(Color(red: sample.r, green: sample.g, blue: sample.b))
                .frame(width: 34, height: 34)
                .shadow(color: Color.black.opacity(0.12), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(sample.hexString)
                    .font(M.Fonts.mono(12.5))
                    .foregroundStyle(M.ink)
                Text("\(sample.rgbString)  ·  \(sample.oklchString)")
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            FlowChipLayout(spacing: 5, rowSpacing: 5) {
                Action("", "HEX", kind: .soft) { copyText(sample.hexString) }
                Action("", "RGB", kind: .soft) { copyText(sample.rgbString) }
                Action("", "OKLCH", kind: .soft) { copyText(sample.oklchString) }
                Action("", "SwiftUI", kind: .soft) { copyText(sample.swiftUIString) }
            }
            .frame(maxWidth: 260)
        }
        .padding(10)
        .background(M.over, in: M.shape(12))
    }

    // MARK: - Media Optimizer Tab

    private var optimizerTabView: some View {
        let kpiCols = availableWidth < 600
            ? [GridItem(.flexible(minimum: 0), spacing: 10)]
            : Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 3)

        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: kpiCols, spacing: 10) {
                FlagshipKPITile(
                    icon: "arrow.down.circle.fill",
                    tint: FlagshipPalette.secondary,
                    title: L10nCaptureTables.t("capture.opt.kpi_saved", lang: lang),
                    value: M.formatBytes(optimizationStats.totalSavedBytes),
                    subtitle: L10nCaptureTables.t("capture.opt.kpi_saved_sub", lang: lang)
                )
                FlagshipKPITile(
                    icon: "percent",
                    tint: FlagshipPalette.primary,
                    title: L10nCaptureTables.t("capture.opt.kpi_ratio", lang: lang),
                    value: String(format: "%.1f%%", optimizationStats.overallSavingsPercent),
                    subtitle: L10nCaptureTables.t("capture.opt.kpi_ratio_sub", lang: lang),
                    progress: optimizationStats.overallSavingsPercent
                )
                FlagshipKPITile(
                    icon: "doc.zipper",
                    tint: FlagshipPalette.indigo,
                    title: L10nCaptureTables.t("capture.opt.kpi_items", lang: lang),
                    value: "\(optimizationStats.totalItems)",
                    subtitle: "PNG · JPEG · HEIC · PDF · GIF"
                )
            }

            FlagshipSectionCard(
                title: L10nCaptureTables.t("capture.opt.rules_title", lang: lang),
                icon: "wand.and.stars",
                tint: FlagshipPalette.indigo
            ) {
                ModivSegmentedControl(items: OptimizationPreset.allCases, selection: $optimizerPreset) { preset in
                    switch preset {
                    case .lossless: return L10nCaptureTables.t("capture.opt.preset_lossless", lang: lang)
                    case .balanced: return L10nCaptureTables.t("capture.opt.preset_balanced", lang: lang)
                    case .compact: return L10nCaptureTables.t("capture.opt.preset_compact", lang: lang)
                    }
                }
                .onChange(of: optimizerPreset) { _, next in
                    try? host.vault.setKV(pluginID: pluginID, key: "optimizer_preset", value: next.rawValue)
                }

                FlagshipToggleRow(
                    icon: "doc.on.clipboard.fill",
                    tint: FlagshipPalette.primary,
                    title: L10nCaptureTables.t("capture.opt.auto_clip_title", lang: lang),
                    subtitle: L10nCaptureTables.t("capture.opt.auto_clip_sub", lang: lang),
                    isOn: $autoOptimizeClipboard
                ) { next in
                    try? host.vault.setKV(pluginID: pluginID, key: "auto_optimize_clipboard", value: next ? "true" : "false")
                    if next {
                        MediaOptimizerBroker.shared.startClipboardMonitor(
                            owner: pluginID,
                            preset: optimizerPreset,
                            backupDirectory: originalsBackupDirectory()
                        ) { _ in
                            DispatchQueue.main.async { refreshOptimizationState() }
                        }
                    } else {
                        MediaOptimizerBroker.shared.stopClipboardMonitor()
                    }
                }

                HStack(spacing: 8) {
                    Action(
                        "folder.badge.gearshape",
                        watchFolderPath.isEmpty
                            ? L10nCaptureTables.t("capture.opt.watch_choose", lang: lang)
                            : URL(fileURLWithPath: watchFolderPath).lastPathComponent,
                        kind: .selected
                    ) {
                        chooseWatchFolder()
                    }
                    if !watchFolderPath.isEmpty {
                        Tool("xmark", L10nCaptureTables.t("capture.opt.watch_stop", lang: lang), side: 28) {
                            watchFolderPath = ""
                            try? host.vault.setKV(pluginID: pluginID, key: "watch_folder", value: "")
                            MediaOptimizerBroker.shared.stopWatchingFolder()
                        }
                    }
                    Spacer()
                    Action("doc.badge.plus", L10nCaptureTables.t("capture.opt.file_btn", lang: lang), kind: .soft) {
                        pickAndOptimizeFile()
                    }
                    Action("film", L10nCaptureTables.t("capture.opt.gif_btn", lang: lang), kind: .soft) {
                        pickVideoToGIF()
                    }
                }
            }

            FlagshipSectionCard(
                title: L10nCaptureTables.t("capture.opt.history_title", lang: lang),
                icon: "clock.arrow.circlepath",
                tint: FlagshipPalette.secondary
            ) {
                if optimizationRecords.isEmpty {
                    Text(L10nCaptureTables.t("capture.opt.history_empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                } else {
                    VStack(spacing: 8) {
                        ForEach(optimizationRecords.prefix(15)) { rec in
                            HStack(spacing: 10) {
                                StatusPill(label: rec.format.rawValue.uppercased(), tone: .accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.sourceName)
                                        .font(M.Fonts.label)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    Text("\(M.formatBytes(Int64(rec.originalBytes))) -> \(M.formatBytes(Int64(rec.optimizedBytes))) (-\(String(format: "%.1f%%", rec.savingsPercent)))")
                                        .font(M.Fonts.metric)
                                        .foregroundStyle(M.sub)
                                }
                                Spacer()
                                if rec.restored {
                                    StatusPill(label: L10nCaptureTables.t("capture.opt.restored", lang: lang), tone: .neutral)
                                } else if rec.originalBackupPath != nil {
                                    Action("arrow.uturn.backward", L10nCaptureTables.t("capture.opt.restore", lang: lang), kind: .soft) {
                                        if MediaOptimizerBroker.shared.restoreOriginal(recordID: rec.id) {
                                            refreshOptimizationState()
                                            appState.showToast(L10nCaptureTables.t("capture.toast.restored", lang: lang))
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(M.over, in: M.shape(11))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Scroll Capture Status Banner

    private var scrollCaptureStatusBanner: some View {
        let s = scrollCoordinator.snapshot
        let mb = Double(s.estimatedBytes) / (1024.0 * 1024.0)
        return HStack(spacing: 10) {
            Glyph("arrow.up.and.down.text.horizontal", 15)
                .foregroundStyle(FlagshipPalette.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(scrollBannerTitle)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                Text(L10nCaptureTables.tf("capture.scroll.metrics_fmt", lang: lang, s.acceptedCount, s.totalHeight, mb))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
            }
            Spacer()
            if scrollCoordinator.phase == .capturing {
                Action("checkmark.circle.fill", L10nCaptureTables.t("capture.scroll.done", lang: lang), kind: .primary) {
                    scrollCoordinator.finishAndSave()
                }
                .disabled(s.totalHeight <= 0)
            }
            Action("xmark", L10nCaptureTables.t("capture.scroll.cancel", lang: lang), kind: .soft) {
                scrollCoordinator.cancel()
            }
        }
        .padding(12)
        .background(M.over, in: M.shape(14))
    }

    private var screenRecordingStatusBanner: some View {
        HStack(spacing: 10) {
            Circle().fill(FlagshipPalette.rose).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10nCaptureTables.t("capture.rec.status_recording", lang: lang)).font(M.Fonts.label).foregroundStyle(M.ink)
                Text(recordingCoordinator.formattedElapsed).font(M.Fonts.metric.monospacedDigit()).foregroundStyle(M.sub)
            }
            Spacer()
            if recordingCoordinator.phase == .finalizing {
                Text(L10nCaptureTables.t("capture.rec.saving", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
            } else {
                Action("stop.fill", L10nCaptureTables.t("capture.rec.stop", lang: lang), kind: .primary) { recordingCoordinator.stopRecording() }
                Action("xmark", L10nCaptureTables.t("capture.rec.cancel", lang: lang), kind: .soft) { recordingCoordinator.cancelRecording() }
            }
        }.padding(12).background(M.over, in: M.shape(14))
    }

    private var scrollBannerTitle: String {
        switch scrollCoordinator.phase {
        case .idle:
            return ""
        case .selecting:
            return L10nCaptureTables.t("capture.scroll.select_hint", lang: lang)
        case .capturing:
            let key = scrollCoordinator.lastNoticeKey ?? "capture.scroll.status_started"
            return L10nCaptureTables.t(key, lang: lang)
        case .failed(let failure, _):
            return L10nCaptureTables.t(ScrollCaptureCoordinator.failureMessageKey(for: failure), lang: lang)
        }
    }

    // MARK: - Actions & Vault Persistence

    private func triggerScrollCapture() {
        screenRecordingGranted = PermissionCenter.shared.isGranted(.screenRecording)
        guard screenRecordingGranted else {
            appState.showToast(L10nCaptureTables.t("capture.scroll.err_permission", lang: lang))
            return
        }
        scrollCoordinator.beginSelection(
            lang: lang,
            appearance: appState.nsAppearance,
            onComplete: { output in
                saveCapturedImage(pngData: output.pngData, image: output.image, mode: .scrollArea, ocr: nil)
                loadedAnnotatorImage = output.image
                annotatorSourceToken = UUID()
                tab = .annotator
                appState.showToast(L10nCaptureTables.tf("capture.scroll.toast_done_fmt", lang: lang, output.width, output.height))
            },
            onCancel: {
                appState.showToast(L10nCaptureTables.t("capture.scroll.toast_cancelled", lang: lang))
            },
            onPermissionDenied: {
                screenRecordingGranted = false
                appState.showToast(L10nCaptureTables.t("capture.scroll.err_permission", lang: lang))
            },
            onFailureToast: { failure in
                appState.showToast(L10nCaptureTables.t(ScrollCaptureCoordinator.failureMessageKey(for: failure), lang: lang))
            }
        )
    }

    private func triggerCapture(mode: CaptureMode) {
        isCapturing = true
        let hideDesk = hideDesktopOnCapture
        let join = joinOCRLines
        Task {
            let output = await VisionCaptureBroker.shared.captureInteractive(
                mode: mode,
                hideDesktop: hideDesk,
                joinOCRLines: join
            )
            await MainActor.run {
                isCapturing = false
                guard let output else {
                    appState.showToast(L10nCaptureTables.t("capture.toast.cancelled_or_denied", lang: lang))
                    return
                }
                saveCapturedImage(pngData: output.pngData, image: output.image, mode: output.mode, ocr: output.ocr)
                if let ocr = output.ocr {
                    appendOCREntry(ocr)
                    tab = .ocrColor
                    appState.showToast(ocrToastMessage(for: ocr))
                } else {
                    loadedAnnotatorImage = output.image
                    annotatorSourceToken = UUID()
                    appState.showToast(L10nCaptureTables.tf("capture.toast.captured_fmt", lang: lang, output.width, output.height))
                }
            }
        }
    }

    private func triggerFullScreenCapture(delaySeconds: Int) {
        isCapturing = true
        let hideDesk = hideDesktopOnCapture
        Task {
            let output = await VisionCaptureBroker.shared.captureFullScreen(
                delaySeconds: delaySeconds,
                hideDesktop: hideDesk
            )
            await MainActor.run {
                isCapturing = false
                guard let output else {
                    appState.showToast(L10nCaptureTables.t("capture.toast.cancelled_or_denied", lang: lang))
                    return
                }
                saveCapturedImage(pngData: output.pngData, image: output.image, mode: output.mode, ocr: nil)
                loadedAnnotatorImage = output.image
                annotatorSourceToken = UUID()
                appState.showToast(L10nCaptureTables.t("capture.toast.fullscreen_saved", lang: lang))
            }
        }
    }

    private func captureSpecificWindow(_ win: ShareableWindowSummary) {
        isCapturing = true
        let hideDesk = hideDesktopOnCapture
        Task {
            let output = await VisionCaptureBroker.shared.captureWindow(
                windowID: win.windowID,
                includeShadow: true,
                hideDesktop: hideDesk
            )
            await MainActor.run {
                isCapturing = false
                guard let output else {
                    appState.showToast(L10nCaptureTables.t("capture.toast.cancelled_or_denied", lang: lang))
                    return
                }
                saveCapturedImage(pngData: output.pngData, image: output.image, mode: .window, ocr: nil)
                loadedAnnotatorImage = output.image
                annotatorSourceToken = UUID()
                appState.showToast(L10nCaptureTables.tf("capture.toast.window_saved_fmt", lang: lang, win.ownerName))
            }
        }
    }

    private func triggerColorSampler() {
        VisionCaptureBroker.shared.sampleScreenColor { picked in
            guard let picked else { return }
            DispatchQueue.main.async {
                sampledColors.removeAll { $0.hexString == picked.hexString }
                sampledColors.insert(picked, at: 0)
                if sampledColors.count > 24 { sampledColors = Array(sampledColors.prefix(24)) }
                persistJSON(sampledColors, key: "sampled_colors_json")
                copyText(picked.hexString)
                tab = .ocrColor
                appState.showToast(L10nCaptureTables.tf("capture.toast.color_copied_fmt", lang: lang, picked.hexString))
            }
        }
    }

    private func runClipboardOCR() {
        guard !isCapturing else { return }
        guard let image = VisionCaptureBroker.shared.clipboardCGImage() else {
            appState.showToast(L10nCaptureTables.t("capture.toast.no_clip_image", lang: lang))
            return
        }
        // The first recognition after an install can take many seconds while the system prepares its model.
        isCapturing = true
        let join = joinOCRLines
        Task.detached(priority: .userInitiated) {
            let ocr = VisionCaptureBroker.shared.recognize(cgImage: image, joinLines: join)
            await MainActor.run {
                isCapturing = false
                appendOCREntry(ocr)
                if CaptureOCRFeedback.shouldCopyText(for: ocr) {
                    copyText(ocr.text)
                }
                appState.showToast(ocrToastMessage(for: ocr))
                tab = .ocrColor
            }
        }
    }

    private func runOCR(on image: CGImage, recordID: UUID) {
        let join = joinOCRLines
        Task.detached(priority: .userInitiated) {
            let ocr = VisionCaptureBroker.shared.recognize(cgImage: image, joinLines: join)
            await MainActor.run {
                appendOCREntry(ocr)
                syncCapturesFromVault()
                if let idx = captures.firstIndex(where: { $0.id == recordID }) {
                    captures[idx].ocrText = ocr.text
                    captures[idx].barcodes = ocr.barcodes
                    persistJSON(captures, key: "captures_index_json")
                }
                if CaptureOCRFeedback.shouldCopyText(for: ocr) {
                    copyText(ocr.text)
                }
                appState.showToast(ocrToastMessage(for: ocr))
                tab = .ocrColor
            }
        }
    }

    private func ocrToastMessage(for ocr: OCRResult) -> String {
        switch CaptureOCRFeedback.classify(ocr) {
        case .copiedText:
            return L10nCaptureTables.tf("capture.toast.ocr_copied_fmt", lang: lang, ocr.text.count)
        case .barcodesOnly:
            return L10nCaptureTables.tf("capture.toast.ocr_qr_only_fmt", lang: lang, ocr.barcodes.count)
        case .empty:
            return L10nCaptureTables.t("capture.toast.ocr_empty", lang: lang)
        }
    }

    private func optimizeClipboardNow() {
        if let res = MediaOptimizerBroker.shared.optimizeClipboardNow(
            preset: optimizerPreset,
            backupDirectory: originalsBackupDirectory()
        ) {
            refreshOptimizationState()
            appState.showToast(L10nCaptureTables.tf("capture.toast.clip_compressed_fmt", lang: lang, res.savingsPercent))
        } else {
            appState.showToast(L10nCaptureTables.t("capture.toast.no_clip_optimize", lang: lang))
        }
    }

    private func chooseWatchFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            watchFolderPath = url.path
            try? host.vault.setKV(pluginID: pluginID, key: "watch_folder", value: url.path)
            MediaOptimizerBroker.shared.startWatchingFolder(
                url,
                preset: optimizerPreset,
                backupDirectory: originalsBackupDirectory()
            ) { _ in
                DispatchQueue.main.async { refreshOptimizationState() }
            }
            appState.showToast(L10nCaptureTables.tf("capture.toast.watch_enabled_fmt", lang: lang, url.lastPathComponent))
        }
    }

    private func pickAndOptimizeFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .heic, .pdf]
        if panel.runModal() == .OK, let url = panel.url {
            if let res = MediaOptimizerBroker.shared.optimizeFile(
                at: url,
                preset: optimizerPreset,
                inPlace: true,
                backupDirectory: originalsBackupDirectory(),
                origin: "manual"
            ) {
                refreshOptimizationState()
                appState.showToast(L10nCaptureTables.tf("capture.toast.file_saved_fmt", lang: lang, M.formatBytes(Int64(res.savedBytes)), url.lastPathComponent))
            }
        }
    }

    private func pickVideoToGIF() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        if panel.runModal() == .OK, let url = panel.url {
            let outURL = url.deletingPathExtension().appendingPathExtension("gif")
            Task {
                let res = await MediaOptimizerBroker.shared.convertVideoToGIF(videoURL: url, fps: 12, maxWidth: 720, outputURL: outURL)
                await MainActor.run {
                    refreshOptimizationState()
                    if let res {
                        appState.showToast(L10nCaptureTables.tf("capture.toast.gif_done_fmt", lang: lang, M.formatBytes(Int64(res.optimizedBytes))))
                    } else {
                        appState.showToast(L10nCaptureTables.t("capture.toast.gif_failed", lang: lang))
                    }
                }
            }
        }
    }

    private func pinImageToScreen(_ cgImage: CGImage) {
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let mousePoint = NSEvent.mouseLocation
        let frame = CaptureDisplayGeometry.pinnedOverlayFrame(
            imageWidth: cgImage.width,
            imageHeight: cgImage.height,
            visibleFrames: visibleFrames,
            preferredPoint: mousePoint
        )
        OverlayPanelManager.shared.show(
            slot: .captureHUD,
            frame: frame,
            appearance: appState.nsAppearance,
            activates: true,
            ignoresMouseEvents: false
        ) {
            PinnedCaptureOverlayView(image: cgImage, lang: lang) {
                OverlayPanelManager.shared.hide(slot: .captureHUD)
            }
        }
        appState.showToast(L10nCaptureTables.t("capture.toast.pinned", lang: lang))
    }

    private func saveCapturedImage(pngData: Data, image: CGImage, mode: CaptureMode, ocr: OCRResult?) {
        let id = UUID()
        let rel = "captures/cap-\(id.uuidString).png"
        guard (try? host.vault.writeVaultData(pngData, pluginID: pluginID, bucket: "data", relativePath: rel)) != nil else {
            appState.showToast(L10nCaptureTables.t("capture.toast.vault_write_failed", lang: lang))
            return
        }
        let rec = CaptureRecord(
            id: id,
            mode: mode,
            width: image.width,
            height: image.height,
            relativePath: rel,
            byteSize: pngData.count,
            ocrText: ocr?.text,
            barcodes: ocr?.barcodes ?? []
        )
        let maxPx = CaptureDisplayGeometry.thumbnailMaxPixelSize()
        if let thumb = VisionCaptureBroker.shared.decodeThumbnail(from: pngData, maxPixelSize: maxPx) {
            thumbnailCache[id] = thumb
        }

        syncCapturesFromVault()
        captures.insert(rec, at: 0)
        let partitioned = CaptureVaultPolicy.partition(records: captures)
        captures = partitioned.kept
        for old in partitioned.evicted {
            thumbnailCache.removeValue(forKey: old.id)
            if let url = try? host.vault.safeVaultFileURL(pluginID: pluginID, bucket: "data", relativePath: old.relativePath) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        selectedCaptureID = rec.id
        persistJSON(captures, key: "captures_index_json")
    }

    /// The menu bar popover also writes this index; re-read it so neither side drops the other's captures.
    private func syncCapturesFromVault() {
        guard let raw = try? host.vault.getKV(pluginID: pluginID, key: "captures_index_json") else { return }
        let res = ResilientListDecoder.decodeList(
            CaptureRecord.self,
            from: raw,
            isValid: { !$0.relativePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        if res.hasLoss {
            try? host.vault.setKV(
                pluginID: pluginID,
                key: ResilientPersistenceGuard.backupKVKey(for: "captures_index_json"),
                value: raw
            )
        }
        guard !res.isCorrupted else { return }
        captures = res.items
    }

    private func deleteCapture(_ rec: CaptureRecord) {
        syncCapturesFromVault()
        thumbnailCache.removeValue(forKey: rec.id)
        if let url = try? host.vault.safeVaultFileURL(pluginID: pluginID, bucket: "data", relativePath: rec.relativePath) {
            try? FileManager.default.removeItem(at: url)
        }
        captures.removeAll { $0.id == rec.id }
        persistJSON(captures, key: "captures_index_json")
    }

    private func loadThumbnailIfNeeded(for rec: CaptureRecord) async {
        guard thumbnailCache[rec.id] == nil else { return }
        let vault = host.vault
        let pid = pluginID
        let rel = rec.relativePath
        let maxPx = CaptureDisplayGeometry.thumbnailMaxPixelSize()
        let decoded: CGImage? = await Task.detached(priority: .utility) {
            guard let data = try? vault.readVaultData(pluginID: pid, bucket: "data", relativePath: rel) else {
                return nil
            }
            return VisionCaptureBroker.shared.decodeThumbnail(from: data, maxPixelSize: maxPx)
        }.value
        if let decoded {
            thumbnailCache[rec.id] = decoded
        }
    }

    private func loadCGImage(for rec: CaptureRecord) -> CGImage? {
        guard let data = try? host.vault.readVaultData(pluginID: pluginID, bucket: "data", relativePath: rec.relativePath),
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private func appendOCREntry(_ ocr: OCRResult) {
        let entry = OCRHistoryEntry(id: UUID(), timestamp: Date(), text: ocr.text, barcodes: ocr.barcodes)
        ocrEntries.insert(entry, at: 0)
        if ocrEntries.count > 20 { ocrEntries = Array(ocrEntries.prefix(20)) }
        persistJSON(ocrEntries, key: "ocr_history_json")
    }

    private func originalsBackupDirectory() -> URL? {
        try? host.vault.safeVaultFileURL(pluginID: pluginID, bucket: "cache", relativePath: "originals")
    }

    private func refreshWindows() {
        Task {
            let list = await VisionCaptureBroker.shared.listShareableWindows()
            await MainActor.run { windows = list }
        }
    }

    private func refreshOptimizationState() {
        optimizationRecords = MediaOptimizerBroker.shared.recentRecords()
        optimizationStats = MediaOptimizerBroker.shared.statsSnapshot()
        persistJSON(optimizationRecords, key: "optimization_records_json")
    }

    private func copyText(_ value: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
    }

    private func persistJSON<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value), let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: key, value: str)
        }
    }

    private func loadPersistedState() {
        hideDesktopOnCapture = (try? host.vault.getKV(pluginID: pluginID, key: "hide_desktop_on_capture")) == "true"
        joinOCRLines = (try? host.vault.getKV(pluginID: pluginID, key: "join_ocr_lines")) == "true"
        autoOptimizeClipboard = (try? host.vault.getKV(pluginID: pluginID, key: "auto_optimize_clipboard")) == "true"
        watchFolderPath = (try? host.vault.getKV(pluginID: pluginID, key: "watch_folder")) ?? ""
        if let rawPreset = try? host.vault.getKV(pluginID: pluginID, key: "optimizer_preset"),
           let parsed = OptimizationPreset(rawValue: rawPreset) {
            optimizerPreset = parsed
        }
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "captures_index_json") {
            let res = ResilientListDecoder.decodeList(
                CaptureRecord.self,
                from: raw,
                isValid: { !$0.relativePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "captures_index_json"),
                    value: raw
                )
            }
            if !res.isCorrupted {
                captures = res.items
                if loadedAnnotatorImage == nil, let first = res.items.first {
                    loadedAnnotatorImage = loadCGImage(for: first)
                    annotatorSourceToken = UUID()
                }
            }
        }
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "ocr_history_json") {
            let res = ResilientListDecoder.decodeList(OCRHistoryEntry.self, from: raw)
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "ocr_history_json"),
                    value: raw
                )
            }
            if !res.isCorrupted {
                ocrEntries = res.items
            }
        }
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "sampled_colors_json") {
            let res = ResilientListDecoder.decodeList(SampledColor.self, from: raw)
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "sampled_colors_json"),
                    value: raw
                )
            }
            if !res.isCorrupted {
                sampledColors = res.items
            }
        }
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "optimization_records_json") {
            let res = ResilientListDecoder.decodeList(
                OptimizationRecord.self,
                from: raw,
                isValid: { !$0.sourceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "optimization_records_json"),
                    value: raw
                )
            }
            if !res.isCorrupted && MediaOptimizerBroker.shared.recentRecords().isEmpty {
                MediaOptimizerBroker.shared.loadHistory(res.items)
            }
        }
        optimizationRecords = MediaOptimizerBroker.shared.recentRecords()
        optimizationStats = MediaOptimizerBroker.shared.statsSnapshot()
    }
}

/// OverlayPanelManager.captureHUD floating pinned screenshot view.
private struct PinnedCaptureOverlayView: View {
    let image: CGImage
    let lang: ResolvedLanguage
    let onClose: () -> Void
    @State private var opacity: Double = 0.96

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Glyph("pin.fill", 11).foregroundStyle(FlagshipPalette.rose)
                Text(verbatim: "\(image.width)×\(image.height)")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ink)
                Slider(value: $opacity, in: 0.35...1.0)
                    .tint(FlagshipPalette.rose)
                    .frame(width: 82)
                Spacer()
                Tool("doc.on.doc", L10nCaptureTables.t("capture.pin.copy", lang: lang), side: 22) {
                    if let png = VisionCaptureBroker.shared.encodePNG(image) {
                        VisionCaptureBroker.shared.copyPNGToClipboard(png)
                    }
                }
                Tool("xmark", L10nCaptureTables.t("capture.pin.close", lang: lang), side: 22, action: onClose)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)

            Image(decorative: image, scale: 1.0)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(M.shape(10))
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
        .opacity(opacity)
        .crystal(.floating, 16)
    }
}

/// Compact menu bar popover (376x590) capture/OCR/compression controls.
struct CapturePopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var statusText: String = ""
    @State private var lastColor: SampledColor?
    @State private var stats = MediaOptimizerBroker.shared.statsSnapshot()

    private var lang: ResolvedLanguage { appState.lang }
    private let pluginID = FlagshipCatalog.captureID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Glyph("viewfinder", 16)
                    .foregroundStyle(FlagshipPalette.rose)
                    .frame(width: 30, height: 30)
                    .background(FlagshipPalette.rose.opacity(0.14), in: M.shape(8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10nCaptureTables.t("capture.pop.title", lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(L10nCaptureTables.tf("capture.pop.saved_fmt", lang: lang, M.formatBytes(stats.totalSavedBytes)))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                }
                Spacer()
                StatusPill(label: String(format: "-%.0f%%", stats.overallSavingsPercent), tone: .ok)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                Action("rectangle.dashed", L10nCaptureTables.t("capture.pop.area", lang: lang), kind: .primary, expand: true) {
                    Task {
                        if let out = await VisionCaptureBroker.shared.captureInteractive(mode: .area) {
                            await MainActor.run {
                                persistPopoverCapture(out)
                                statusText = "\(out.width)×\(out.height) PNG"
                            }
                        } else {
                            await MainActor.run {
                                statusText = L10nCaptureTables.t("capture.toast.cancelled_or_denied", lang: lang)
                            }
                        }
                    }
                }
                Action("text.viewfinder", L10nCaptureTables.t("capture.pop.ocr", lang: lang), kind: .selected, expand: true) {
                    Task {
                        if let out = await VisionCaptureBroker.shared.captureInteractive(mode: .ocrArea) {
                            await MainActor.run {
                                persistPopoverCapture(out)
                                if let ocr = out.ocr {
                                    switch CaptureOCRFeedback.classify(ocr) {
                                    case .copiedText:
                                        statusText = ocr.text.prefix(48).description
                                    case .barcodesOnly:
                                        statusText = L10nCaptureTables.tf("capture.toast.ocr_qr_only_fmt", lang: lang, ocr.barcodes.count)
                                    case .empty:
                                        statusText = L10nCaptureTables.t("capture.toast.ocr_empty", lang: lang)
                                    }
                                }
                            }
                        } else {
                            await MainActor.run {
                                statusText = L10nCaptureTables.t("capture.toast.cancelled_or_denied", lang: lang)
                            }
                        }
                    }
                }
                Action("eyedropper.halffull", L10nCaptureTables.t("capture.pop.loupe", lang: lang), kind: .soft, expand: true) {
                    VisionCaptureBroker.shared.sampleScreenColor { col in
                        DispatchQueue.main.async {
                            lastColor = col
                            if let hex = col?.hexString {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(hex, forType: .string)
                                statusText = hex
                            }
                        }
                    }
                }
                Action("arrow.down.right.and.arrow.up.left", L10nCaptureTables.t("capture.pop.compress", lang: lang), kind: .soft, expand: true) {
                    if let res = MediaOptimizerBroker.shared.optimizeClipboardNow() {
                        stats = MediaOptimizerBroker.shared.statsSnapshot()
                        statusText = "-\(String(format: "%.1f%%", res.savingsPercent)) (\(M.formatBytes(Int64(res.savedBytes))))"
                    } else {
                        statusText = L10nCaptureTables.t("capture.toast.no_clip_optimize", lang: lang)
                    }
                }
            }

            if let col = lastColor {
                HStack(spacing: 8) {
                    M.shape(6)
                        .fill(Color(red: col.r, green: col.g, blue: col.b))
                        .frame(width: 22, height: 22)
                    Text("\(col.hexString) · \(col.oklchString)")
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(9)
                .background(M.over, in: M.shape(10))
            }

            if !statusText.isEmpty {
                Text(statusText)
                    .font(M.Fonts.caption.monospacedDigit())
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(16))
    }

    private func persistPopoverCapture(_ output: CaptureOutput) {
        let id = UUID()
        let rel = "captures/cap-\(id.uuidString).png"
        guard (try? host.vault.writeVaultData(output.pngData, pluginID: pluginID, bucket: "data", relativePath: rel)) != nil else {
            return
        }
        var records: [CaptureRecord] = []
        var canOverwriteIndex = true
        if let raw = try? host.vault.getKV(pluginID: pluginID, key: "captures_index_json") {
            let res = ResilientListDecoder.decodeList(
                CaptureRecord.self,
                from: raw,
                isValid: { !$0.relativePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            )
            if res.hasLoss {
                let backedUp = (try? host.vault.setKV(
                    pluginID: pluginID,
                    key: ResilientPersistenceGuard.backupKVKey(for: "captures_index_json"),
                    value: raw
                )) != nil
                if !backedUp || res.isCorrupted {
                    canOverwriteIndex = false
                }
            }
            if !res.isCorrupted {
                records = res.items
            }
        }
        let rec = CaptureRecord(
            id: id,
            mode: output.mode,
            width: output.width,
            height: output.height,
            relativePath: rel,
            byteSize: output.pngData.count,
            ocrText: output.ocr?.text,
            barcodes: output.ocr?.barcodes ?? []
        )
        records.insert(rec, at: 0)
        let partitioned = CaptureVaultPolicy.partition(records: records)
        for old in partitioned.evicted {
            if let url = try? host.vault.safeVaultFileURL(pluginID: pluginID, bucket: "data", relativePath: old.relativePath) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if canOverwriteIndex,
           let data = try? JSONEncoder().encode(partitioned.kept),
           let str = String(data: data, encoding: .utf8) {
            try? host.vault.setKV(pluginID: pluginID, key: "captures_index_json", value: str)
        }
    }
}
