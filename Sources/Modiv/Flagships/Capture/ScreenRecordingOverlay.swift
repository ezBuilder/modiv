import AppKit
import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI

@MainActor
final class ScreenRecordingCoordinator: ObservableObject {
    @Published private(set) var phase: ScreenRecordingPhase = .idle
    @Published var includeSystemAudio: Bool = false
    @Published var includeMicrophone: Bool = false
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var lastOutputURL: URL?

    private var sm = ScreenRecordingStateMachine()
    private var timer: Timer?
    private var activeLang: ResolvedLanguage = .en
    private var activeAppearance: NSAppearance?
    private var onToast: ((String) -> Void)?

    var isActive: Bool { phase.isActive }
    var formattedElapsed: String { ScreenRecordingFilePolicy.formatElapsed(elapsedSeconds) }

    func startFullScreen(lang: ResolvedLanguage, appearance: NSAppearance?, onToast: @escaping (String) -> Void) {
        activeLang = lang; activeAppearance = appearance; self.onToast = onToast
        Task { await prepareAndStart(target: .fullScreen(displayID: nil)) }
    }

    func startWindow(windowID: CGWindowID, title: String, lang: ResolvedLanguage, appearance: NSAppearance?, onToast: @escaping (String) -> Void) {
        activeLang = lang; activeAppearance = appearance; self.onToast = onToast
        Task { await prepareAndStart(target: .window(windowID: windowID, title: title)) }
    }

    func beginRegionSelection(lang: ResolvedLanguage, appearance: NSAppearance?, onToast: @escaping (String) -> Void) {
        guard !isActive else { return }
        activeLang = lang; activeAppearance = appearance; self.onToast = onToast
        Task {
            guard await verifyPermissions() else { return }
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first else {
                handleFailure(.invalidRegion); return
            }
            sm.beginSelection(); phase = sm.phase
            let frame = screen.frame
            OverlayPanelManager.shared.show(slot: .captureHUD, frame: frame, appearance: appearance, activates: true, ignoresMouseEvents: false, onEscape: { [weak self] in self?.cancelRecording() }) {
                ScreenRecordingRegionView(screenSize: frame.size, lang: lang, onCancel: { [weak self] in self?.cancelRecording() }) { [weak self] local in
                    guard let self else { return }
                    let appKit = CGRect(x: frame.minX + local.minX, y: frame.maxY - local.maxY, width: local.width, height: local.height)
                    let global = CaptureDisplayGeometry.globalTopLeftRect(fromAppKitRect: appKit, primaryDisplayHeight: VisionCaptureBroker.shared.primaryDisplayHeight())
                    OverlayPanelManager.shared.hide(slot: .captureHUD)
                    Task { await self.prepareAndStart(target: .region(globalTopLeftRect: global)) }
                }
            }
        }
    }

    func stopRecording() {
        guard case .recording = phase else { return }
        stopTimer(); sm.beginFinalizing(); phase = sm.phase
        Task {
            let res = await ScreenRecordingBroker.shared.stop()
            OverlayPanelManager.shared.hide(slot: .captureHUD)
            switch res {
            case .success(let info):
                lastOutputURL = info.outputURL; elapsedSeconds = info.durationSeconds
                sm.complete(outputURL: info.outputURL, durationSeconds: info.durationSeconds, byteSize: info.byteSize)
                phase = sm.phase
                onToast?(L10nCaptureTables.tf("capture.rec.toast_saved_fmt", lang: activeLang, info.outputURL.lastPathComponent))
            case .failure(let err): handleFailure(err)
            }
        }
    }

    func cancelRecording() {
        stopTimer(); OverlayPanelManager.shared.hide(slot: .captureHUD)
        Task {
            await ScreenRecordingBroker.shared.cancel()
            sm.cancel(); phase = sm.phase; elapsedSeconds = 0
            onToast?(L10nCaptureTables.t("capture.rec.toast_cancelled", lang: activeLang))
        }
    }

