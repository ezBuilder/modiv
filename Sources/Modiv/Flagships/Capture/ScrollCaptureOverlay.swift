import AppKit
import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI

/// Live state published by `ScrollCaptureCoordinator` for both the Studio view and the floating HUD.
public enum ScrollCapturePhase: Equatable {
    case idle
    case selecting
    case capturing
    case failed(ScrollStitchFailure, hasPartial: Bool)
}

/// Manages the end-to-end scrolling capture flow:
/// permission check -> region selection overlay -> ScreenCaptureKit polling + pure-Swift stitching -> finalize/cancel.
@MainActor
final class ScrollCaptureCoordinator: ObservableObject {
    @Published private(set) var phase: ScrollCapturePhase = .idle
    @Published private(set) var snapshot = ScrollCaptureStatusSnapshot(
        frameCount: 0,
        acceptedCount: 0,
        ignoredNoMotionCount: 0,
        ignoredRewindCount: 0,
        width: 0,
        totalHeight: 0,
        estimatedBytes: 0,
        stickyTop: 0,
        stickyBottom: 0,
        lastFailure: nil
    )
    @Published private(set) var lastNoticeKey: String?

    /// Replaced, never reused, so a frame still being matched cannot leak into the next capture.
    private var stitcher = ScrollCaptureStitcher()
    private var captureTask: Task<Void, Never>?
    private var selectedAppKitRect: CGRect = .zero
    private var selectedGlobalTopLeftRect: CGRect = .zero
    private var onComplete: ((CaptureOutput) -> Void)?
    private var onCancel: (() -> Void)?
    private var onPermissionDenied: (() -> Void)?
    private var onFailureToast: ((ScrollStitchFailure) -> Void)?
    private var currentLang: ResolvedLanguage = .en
    private var currentAppearance: NSAppearance?

    var isActive: Bool {
        phase != .idle
    }

