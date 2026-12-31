import CoreGraphics
import ModivBrokers
import ModivCore
import SwiftUI

/// 선택된 디스플레이 상단 원클릭 제어 스트립 (주 디스플레이 지정 · HDR · 음소거 · 대기 · 설정 보호).
struct DisplayQuickActionsBar: View {
    let node: DisplayTopologyNode
    let snapshot: DDCHardwareSnapshot?
    let isMuted: Bool
    let isProbing: Bool
    let lang: ResolvedLanguage
    let onSetMain: () -> Void
    let onToggleHDR: (Bool) -> Void
    let onToggleMute: (Bool) -> Void
    let onStandby: () -> Void
    let onToggleProtection: (Bool) -> Void
    let onResyncHardware: () -> Void

    var body: some View {
        FlowChipLayout(spacing: 8, rowSpacing: 8) {
            if !node.isMain {
                Action("star.fill", L10n.t("display.quick.set_main", lang: lang), kind: .primary) {
                    onSetMain()
                }
            } else {
                HStack(spacing: 5) {
                    Glyph("star.fill", 10.5)
                    Text(L10n.t("display.quick.main_display", lang: lang))
                        .font(M.Fonts.small)
                        .lineLimit(1)
                }
                .foregroundStyle(M.accent)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(M.accent.opacity(0.14), in: M.shape(9))
            }

            if node.supportsHDR {
                Action(
                    node.isHDREnabled ? "sparkles" : "sun.max",
                    node.isHDREnabled ? L10n.t("display.quick.hdr_on", lang: lang) : L10n.t("display.quick.enable_hdr", lang: lang),
                    kind: node.isHDREnabled ? .selected : .soft
                ) {
                    onToggleHDR(!node.isHDREnabled)
                }
            }

            if !node.isBuiltIn && node.supportsDDC {
                let muteSupported = snapshot?.audioMuteSupported ?? true
                Action(
                    isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    isMuted ? L10n.t("display.quick.muted", lang: lang) : L10n.t("display.quick.mute", lang: lang),
                    kind: isMuted ? .selected : .soft
                ) {
                    onToggleMute(!isMuted)
                }
                .disabled(!muteSupported)
                .opacity(muteSupported ? 1.0 : 0.45)

                Action("moon.zzz.fill", L10n.t("display.quick.standby", lang: lang), kind: .soft) {
                    onStandby()
                }
            }

            Action(
                node.isProtected ? "lock.shield.fill" : "lock.shield",
                node.isProtected ? L10n.t("display.quick.protected", lang: lang) : L10n.t("display.quick.protect_settings", lang: lang),
                kind: node.isProtected ? .selected : .soft
            ) {
                onToggleProtection(!node.isProtected)
            }

            if !node.isBuiltIn && node.supportsDDC {
                Action(
                    "arrow.triangle.2.circlepath",
                    L10n.t("display.quick.sync_hw_ddc", lang: lang),
                    kind: .soft
                ) {
                    onResyncHardware()
                }
                .disabled(isProbing)
                .opacity(isProbing ? 0.65 : 1.0)
            }
        }
        .transaction { $0.animation = nil }
    }
}

/// 화면 회전(0/90/180/270°) 및 디스플레이 미러링 제어 섹션.
struct DisplayRotationAndMirrorSection: View {
    let selected: DisplayTopologyNode
    let allNodes: [DisplayTopologyNode]
    let lang: ResolvedLanguage
    let onRotate: (Int) -> Void
    let onSetMirror: (CGDirectDisplayID?) -> Void

    private let angles = [0, 90, 180, 270]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FlagshipSectionCard(
                title: L10n.t("display.rot.title", lang: lang),
                icon: "rotate.right",
                tint: FlagshipPalette.indigo
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(L10n.t("display.rot.orientation", lang: lang))
                            .font(M.Fonts.label)
                            .foregroundStyle(M.sub)
                        Spacer()
                        HStack(spacing: 6) {
                            ForEach(angles, id: \.self) { angle in
                                let active = selected.rotationDegrees == angle
                                Action(
                                    angle == 0 ? "rectangle" : "rotate.right",
                                    "\(angle)°",
                                    kind: active ? .primary : .soft
                                ) {
                                    onRotate(angle)
                                }
                            }
                        }
                    }