    func revealLastRecording() {
        if let url = lastOutputURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func verifyPermissions() async -> Bool {
        let screenState = PermissionCenter.shared.status(for: .screenRecording).state
        guard screenState == .granted else { handleFailure(.screenRecordingPermissionDenied); return false }
        var micState = PermissionCenter.shared.status(for: .microphone).state
        if includeMicrophone && micState == .notDetermined {
            micState = await PermissionCenter.shared.request(.microphone, prompt: true)
        }
        if let err = ScreenRecordingPermissionPolicy.evaluate(screenRecording: screenState, microphone: micState, wantsMicrophone: includeMicrophone) {
            handleFailure(err); return false
        }
        return true
    }

    private func prepareAndStart(target: ScreenRecordingTarget) async {
        guard await verifyPermissions() else { return }
        let cfg = ScreenRecordingConfig(includeSystemAudio: includeSystemAudio, includeMicrophone: includeMicrophone)
        let exclude = OverlayPanelManager.shared.windowNumber(for: .captureHUD).map { [$0] } ?? []
        let res = await ScreenRecordingBroker.shared.start(target: target, config: cfg, excludingWindowIDs: exclude) { [weak self] err in
            Task { @MainActor in self?.handleFailure(err) }
        }
        switch res {
        case .success(let start):
            elapsedSeconds = 0; sm.startRecording(at: start); phase = sm.phase
            stopTimer()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, case .recording = self.phase else { return }
                    self.elapsedSeconds = max(0, Date().timeIntervalSince(start))
                }
            }
            showHUD()
        case .failure(let err): handleFailure(err)
        }
    }

    private func handleFailure(_ err: ScreenRecordingError) {
        stopTimer(); OverlayPanelManager.shared.hide(slot: .captureHUD)
        sm.fail(err); phase = sm.phase
        onToast?(L10nCaptureTables.t(err.localizationKey, lang: activeLang))
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    private func showHUD() {
        let vis = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let sz = CGSize(width: 286, height: 48)
        let frame = CGRect(x: vis.midX - sz.width / 2, y: vis.minY + 32, width: sz.width, height: sz.height)
        OverlayPanelManager.shared.show(slot: .captureHUD, frame: frame, appearance: activeAppearance, activates: false, ignoresMouseEvents: false, onEscape: { [weak self] in self?.cancelRecording() }) {
            ScreenRecordingHUDView(coordinator: self, lang: activeLang)
        }
    }
}

private struct ScreenRecordingRegionView: View {
    let screenSize: CGSize
    let lang: ResolvedLanguage
    let onCancel: () -> Void
    let onSelected: (CGRect) -> Void
    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    private var sel: CGRect? {
        guard let a = dragStart, let b = dragCurrent else { return nil }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { ctx, size in
                var p = Path(CGRect(origin: .zero, size: size))
                if let r = sel { p.addRect(r) }
                ctx.fill(p, with: .color(Color.black.opacity(0.32)), style: FillStyle(eoFill: true))
                if let r = sel { ctx.stroke(Path(roundedRect: r, cornerRadius: 4), with: .color(FlagshipPalette.rose), style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
            }
            .frame(width: screenSize.width, height: screenSize.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in if dragStart == nil { dragStart = v.startLocation }; dragCurrent = v.location }
                .onEnded { v in
                    let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y), width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                    dragStart = nil; dragCurrent = nil
                    if r.width >= 32 && r.height >= 32 { onSelected(r) }
                })

            HStack(spacing: 10) {
                Glyph("record.circle.fill", 13).foregroundStyle(FlagshipPalette.rose)
                Text(L10nCaptureTables.t("capture.rec.select_hint", lang: lang)).font(M.Fonts.label).foregroundStyle(M.ink)
                if let r = sel { StatusPill(label: "\(Int(r.width.rounded()))x\(Int(r.height.rounded())) pt", tone: .accent) }
                Tool("xmark", L10nCaptureTables.t("capture.rec.cancel", lang: lang), side: 22, action: onCancel)
            }
            .padding(.horizontal, 14).padding(.vertical, 8).crystal(.floating, 14).padding(.top, 42)
        }
    }
}

private struct ScreenRecordingHUDView: View {
    @ObservedObject var coordinator: ScreenRecordingCoordinator
    let lang: ResolvedLanguage

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(FlagshipPalette.rose).frame(width: 10, height: 10)
            Text(coordinator.formattedElapsed).font(M.Fonts.metric.monospacedDigit()).foregroundStyle(M.ink)
            if coordinator.includeSystemAudio { Glyph("speaker.wave.2.fill", 12).foregroundStyle(M.sub) }
            if coordinator.includeMicrophone { Glyph("mic.fill", 12).foregroundStyle(M.sub) }
            Spacer(minLength: 6)
            if coordinator.phase == .finalizing {
                Text(L10nCaptureTables.t("capture.rec.saving", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
            } else {
                Action("stop.fill", L10nCaptureTables.t("capture.rec.stop", lang: lang), kind: .primary) { coordinator.stopRecording() }
                Tool("xmark", L10nCaptureTables.t("capture.rec.cancel", lang: lang), side: 24) { coordinator.cancelRecording() }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8).crystal(.floating, 14)
    }
}