    func beginSelection(
        lang: ResolvedLanguage,
        appearance: NSAppearance?,
        onComplete: @escaping (CaptureOutput) -> Void,
        onCancel: @escaping () -> Void,
        onPermissionDenied: @escaping () -> Void,
        onFailureToast: @escaping (ScrollStitchFailure) -> Void
    ) {
        guard PermissionCenter.shared.isGranted(.screenRecording) else {
            onPermissionDenied()
            return
        }
        stopTaskOnly()
        stitcher = ScrollCaptureStitcher()
        currentLang = lang
        currentAppearance = appearance
        self.onComplete = onComplete
        self.onCancel = onCancel
        self.onPermissionDenied = onPermissionDenied
        self.onFailureToast = onFailureToast
        snapshot = stitcher.statusSnapshot()
        lastNoticeKey = nil
        phase = .selecting

        let mouse = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else {
            cancel()
            return
        }

        let screenFrame = screen.frame
        OverlayPanelManager.shared.show(
            slot: .captureHUD,
            frame: screenFrame,
            appearance: appearance,
            activates: true,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in
                self?.cancel()
            }
        ) {
            ScrollRegionSelectionView(
                screenSize: screenFrame.size,
                lang: lang,
                onCancel: { [weak self] in
                    self?.cancel()
                },
                onSelected: { [weak self] localTopLeftRect in
                    guard let self else { return }
                    let appKitRect = CGRect(
                        x: screenFrame.minX + localTopLeftRect.minX,
                        y: screenFrame.maxY - localTopLeftRect.maxY,
                        width: localTopLeftRect.width,
                        height: localTopLeftRect.height
                    )
                    self.startCapturing(appKitRect: appKitRect)
                }
            )
        }
    }

    func startCapturing(appKitRect: CGRect) {
        guard PermissionCenter.shared.isGranted(.screenRecording) else {
            phase = .idle
            OverlayPanelManager.shared.hide(slot: .captureHUD)
            onPermissionDenied?()
            return
        }

        let primaryHeight = VisionCaptureBroker.shared.primaryDisplayHeight()
        let globalTopLeft = CaptureDisplayGeometry.globalTopLeftRect(
            fromAppKitRect: appKitRect,
            primaryDisplayHeight: primaryHeight
        )
        selectedAppKitRect = appKitRect
        selectedGlobalTopLeftRect = globalTopLeft
        stitcher = ScrollCaptureStitcher()
        snapshot = stitcher.statusSnapshot()
        lastNoticeKey = nil
        phase = .capturing

        showHUDPanel()
        startPollingLoop()
    }

    func finishAndSave() {
        stopTaskOnly()
        guard let finalImage = stitcher.finalizeCGImage(),
              let pngData = VisionCaptureBroker.shared.encodePNG(finalImage) else {
            let failure = snapshot.lastFailure ?? .noOverlap
            phase = .idle
            OverlayPanelManager.shared.hide(slot: .captureHUD)
            onFailureToast?(failure)
            return
        }
        VisionCaptureBroker.shared.copyPNGToClipboard(pngData)
        let output = CaptureOutput(
            image: finalImage,
            pngData: pngData,
            width: finalImage.width,
            height: finalImage.height,
            mode: .scrollArea,
            ocr: nil
        )
        phase = .idle
        OverlayPanelManager.shared.hide(slot: .captureHUD)
        stitcher = ScrollCaptureStitcher()
        onComplete?(output)
    }

    func cancel() {
        guard phase != .idle else { return }
        stopTaskOnly()
        phase = .idle
        OverlayPanelManager.shared.hide(slot: .captureHUD)
        stitcher = ScrollCaptureStitcher()
        onCancel?()
    }

    private func stopTaskOnly() {
        captureTask?.cancel()
        captureTask = nil
    }

    private func showHUDPanel() {
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        let hudFrame = CaptureDisplayGeometry.scrollHUDFrame(
            selectionAppKitRect: selectedAppKitRect,
            visibleFrames: visibleFrames,
            hudSize: CGSize(width: 396, height: 66)
        )
        OverlayPanelManager.shared.show(
            slot: .captureHUD,
            frame: hudFrame,
            appearance: currentAppearance,
            activates: false,
            ignoresMouseEvents: false,
            onEscape: { [weak self] in
                self?.cancel()
            }
        ) {
            ScrollCaptureHUDView(
                coordinator: self,
                lang: self.currentLang
            )
        }
    }

    private func startPollingLoop() {
        stopTaskOnly()
        captureTask = Task { @MainActor [weak self] in
            // Allow the selection overlay to disappear before capturing the first clean frame.
            try? await Task.sleep(for: .milliseconds(120))
            while let self, !Task.isCancelled, self.phase == .capturing {
                let hudWindowID = OverlayPanelManager.shared.windowNumber(for: .captureHUD)
                let excluded = hudWindowID.map { [$0] } ?? []
                let captureResult = await VisionCaptureBroker.shared.captureRegionImage(
                    globalTopLeftRect: self.selectedGlobalTopLeftRect,
                    excludingWindowIDs: excluded
                )
                guard !Task.isCancelled, self.phase == .capturing else { break }

                switch captureResult {
                case .failure(let err):
                    if err == .permissionDenied {
                        self.phase = .idle
                        OverlayPanelManager.shared.hide(slot: .captureHUD)
                        self.onPermissionDenied?()
                        return
                    }
                    let hasPartial = self.stitcher.currentTotalHeight > 0
                    self.phase = .failed(.emptyFrame, hasPartial: hasPartial)
                    self.onFailureToast?(.emptyFrame)
                    return

                case .success(let cgImage):
                    let stitcher = self.stitcher
                    let status = await Task.detached(priority: .userInitiated) {
                        stitcher.append(cgImage: cgImage)
                    }.value
                    guard !Task.isCancelled, self.phase == .capturing else { return }
                    self.snapshot = self.stitcher.statusSnapshot()
                    switch status {
                    case .initialized:
                        self.lastNoticeKey = "capture.scroll.status_started"
                    case .appended:
                        self.lastNoticeKey = "capture.scroll.status_capturing"
                    case .ignoredNoMotion:
                        self.lastNoticeKey = "capture.scroll.status_scroll_hint"
                    case .ignoredRewind:
                        self.lastNoticeKey = "capture.scroll.status_rewind_ignored"
                    case .failed(.noOverlap), .failed(.ambiguousPattern):
                        // Nothing was appended. Scrolling back to the last matched part resumes the capture.
                        self.lastNoticeKey = "capture.scroll.status_lost"
                    case .failed(let failure):
                        let hasPartial = self.stitcher.currentTotalHeight > 0
                        self.phase = .failed(failure, hasPartial: hasPartial)
                        self.onFailureToast?(failure)
                        return
                    }
                }

                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }

    static func failureMessageKey(for failure: ScrollStitchFailure) -> String {
        switch failure {
        case .noOverlap:
            return "capture.scroll.err_no_overlap"
        case .ambiguousPattern:
            return "capture.scroll.err_ambiguous"
        case .heightLimitReached:
            return "capture.scroll.err_height_limit"
        case .memoryLimitReached:
            return "capture.scroll.err_memory_limit"
        case .widthMismatch, .emptyFrame:
            return "capture.scroll.err_capture_failed"
        }
    }
}

// MARK: - Full-Screen Region Selection Overlay

private struct ScrollRegionSelectionView: View {
    let screenSize: CGSize
    let lang: ResolvedLanguage
    let onCancel: () -> Void
    let onSelected: (CGRect) -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var keyMonitor: Any?
    @State private var hostContext = ScrollOverlayKeyContext()

    private let minSide: CGFloat = 48

    private var selectionRect: CGRect? {
        guard let s = dragStart, let c = dragCurrent else { return nil }
        return CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Subtle dim mask with cutout around the active selection.
            Canvas { ctx, size in
                var path = Path(CGRect(origin: .zero, size: size))
                if let rect = selectionRect {
                    path.addRect(rect)
                }
                ctx.fill(path, with: .color(Color.black.opacity(0.32)), style: FillStyle(eoFill: true))
                if let rect = selectionRect {
                    ctx.stroke(
                        Path(roundedRect: rect, cornerRadius: 4),
                        with: .color(FlagshipPalette.primary),
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                    )
                }
            }
            .frame(width: screenSize.width, height: screenSize.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil {
                            dragStart = value.startLocation
                        }
                        dragCurrent = value.location
                    }
                    .onEnded { value in
                        let rect = CGRect(
                            x: min(value.startLocation.x, value.location.x),
                            y: min(value.startLocation.y, value.location.y),
                            width: abs(value.location.x - value.startLocation.x),
                            height: abs(value.location.y - value.startLocation.y)
                        )
                        dragStart = nil
                        dragCurrent = nil
                        if rect.width >= minSide && rect.height >= minSide {
                            onSelected(rect)
                        }
                    }
            )

            // Top instruction pill
            HStack(spacing: 10) {
                Glyph("arrow.up.and.down.text.horizontal", 13)
                    .foregroundStyle(FlagshipPalette.primary)
                Text(L10nCaptureTables.t("capture.scroll.select_hint", lang: lang))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                if let rect = selectionRect {
                    StatusPill(
                        label: "\(Int(rect.width.rounded()))×\(Int(rect.height.rounded())) pt",
                        tone: .accent
                    )
                }
                Tool("xmark", L10nCaptureTables.t("capture.scroll.cancel", lang: lang), side: 22, action: onCancel)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .crystal(.floating, 14)
            .padding(.top, 42)
        }
        .background(ScrollOverlayHostReader(context: hostContext))
        .onAppear { installEscMonitor() }
        .onDisappear { removeEscMonitor() }
    }

    private func installEscMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Strictly scope to this overlay's own window.
            guard let win = hostContext.view?.window, event.window === win else { return event }
            if event.keyCode == 53 {
                onCancel()
                return nil
            }
            return event
        }
    }

    private func removeEscMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Non-Overlapping Floating Progress HUD