                    let others = allNodes.filter { $0.id != selected.id }
                    if !others.isEmpty {
                        HStack(spacing: 8) {
                            Text(L10n.t("display.rot.mirroring", lang: lang))
                                .font(M.Fonts.label)
                                .foregroundStyle(M.sub)
                            Spacer()
                            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                                Action(
                                    "rectangle.split.2x1",
                                    L10n.t("display.rot.extended", lang: lang),
                                    kind: !selected.isMirrored ? .selected : .soft
                                ) {
                                    onSetMirror(nil)
                                }
                                ForEach(others) { other in
                                    let isMirroringThis = selected.mirrorMasterID == other.id
                                    Action(
                                        "rectangle.on.rectangle",
                                        L10n.tf("display.rot.mirror_of", lang: lang, other.name),
                                        kind: isMirroringThis ? .primary : .soft
                                    ) {
                                        onSetMirror(other.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// 화질 미세 조정(RGB 게인 · 색온도 · 선명도), ColorSync ICC 프로필, 공장 초기화, raw VCP 콘솔 탭.
struct DisplayColorAndDDCProTab: View {
    let selected: DisplayTopologyNode
    let snapshot: DDCHardwareSnapshot?
    let lang: ResolvedLanguage

    @Binding var redGain: Double
    @Binding var greenGain: Double
    @Binding var blueGain: Double
    @Binding var sharpnessValue: Double
    @Binding var sharpnessMax: Int
    @Binding var activeColorPreset: UInt16?

    let colorProfiles: [ColorSyncProfileInfo]
    let currentProfileURL: URL?
    let currentProfileName: String

    let onRGBChange: () -> Void
    let onSharpnessChange: (Int) -> Void
    let onSelectColorPreset: (DDCColorPreset) -> Void
    let onSelectColorProfile: (URL?) -> Void
    let onFactoryReset: (DDCFactoryResetKind) -> Void
    let onResetGamma: () -> Void
    let onToast: (String) -> Void

    @State private var confirmFullReset: Bool = false
    @State private var vcpHexInput: String = "10"
    @State private var vcpWriteValue: String = ""
    @State private var vcpLastResult: String = ""
    @State private var vcpBusy: Bool = false

    private let quickVCPCodes: [(hex: String, labelKey: String)] = [
        ("10", "display.report.attr.brightness"),
        ("12", "display.report.attr.contrast"),
        ("14", "display.pro.color_temp"),
        ("60", "display.report.attr.input"),
        ("62", "display.ctrl.speaker_vol"),
        ("87", "display.pro.sharpness"),
        ("D6", "display.quick.standby")
    ]

    private func quickVCPLabel(hex: String, labelKey: String) -> String {
        switch hex {
        case "10": return "\(L10n.t("display.report.attr.brightness", lang: lang)) 0x10"
        case "12": return "\(L10n.t("display.report.attr.contrast", lang: lang)) 0x12"
        case "14": return "VCP 0x14"
        case "60": return "\(L10n.t("display.report.attr.input", lang: lang)) 0x60"
        case "62": return "VCP 0x62"
        case "87": return "VCP 0x87"
        default: return "\(L10n.t("display.quick.standby", lang: lang)) 0xD6"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !selected.isBuiltIn && selected.supportsDDC {
                ddcImageFineTuningCard
            }

            colorSyncProfileCard

            if !selected.isBuiltIn && selected.supportsDDC {
                monitorResetCard
                rawVCPConsoleCard
            }
        }
        .alert(
            L10n.tf("display.pro.factory_alert_title", lang: lang, selected.name),
            isPresented: $confirmFullReset
        ) {
            Button(L10n.t("display.pro.cancel", lang: lang), role: .cancel) {}
            Button(L10n.t("display.pro.factory_confirm", lang: lang), role: .destructive) {
                onFactoryReset(.full)
            }
        } message: {
            Text(L10n.t("display.pro.factory_alert_msg", lang: lang))
        }
    }

    // MARK: - 1. RGB Gain / Color Temp Preset / Sharpness

    private var ddcImageFineTuningCard: some View {
        FlagshipSectionCard(
            title: L10n.t("display.pro.image_title", lang: lang),
            icon: "slider.horizontal.3",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                Action("arrow.counterclockwise", "RGB 100%", kind: .soft) {
                    redGain = 100
                    greenGain = 100
                    blueGain = 100
                    onRGBChange()
                }
            }
        ) {
            FlagshipSliderRow(
                icon: "circle.fill",
                tint: FlagshipPalette.rose,
                title: L10n.t("display.pro.red_gain", lang: lang),
                valueLabel: "\(Int(redGain.rounded()))%",
                value: $redGain,
                range: 0...100,
                step: 1
            )
            .onChange(of: redGain) { _, _ in onRGBChange() }

            FlagshipSliderRow(
                icon: "circle.fill",
                tint: FlagshipPalette.cyan,
                title: L10n.t("display.pro.green_gain", lang: lang),
                valueLabel: "\(Int(greenGain.rounded()))%",
                value: $greenGain,
                range: 0...100,
                step: 1
            )
            .onChange(of: greenGain) { _, _ in onRGBChange() }

            FlagshipSliderRow(
                icon: "circle.fill",
                tint: FlagshipPalette.primary,
                title: L10n.t("display.pro.blue_gain", lang: lang),
                valueLabel: "\(Int(blueGain.rounded()))%",
                value: $blueGain,
                range: 0...100,
                step: 1
            )
            .onChange(of: blueGain) { _, _ in onRGBChange() }

            if sharpnessMax > 0 {
                FlagshipSliderRow(
                    icon: "viewfinder",
                    tint: FlagshipPalette.indigo,
                    title: L10n.tf("display.pro.sharpness", lang: lang, sharpnessMax),
                    valueLabel: "\(Int(sharpnessValue.rounded()))/\(sharpnessMax)",
                    value: $sharpnessValue,
                    range: 0...Double(max(1, sharpnessMax)),
                    step: 1
                )
                .onChange(of: sharpnessValue) { _, next in
                    onSharpnessChange(Int(next.rounded()))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("display.pro.color_temp", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(DDCColorPreset.allCases) { preset in
                        let isCur = activeColorPreset == preset.rawValue
                        Action("thermometer.medium", preset.label, kind: isCur ? .primary : .soft) {
                            onSelectColorPreset(preset)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. ColorSync ICC Color Profiles

    private var colorSyncProfileCard: some View {
        FlagshipSectionCard(
            title: L10n.t("display.pro.icc_title", lang: lang),
            icon: "paintpalette.fill",
            tint: FlagshipPalette.indigo,
            headerTrailing: {
                StatusPill(label: currentProfileName, tone: .accent)
            }
        ) {
            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                Action("arrow.uturn.backward", L10n.t("display.pro.icc_default", lang: lang), kind: currentProfileURL == nil ? .primary : .soft) {
                    onSelectColorProfile(nil)
                }
                ForEach(colorProfiles.prefix(12)) { profile in
                    let active = currentProfileURL?.path == profile.urlPath
                    Action("circle.hexagongrid.fill", profile.name, kind: active ? .primary : .soft) {
                        onSelectColorProfile(profile.url)
                    }
                }
            }
        }
    }

    // MARK: - 3. Factory Reset & Sub-Resets

    private var monitorResetCard: some View {
        FlagshipSectionCard(
            title: L10n.t("display.pro.reset_title", lang: lang),
            icon: "arrow.counterclockwise.circle.fill",
            tint: FlagshipPalette.amber
        ) {
            FlowChipLayout(spacing: 8, rowSpacing: 8) {
                Action("sun.max", L10n.t("display.pro.reset_bc", lang: lang), kind: .soft) {
                    onFactoryReset(.brightnessContrast)
                }
                Action("paintpalette", L10n.t("display.pro.reset_color", lang: lang), kind: .soft) {
                    onFactoryReset(.color)
                }
                Action("waveform.path", L10n.t("display.pro.reset_gamma", lang: lang), kind: .soft) {
                    onResetGamma()
                }
                Action("exclamationmark.triangle.fill", L10n.t("display.pro.factory_reset", lang: lang), kind: .destructive) {
                    confirmFullReset = true
                }
            }
        }
    }

    // MARK: - 4. Raw DDC/CI VCP Expert Console

    private var rawVCPConsoleCard: some View {
        FlagshipSectionCard(
            title: L10n.t("display.pro.vcp_title", lang: lang),
            icon: "terminal.fill",
            tint: FlagshipPalette.cyan
        ) {
            FlowChipLayout(spacing: 6, rowSpacing: 6) {
                ForEach(quickVCPCodes, id: \.hex) { item in
                    Action("number", quickVCPLabel(hex: item.hex, labelKey: item.labelKey), kind: vcpHexInput.uppercased() == item.hex ? .selected : .soft) {
                        vcpHexInput = item.hex
                        runVCPRead()
                    }
                }
            }

            HStack(spacing: 8) {
                Field(hint: L10n.t("display.pro.vcp_hex_hint", lang: lang), value: $vcpHexInput, icon: "number")
                    .frame(maxWidth: 160)
                Field(hint: L10n.t("display.pro.vcp_val_hint", lang: lang), value: $vcpWriteValue, icon: "pencil")
                    .frame(maxWidth: 160)
                Action("magnifyingglass", L10n.t("display.pro.read", lang: lang), kind: .selected) {
                    runVCPRead()
                }
                Action("paperplane.fill", L10n.t("display.pro.write", lang: lang), kind: .soft) {
                    runVCPWrite()
                }
                Spacer(minLength: 0)
            }

            if !vcpLastResult.isEmpty {
                HStack(spacing: 8) {
                    Glyph("checkmark.circle.fill", 13)
                        .foregroundStyle(FlagshipPalette.cyan)
                    Text(vcpLastResult)
                        .font(M.Fonts.mono(11.5))
                        .foregroundStyle(M.ink)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(10))
            }
        }
    }

    private func parseHexCode(_ raw: String) -> UInt8? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
        return UInt8(cleaned, radix: 16)
    }

    private func runVCPRead() {
        guard !vcpBusy, let code = parseHexCode(vcpHexInput) else {
            onToast(L10n.t("display.pro.vcp_invalid_hex", lang: lang))
            return
        }
        vcpBusy = true
        let displayID = selected.id
        let activeLang = lang
        DispatchQueue.global(qos: .userInitiated).async {
            let res = DisplayBroker.shared.readRawVCP(code: code, for: displayID)
            DispatchQueue.main.async {
                vcpBusy = false
                let hexStr = String(format: "0x%02X", code)
                if let res {
                    vcpWriteValue = "\(res.current)"
                    vcpLastResult = L10n.tf("display.pro.vcp_read_ok", lang: activeLang, hexStr, Int(res.current), Int(res.maximum))
                } else {
                    vcpLastResult = L10n.tf("display.pro.vcp_read_fail", lang: activeLang, hexStr)
                }
            }
        }
    }

    private func runVCPWrite() {
        guard !vcpBusy,
              let code = parseHexCode(vcpHexInput),
              let val = UInt16(vcpWriteValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            onToast(L10n.t("display.pro.vcp_invalid_write", lang: lang))
            return
        }
        vcpBusy = true
        let displayID = selected.id
        let activeLang = lang
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = DisplayBroker.shared.writeRawVCP(code: code, value: val, for: displayID)
            DispatchQueue.main.async {
                vcpBusy = false
                let hexStr = String(format: "0x%02X", code)
                vcpLastResult = ok
                    ? L10n.tf("display.pro.vcp_write_ok", lang: activeLang, Int(val), hexStr)
                    : L10n.tf("display.pro.vcp_write_fail", lang: activeLang, hexStr)
                onToast(vcpLastResult)
            }
        }
    }
}

/// 외장 모니터 전원 끄기/켜기·절전 복귀 시 밝기(및 선택적 화질) 자동 복원 제어 카드.
struct DisplayAutoRestoreCard: View {
    let selected: DisplayTopologyNode
    let config: DisplayAutoRestoreConfig
    let target: DisplayAutoRestoreTarget?
    let currentSliderBrightness: Int
    let isRestoring: Bool
    let lang: ResolvedLanguage
    let onToggleDisplayRestore: (Bool) -> Void
    let onToggleWatchdog: (Bool) -> Void
    let onTogglePictureRestore: (Bool) -> Void
    let onSaveCurrentAsTarget: () -> Void
    let onRestoreNow: () -> Void

    private var isTargetEnabled: Bool {
        config.globalEnabled && (target?.enabled ?? false)
    }

    private var lastRestoreText: String? {
        guard let target,
              let epoch = target.lastRestoredAtEpoch,
              let restoredVal = target.lastRestoredValue else { return nil }
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        let timeStr = fmt.string(from: Date(timeIntervalSince1970: epoch))
        if target.lastObservedBeforeRestore != nil {
            return L10n.tf("display.restore.status_watchdog", lang: lang, restoredVal, timeStr)
        }
        return L10n.tf("display.restore.status_restored", lang: lang, restoredVal, timeStr)
    }

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("display.restore.title", lang: lang),
            icon: "arrow.trianglehead.2.counterclockwise.rotate.90",
            tint: FlagshipPalette.cyan,
            headerTrailing: {
                if let target, isTargetEnabled {
                    StatusPill(
                        label: L10n.tf("display.restore.target_badge", lang: lang, target.targetBrightness),
                        icon: "checkmark.shield.fill",
                        tone: .ok
                    )
                } else {
                    StatusPill(
                        label: L10n.t("display.restore.off", lang: lang),
                        tone: .neutral
                    )
                }
            }
        ) {
            FlagshipToggleRow(
                icon: "sun.max.trianglebadge.exclamationmark",
                tint: FlagshipPalette.amber,
                title: L10n.tf("display.restore.remember_title", lang: lang, selected.name),
                subtitle: L10n.t("display.restore.remember_sub", lang: lang),
                isOn: Binding(
                    get: { isTargetEnabled },
                    set: { onToggleDisplayRestore($0) }
                )
            ) { _ in }

            if isTargetEnabled {
                FlagshipToggleRow(
                    icon: "bolt.shield.fill",
                    tint: FlagshipPalette.cyan,
                    title: L10n.t("display.restore.watchdog_title", lang: lang),
                    subtitle: L10n.t("display.restore.watchdog_sub", lang: lang),
                    isOn: Binding(
                        get: { config.watchdogEnabled },
                        set: { onToggleWatchdog($0) }
                    )
                ) { _ in }

                FlagshipToggleRow(
                    icon: "paintpalette.fill",
                    tint: FlagshipPalette.indigo,
                    title: L10n.t("display.restore.image_title", lang: lang),
                    subtitle: L10n.t("display.restore.image_sub", lang: lang),
                    isOn: Binding(
                        get: { target?.restorePictureSettings ?? false },
                        set: { onTogglePictureRestore($0) }
                    )
                ) { _ in }
            }

            HStack(spacing: 8) {
                Action("square.and.arrow.down", L10n.tf("display.restore.save_current", lang: lang, currentSliderBrightness), kind: .soft) {
                    onSaveCurrentAsTarget()
                }
                Action(
                    "arrow.clockwise.circle.fill",
                    isRestoring ? L10n.t("display.popover.syncing", lang: lang) : L10n.t("display.restore.restore_now", lang: lang),
                    kind: .primary
                ) {
                    onRestoreNow()
                }
                .disabled(isRestoring || target == nil)
                .opacity((isRestoring || target == nil) ? 0.55 : 1.0)

                Spacer(minLength: 4)

                if let text = lastRestoreText {
                    StatusPill(label: text, tone: .accent)
                }
            }
        }
    }
}
