import ModivBrokers
import ModivCore
import SwiftUI

/// Borderless card for hiding unused output and input devices from Audio lists.
/// Currently active devices remain visible and cannot be hidden; hidden devices
/// (connected or disconnected) can always be shown again here.
struct AudioHiddenDevicesSection: View {
    let devices: [AudioDeviceInfo]
    @Binding var config: AudioHiddenDevicesConfig
    let lang: ResolvedLanguage
    let isPreview: Bool
    let onChanged: () -> Void
    let onToast: (String) -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    private var outputDevices: [AudioDeviceInfo] {
        devices.filter(\.isOutput)
    }

    private var inputDevices: [AudioDeviceInfo] {
        devices.filter(\.isInput)
    }

    private var disconnectedOutputs: [String] {
        AudioHiddenDevicesFilter.disconnectedHiddenUIDs(from: devices, config: config, isInput: false)
    }

    private var disconnectedInputs: [String] {
        AudioHiddenDevicesFilter.disconnectedHiddenUIDs(from: devices, config: config, isInput: true)
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("audio.hidden.title"),
            icon: "eye.slash",
            tint: FlagshipPalette.secondary,
            padding: 14,
            radius: 15,
            headerTrailing: {
                HStack(spacing: 6) {
                    if !config.isEmpty {
                        Action("eye", t("audio.hidden.show_all"), kind: .soft) {
                            guard !isPreview else { return }
                            AudioHiddenDevicesFilter.unhideAll(config: &config)
                            onChanged()
                        }
                    }
                    StatusPill(
                        label: config.isEmpty
                            ? t("audio.hidden.none_badge")
                            : tf("audio.hidden.count_badge", config.totalHiddenCount),
                        icon: config.isEmpty ? "eye" : "eye.slash",
                        tone: config.isEmpty ? .neutral : .warn
                    )
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("audio.hidden.subtitle"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)

                if !outputDevices.isEmpty || !disconnectedOutputs.isEmpty {
                    directionGroup(
                        title: t("audio.hidden.outputs"),
                        icon: "speaker.wave.2",
                        tint: FlagshipPalette.amber,
                        connected: outputDevices,
                        disconnectedUIDs: disconnectedOutputs,
                        isInput: false
                    )
                }

                if !inputDevices.isEmpty || !disconnectedInputs.isEmpty {
                    directionGroup(
                        title: t("audio.hidden.inputs"),
                        icon: "mic",
                        tint: FlagshipPalette.secondary,
                        connected: inputDevices,
                        disconnectedUIDs: disconnectedInputs,
                        isInput: true
                    )
                }
            }
        }
    }

    private func directionGroup(
        title: String,
        icon: String,
        tint: Color,
        connected: [AudioDeviceInfo],
        disconnectedUIDs: [String],
        isInput: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Glyph(icon, 11.5)
                    .foregroundStyle(tint)
                Text(title)
                    .font(M.Fonts.small)
                    .foregroundStyle(M.sub)
            }

            ForEach(connected) { dev in
                connectedRow(dev, isInput: isInput)
            }

            ForEach(disconnectedUIDs, id: \.self) { uid in
                disconnectedRow(uid, isInput: isInput)
            }
        }
    }

    private func connectedRow(_ dev: AudioDeviceInfo, isInput: Bool) -> some View {
        let isActive = AudioHiddenDevicesFilter.isActiveDevice(dev, isInput: isInput)
        let isHidden = config.isHidden(uid: dev.uid, isInput: isInput)
        let deviceIcon = dev.isBluetooth
            ? "airpodspro"
            : (isInput ? (dev.isBuiltIn ? "mic.fill" : "mic.badge.plus") : (dev.isBuiltIn ? "laptopcomputer" : "hifispeaker"))

        return HStack(spacing: 10) {
            Glyph(deviceIcon, 12.5)
                .foregroundStyle(isHidden && !isActive ? M.quiet : M.sub)
                .frame(width: 18)

            Text(dev.name)
                .font(M.Fonts.label)
                .foregroundStyle(isHidden && !isActive ? M.quiet : M.ink)
                .lineLimit(1)

            Spacer(minLength: 6)

            if isActive {
                StatusPill(label: t("audio.hidden.in_use"), tone: .accent)
            } else if isHidden {
                StatusPill(label: t("audio.hidden.hidden_badge"), tone: .warn)
            }

            Action(
                isHidden ? "eye" : "eye.slash",
                isHidden ? t("audio.hidden.show") : t("audio.hidden.hide"),
                kind: isHidden ? .selected : .soft
            ) {
                guard !isPreview else { return }
                let outcome = AudioHiddenDevicesFilter.toggle(
                    device: dev,
                    isInput: isInput,
                    config: &config
                )
                switch outcome {
                case .blockedCurrentDevice:
                    onToast(t("audio.hidden.blocked_in_use_toast"))
                case .hidden, .shown:
                    onChanged()
                case .invalidUID:
                    break
                }
            }
            .disabled(isActive && !isHidden)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(11))
    }

    private func disconnectedRow(_ uid: String, isInput: Bool) -> some View {
        HStack(spacing: 10) {
            Glyph(isInput ? "mic.slash" : "speaker.slash", 12.5)
                .foregroundStyle(M.quiet)
                .frame(width: 18)

            Text(uid)
                .font(M.Fonts.caption)
                .foregroundStyle(M.quiet)
                .lineLimit(1)

            Spacer(minLength: 6)

            StatusPill(label: t("audio.hidden.disconnected"), tone: .neutral)

            Action("eye", t("audio.hidden.show"), kind: .selected) {
                guard !isPreview else { return }
                if AudioHiddenDevicesFilter.unhide(uid: uid, isInput: isInput, config: &config) {
                    onChanged()
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(11))
    }
}