private struct ScrollCaptureHUDView: View {
    @ObservedObject var coordinator: ScrollCaptureCoordinator
    let lang: ResolvedLanguage

    @State private var keyMonitor: Any?
    @State private var hostContext = ScrollOverlayKeyContext()

    var body: some View {
        HStack(spacing: 10) {
            statusIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)

                Text(metricsLine)
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if case .failed(_, let hasPartial) = coordinator.phase {
                if hasPartial {
                    Action("checkmark.circle.fill", L10nCaptureTables.t("capture.scroll.save_partial", lang: lang), kind: .primary) {
                        coordinator.finishAndSave()
                    }
                }
                Tool("xmark", L10nCaptureTables.t("capture.scroll.close", lang: lang), side: 26) {
                    coordinator.cancel()
                }
            } else {
                Action("checkmark.circle.fill", L10nCaptureTables.t("capture.scroll.done", lang: lang), kind: .primary) {
                    coordinator.finishAndSave()
                }
                .disabled(coordinator.snapshot.totalHeight <= 0)

                Tool("xmark", L10nCaptureTables.t("capture.scroll.cancel", lang: lang), side: 26) {
                    coordinator.cancel()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .crystal(.floating, 14)
        .background(ScrollOverlayHostReader(context: hostContext))
        .onAppear { installEscMonitor() }
        .onDisappear { removeEscMonitor() }
    }

    @ViewBuilder
    private var statusIcon: some View {
        if case .failed = coordinator.phase {
            Glyph("exclamationmark.triangle.fill", 16)
                .foregroundStyle(FlagshipPalette.amber)
                .frame(width: 28, height: 28)
                .background(FlagshipPalette.amber.opacity(0.16), in: M.shape(8))
        } else {
            Glyph("arrow.up.and.down.text.horizontal", 15)
                .foregroundStyle(FlagshipPalette.primary)
                .frame(width: 28, height: 28)
                .background(FlagshipPalette.primary.opacity(0.14), in: M.shape(8))
        }
    }

    private var statusTitle: String {
        if case .failed(let failure, _) = coordinator.phase {
            return L10nCaptureTables.t(ScrollCaptureCoordinator.failureMessageKey(for: failure), lang: lang)
        }
        let key = coordinator.lastNoticeKey ?? "capture.scroll.status_started"
        return L10nCaptureTables.t(key, lang: lang)
    }

    private var metricsLine: String {
        let s = coordinator.snapshot
        let mb = Double(s.estimatedBytes) / (1024.0 * 1024.0)
        return L10nCaptureTables.tf(
            "capture.scroll.metrics_fmt",
            lang: lang,
            s.acceptedCount,
            s.totalHeight,
            mb
        )
    }

    private func installEscMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Strictly scope to this HUD panel's own window.
            guard let win = hostContext.view?.window, event.window === win else { return event }
            if event.keyCode == 53 {
                coordinator.cancel()
                return nil
            }
            return event
        }
    }

    private func removeEscMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

private final class ScrollOverlayKeyContext {
    weak var view: NSView?
}

private struct ScrollOverlayHostReader: NSViewRepresentable {
    let context: ScrollOverlayKeyContext

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        context.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context _: Context) {
        context.view = nsView
    }
}
