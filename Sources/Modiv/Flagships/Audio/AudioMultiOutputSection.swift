import ModivBrokers
import ModivCore
import SwiftUI

/// Borderless Multi-Output Group card embedded in `AudioStudioView`.
/// Lets users select two or more output devices to play simultaneously via a
/// CoreAudio stacked aggregate device and restores the original output on stop,
/// disconnect, or app termination.
struct AudioMultiOutputSection: View {
    let snapshot: AudioMasterSnapshot
    let lang: ResolvedLanguage
    let isPreview: Bool
    let onChanged: () -> Void
    let onToast: (String) -> Void

    @State private var selectedUIDs: [String] = []
    @State private var activeSession: MultiOutputGroupSession?

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    private var selectableDevices: [AudioDeviceInfo] {
        AudioMultiOutputManager.selectableOutputs(from: snapshot.outputs)
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("audio.multi_output.title"),
            icon: "hifispeaker.2.fill",
            tint: FlagshipPalette.amber,
            padding: 14,
            radius: 15,
            headerTrailing: {
                StatusPill(
                    label: activeSession != nil ? t("audio.multi_output.active_badge") : t("audio.multi_output.inactive_badge"),
                    icon: activeSession != nil ? "waveform" : "speaker.wave.2",
                    tone: activeSession != nil ? .ok : .neutral
                )
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("audio.multi_output.subtitle"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .fixedSize(horizontal: false, vertical: true)

                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(selectableDevices) { dev in
                        let isSelected = selectedUIDs.contains(dev.uid)
                        let isMaster = selectedUIDs.first == dev.uid
                        Action(
                            dev.isBluetooth ? "airpodspro" : (dev.isBuiltIn ? "laptopcomputer" : "hifispeaker"),
                            isMaster ? "\(dev.name) · \(t("audio.multi_output.master_clock"))" : dev.name,
                            kind: isSelected ? .selected : .soft
                        ) {
                            guard !isPreview else { return }
                            toggleSelection(dev.uid)
                        }
                    }
                }

                HStack(spacing: 8) {
                    if activeSession != nil {
                        Action("stop.circle", t("audio.multi_output.deactivate"), kind: .destructive, expand: true) {
                            guard !isPreview else { return }
                            let restored = AudioMultiOutputManager.shared.deactivate(reason: .manual)
                            activeSession = nil
                            if let restored {
                                onToast(tf("audio.multi_output.deactivated_toast", restored))
                            }
                            onChanged()
                        }
                    } else {
                        Action("plus.circle.fill", t("audio.multi_output.create_activate"), kind: .primary, expand: true) {
                            guard !isPreview else { return }
                            activateSelected()
                        }
                        .disabled(selectedUIDs.count < 2)
                    }
                }

                if selectedUIDs.count < 2 && activeSession == nil {
                    Text(t("audio.multi_output.need_two"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                }
            }
        }
        .onAppear {
            guard !isPreview else { return }
            activeSession = AudioMultiOutputManager.shared.currentSession
            if let session = activeSession {
                selectedUIDs = session.memberUIDs
            }
            AudioMultiOutputManager.shared.setDeactivationHandler { reason, restoredName in
                Task { @MainActor in
                    activeSession = nil
                    if case .deviceDisconnected = reason {
                        onToast(tf("audio.multi_output.device_unplugged_toast", restoredName ?? t("audio.mixer.default_short")))
                    }
                    onChanged()
                }
            }
        }
    }

    private func toggleSelection(_ uid: String) {
        if let idx = selectedUIDs.firstIndex(of: uid) {
            selectedUIDs.remove(at: idx)
        } else {
            selectedUIDs.append(uid)
        }
    }

    private func activateSelected() {
        switch AudioMultiOutputManager.shared.activateGroup(deviceUIDs: selectedUIDs) {
        case .success(let session):
            activeSession = session
            onToast(tf("audio.multi_output.activated_toast", session.memberUIDs.count))
            onChanged()
        case .failure:
            onToast(t("audio.multi_output.failed_toast"))
        }
    }
}
