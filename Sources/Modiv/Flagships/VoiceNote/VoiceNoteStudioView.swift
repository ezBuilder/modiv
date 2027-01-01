import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - VoiceNoteFlagshipModule (#25 MacWhisper + Superwhisper + Whisper.cpp Replacement)

@MainActor
public struct VoiceNoteFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.voiceNoteID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(VoiceNoteStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(VoiceNotePopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let count = VoiceNoteBroker.shared.records().count
        return L10n.tf("voicenote.menubar.summary_fmt", lang: .ko, count)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        VoiceNoteBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        VoiceNoteBroker.shared.onPersistRecords = { json in
            try? vault.setKV(pluginID: pid, key: "voicenote_records_json", value: json)
        }
        VoiceNoteBroker.shared.onBackupCorruptedJSON = { raw in
            try? vault.setKV(pluginID: pid, key: "voicenote_records_corrupted_backup_json", value: raw)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "voicenote_records_json"), !json.isEmpty {
            VoiceNoteBroker.shared.importRecordsJSON(json)
        }
    }

    public func suspend() { VoiceNoteBroker.shared.stop() }
    public func teardown() { VoiceNoteBroker.shared.teardown() }
}

// MARK: - VoiceNoteStudioView

struct VoiceNoteStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var locale: VoiceLocaleOption = .korean
    @State private var isRecording: Bool = false
    @State private var isFinalizing: Bool = false
    @State private var liveText: String = ""
    @State private var audioLevel: Double = 0
    @State private var records: [VoiceTranscriptRecord] = VoiceNoteBroker.shared.records()
    @State private var selectedRecordID: UUID?
    @State private var selectedExportFormat: SubtitleExportFormat = .srt
    @State private var segmentQuery: String = ""
    @State private var statusText: String = ""
    @State private var statusTone: StatusPill.Tone = .accent
    @State private var storageStatus: VoiceNoteStorageStatus = VoiceNoteBroker.shared.storageStatus()
    @State private var fileProgress: FileTranscriptionProgress?
    @State private var editingTitle: String = ""
    @State private var segmentDrafts: [UUID: String] = [:]
    @State private var diarizationEnabled: Bool = VoiceNoteBroker.shared.isDiarizationEnabled()
    @State private var includeSpeakersInExport: Bool = true
    @State private var speakerNameDrafts: [String: String] = [:]

    private var lang: ResolvedLanguage { appState.lang }
    private var selectedRecord: VoiceTranscriptRecord? {
        records.first { $0.id == selectedRecordID } ?? records.first
    }
    private var onDeviceReady: Bool {
        VoiceNoteBroker.shared.supportsOnDeviceRecognition(locale: locale)
    }

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }
    private func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, lang: lang), arguments: args)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                kpiHeader
                if storageStatus.hasCorruptedBackup {
                    corruptedStorageBanner
                }
                captureCard
                historyCard
                if let rec = selectedRecord {
                    editorAndExportCard(for: rec)
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            syncFromBroker()
            VoiceNoteBroker.shared.onNotice = { notice in
                DispatchQueue.main.async {
                    handleNotice(notice)
                }
            }
        }
        .onDisappear {
            if isRecording {
                isRecording = false
                isFinalizing = false
                VoiceNoteBroker.shared.stop()
            }
        }
    }

    // MARK: - KPI Header

    private var kpiHeader: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "waveform.and.mic",
                tint: onDeviceReady ? M.accent : M.warn,
                title: t("voicenote.kpi.engine_title"),
                value: onDeviceReady ? t("voicenote.kpi.engine_ready") : t("voicenote.kpi.engine_unsupported"),
                subtitle: t("voicenote.kpi.engine_sub")
            )
            FlagshipKPITile(
                icon: "doc.text.fill",
                tint: M.ok,
                title: t("voicenote.kpi.records_title"),
                value: tf("voicenote.kpi.records_count_fmt", records.count),
                subtitle: locale.titleKo
            )
        }
    }

    // MARK: - Corrupted JSON Backup Banner

    private var corruptedStorageBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Glyph("exclamationmark.triangle.fill", 14).foregroundStyle(M.warn)
                Text(t("voicenote.notice.corrupted_title"))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
            }
            Text(tf("voicenote.notice.corrupted_body_fmt", storageStatus.corruptedByteCount))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            Action("checkmark.shield.fill", t("voicenote.notice.corrupted_ack"), kind: .soft) {
                VoiceNoteBroker.shared.acknowledgeCorruptedStorage()
                storageStatus = VoiceNoteBroker.shared.storageStatus()
            }
        }
        .padding(12)
        .background(M.over, in: M.shape(10))
    }

    // MARK: - Live Dictation & File Transcription Card

    private var captureCard: some View {
        FlagshipSectionCard(
            title: t("voicenote.section.capture_title"),
            icon: "mic.fill",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(VoiceLocaleOption.allCases) { opt in
                        let active = locale == opt
                        Button { locale = opt } label: {
                            Text(opt.shortNativeTitle)
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(active ? M.primaryFill : M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Action(
                        isRecording ? "stop.circle.fill" : "mic.circle.fill",
                        isFinalizing
                            ? t("voicenote.btn.finalizing")
                            : (isRecording ? t("voicenote.btn.stop_live") : t("voicenote.btn.start_live")),
                        kind: isRecording ? .soft : .primary,
                        expand: true
                    ) {
                        toggleLiveDictation()
                    }
                    .disabled(isFinalizing)

                    if let fp = fileProgress, fp.state == .preparing || fp.state == .running {
                        Action("xmark.circle.fill", t("voicenote.btn.cancel_file"), kind: .soft, expand: true) {
                            VoiceNoteBroker.shared.cancelFileTranscription(jobID: fp.jobID)
                        }
                    } else {
                        Action("waveform.badge.plus", t("voicenote.btn.transcribe_file"), kind: .soft, expand: true) {
                            pickAndTranscribeFile()
                        }
                    }
                }

                Button {
                    diarizationEnabled.toggle()
                    VoiceNoteBroker.shared.setDiarizationEnabled(diarizationEnabled)
                } label: {
                    HStack(spacing: 6) {
                        Glyph(diarizationEnabled ? "person.2.wave.2.fill" : "person.2.slash", 12)
                            .foregroundStyle(diarizationEnabled ? M.accent : M.sub)
                        Text(diarizationEnabled ? t("voicenote.diarization.toggle_on") : t("voicenote.diarization.toggle_off"))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(diarizationEnabled ? M.ink : M.sub)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(diarizationEnabled ? M.selectedRow : M.over, in: M.shape(8))
                }
                .buttonStyle(.plain)

                if isRecording || isFinalizing || !liveText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(M.over)
                                Capsule().fill(M.primaryFill).frame(width: max(6, geo.size.width * min(1, max(0, audioLevel))))
                            }
                        }
                        .frame(height: 5)
                        Text(
                            isFinalizing
                                ? (liveText.isEmpty ? t("voicenote.live.finalizing_hint") : liveText)
                                : (liveText.isEmpty ? t("voicenote.live.listening") : liveText)
                        )
                        .font(M.Fonts.body)
                        .foregroundStyle(M.ink)
                        .textSelection(.enabled)
                    }
                    .padding(10)
                    .background(M.over, in: M.shape(10))
                }

                if let fp = fileProgress, fp.state == .preparing || fp.state == .running {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(
                                fp.state == .preparing
                                    ? tf("voicenote.file.preparing_fmt", fp.fileName)
                                    : tf("voicenote.file.running_fmt", fp.fileName)
                            )
                            .font(M.Fonts.label)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                            Spacer()
                            if let pct = fp.progress {
                                Text("\(Int((pct * 100).rounded()))%")
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.accent)
                            }
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(M.over)
                                Capsule()
                                    .fill(M.primaryFill)
                                    .frame(width: max(8, geo.size.width * min(1.0, max(0.08, fp.progress ?? 0.25))))
                            }
                        }
                        .frame(height: 5)
                        if !fp.partialText.isEmpty {
                            Text(fp.partialText)
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                                .lineLimit(2)
                        }
                    }
                    .padding(10)
                    .background(M.over, in: M.shape(10))
                }

                if !statusText.isEmpty {
                    StatusPill(label: statusText, tone: statusTone)
                }
            }
        }
    }

    // MARK: - Saved History Card

    private var historyCard: some View {
        FlagshipSectionCard(
            title: t("voicenote.section.history_title"),
            icon: "clock.arrow.circlepath",
            tint: M.ok
        ) {
            if records.isEmpty {
                Text(t("voicenote.history.empty"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 6) {
                    ForEach(records.prefix(8)) { item in
                        let selected = selectedRecord?.id == item.id
                        Button {
                            selectRecord(item)
                        } label: {
                            HStack(spacing: 8) {
                                Glyph(item.sourceKind == "file" ? "waveform.circle.fill" : "mic.circle.fill", 13)
                                    .foregroundStyle(selected ? M.selectedInk : M.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(selected ? M.selectedInk : M.ink)
                                        .lineLimit(1)
                                    Text(item.fullText)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(item.sourceKind == "file" ? t("voicenote.history.source_file") : t("voicenote.history.source_live"))
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.sub)
                                Text(tf("voicenote.history.segments_fmt", item.segments.count))
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.accent)
                                Text(SubtitleFormatter.formatShortMMSS(item.durationSeconds))
                                    .font(M.Fonts.mono(10.5))
                                    .foregroundStyle(M.sub)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(selected ? M.selectedRow : M.over, in: M.shape(8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Subtitle Editor & Export Card

    private func editorAndExportCard(for rec: VoiceTranscriptRecord) -> some View {
        let filtered = SubtitleFormatter.searchSegments(in: rec, query: segmentQuery)
        return FlagshipSectionCard(
            title: "\(t("voicenote.section.editor_title")) · \(rec.title)",
            icon: "captions.bubble.fill",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField(t("voicenote.editor.title_placeholder"), text: $editingTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if let updated = VoiceNoteBroker.shared.updateRecordTitle(id: rec.id, title: editingTitle) {
                                refreshRecords(selecting: updated.id)
                            }
                        }
                    Action("person.2.wave.2", t("voicenote.diarization.estimate"), kind: .soft) {
                        if let updated = VoiceNoteBroker.shared.estimateSpeakers(recordID: rec.id) {
                            refreshRecords(selecting: updated.id)
                            let speakerCount = SpeakerDiarizer.orderedSpeakerIDs(in: updated).count
                            appState.showToast(tf("voicenote.diarization.estimated_fmt", speakerCount))
                        }
                    }
                    Action("text.line.first.and.arrowtriangle.forward", t("voicenote.editor.regroup"), kind: .soft) {
                        if let updated = VoiceNoteBroker.shared.regroupRecordSegments(recordID: rec.id) {
                            refreshRecords(selecting: updated.id)
                            appState.showToast(t("voicenote.toast.regrouped"))
                        }
                    }
                    Action("trash", t("voicenote.editor.delete_record"), kind: .soft) {
                        VoiceNoteBroker.shared.deleteRecord(id: rec.id)
                        refreshRecords(selecting: nil)
                        appState.showToast(t("voicenote.toast.deleted"))
                    }
                }

                let speakerIDs = SpeakerDiarizer.orderedSpeakerIDs(in: rec)
                if !speakerIDs.isEmpty {
                    speakerRenameSection(for: rec, speakerIDs: speakerIDs)
                }

                // Format selector (SRT / WebVTT / Markdown / TXT)
                HStack(spacing: 6) {
                    ForEach(SubtitleExportFormat.allCases) { fmt in
                        let active = selectedExportFormat == fmt
                        Button { selectedExportFormat = fmt } label: {
                            Text(fmt.title)
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(active ? M.primaryFill : M.over, in: M.shape(7))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    includeSpeakersInExport.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Glyph(includeSpeakersInExport ? "checkmark.circle.fill" : "circle", 12)
                            .foregroundStyle(includeSpeakersInExport ? M.accent : M.sub)
                        Text(t("voicenote.export.include_speakers"))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(includeSpeakersInExport ? M.ink : M.sub)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(includeSpeakersInExport ? M.selectedRow : M.over, in: M.shape(8))
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Action("doc.on.clipboard", tf("voicenote.editor.copy_fmt", selectedExportFormat.title), kind: .soft, expand: true) {
                        let out = SubtitleFormatter.export(
                            rec,
                            format: selectedExportFormat,
                            includeSpeakerLabels: includeSpeakersInExport
                        )
                        ClipboardProBroker.shared.copyPlainString(out)
                        appState.showToast(tf("voicenote.toast.copied_fmt", selectedExportFormat.title))
                    }
                    Action("square.and.arrow.down", tf("voicenote.editor.save_fmt", selectedExportFormat.title), kind: .primary, expand: true) {
                        saveRecord(rec, format: selectedExportFormat)
                    }
                }

                HStack(spacing: 8) {
                    TextField(t("voicenote.editor.search_placeholder"), text: $segmentQuery)
                        .textFieldStyle(.roundedBorder)
                    Action("plus.circle.fill", t("voicenote.editor.add_cue"), kind: .soft) {
                        if let updated = VoiceNoteBroker.shared.insertSegment(
                            recordID: rec.id,
                            afterSegmentID: rec.segments.last?.id,
                            text: t("voicenote.editor.new_cue_placeholder")
                        ) {
                            refreshRecords(selecting: updated.id)
                        }
                    }
                }

                if filtered.isEmpty {
                    Text(t("voicenote.editor.empty_search"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 6) {
                        ForEach(filtered) { seg in
                            cueRow(record: rec, segment: seg)
                        }
                    }
                }
            }
        }
    }

    private func speakerTint(for speakerID: String) -> Color {
        let nonGreenPalette: [Color] = [
            M.accent,
            FlagshipPalette.indigo,
            FlagshipPalette.rose,
            FlagshipPalette.amber,
            FlagshipPalette.cyan
        ]
        let idx = (SpeakerDiarizer.speakerNumber(from: speakerID) ?? 1) - 1
        let safe = ((idx % nonGreenPalette.count) + nonGreenPalette.count) % nonGreenPalette.count
        return nonGreenPalette[safe]
    }

    private func speakerLabel(for speakerID: String, in speakerNames: [String: String]) -> String {
        if let custom = speakerNames[speakerID]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           custom != SpeakerDiarizer.defaultDisplayName(for: speakerID) {
            return custom
        }
        if let num = SpeakerDiarizer.speakerNumber(from: speakerID) {
            return tf("voicenote.diarization.default_fmt", num)
        }
        return SpeakerDiarizer.displayName(for: speakerID, in: speakerNames) ?? speakerID
    }

    private func speakerRenameSection(for rec: VoiceTranscriptRecord, speakerIDs: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("voicenote.diarization.speakers_title"))
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(M.sub)
            VStack(spacing: 6) {
                ForEach(speakerIDs, id: \.self) { spkID in
                    let tint = speakerTint(for: spkID)
                    let nameBinding = Binding<String>(
                        get: {
                            speakerNameDrafts[spkID] ?? speakerLabel(for: spkID, in: rec.speakerNames)
                        },
                        set: { newValue in
                            speakerNameDrafts[spkID] = newValue
                            if VoiceNoteBroker.shared.renameSpeaker(recordID: rec.id, speakerID: spkID, newName: newValue) != nil {
                                records = VoiceNoteBroker.shared.records()
                            }
                        }
                    )
                    HStack(spacing: 8) {
                        Circle()
                            .fill(tint)
                            .frame(width: 8, height: 8)
                        TextField(t("voicenote.diarization.name_placeholder"), text: nameBinding)
                            .textFieldStyle(.plain)
                            .font(M.Fonts.label)
                            .foregroundStyle(M.ink)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(8))
                }
            }
        }
    }

    private func cycleSpeaker(record: VoiceTranscriptRecord, segment: TranscriptSegment) {
        var pool = SpeakerDiarizer.orderedSpeakerIDs(in: record)
        if pool.isEmpty {
            pool = [SpeakerDiarizer.defaultSpeakerID(index: 0), SpeakerDiarizer.defaultSpeakerID(index: 1)]
        }
        let nextID: String?
        if let current = segment.speakerID, let idx = pool.firstIndex(of: current) {
            nextID = (idx + 1 < pool.count) ? pool[idx + 1] : nil
        } else {
            nextID = pool.first
        }
        if let updated = VoiceNoteBroker.shared.setSegmentSpeaker(
            recordID: record.id,
            segmentID: segment.id,
            speakerID: nextID
        ) {
            refreshRecords(selecting: updated.id)
        }
    }

    private func cueRow(record: VoiceTranscriptRecord, segment: TranscriptSegment) -> some View {
        let binding = Binding<String>(
            get: { segmentDrafts[segment.id] ?? segment.text },
            set: { newValue in
                segmentDrafts[segment.id] = newValue
                if let updated = VoiceNoteBroker.shared.updateSegment(recordID: record.id, segmentID: segment.id, text: newValue) {
                    records = VoiceNoteBroker.shared.records()
                    if selectedRecordID == nil { selectedRecordID = updated.id }
                }
            }
        )
        let activeSpeakerID = segment.speakerID
        return HStack(alignment: .center, spacing: 8) {
            Text("\(SubtitleFormatter.formatShortMMSS(segment.startSeconds))-\(SubtitleFormatter.formatShortMMSS(segment.endSeconds))")
                .font(M.Fonts.mono(10.5))
                .foregroundStyle(M.accent)
                .frame(width: 74, alignment: .leading)
            Button {
                cycleSpeaker(record: record, segment: segment)
            } label: {
                HStack(spacing: 4) {
                    if let spkID = activeSpeakerID {
                        Circle()
                            .fill(speakerTint(for: spkID))
                            .frame(width: 6, height: 6)
                        Text(speakerLabel(for: spkID, in: record.speakerNames))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(speakerTint(for: spkID))
                            .lineLimit(1)
                    } else {
                        Text(t("voicenote.diarization.none"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(M.raised, in: M.shape(6))
            }
            .buttonStyle(.plain)
            TextField("", text: binding)
                .textFieldStyle(.plain)
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
            Button {
                if let updated = VoiceNoteBroker.shared.deleteSegment(recordID: record.id, segmentID: segment.id) {
                    refreshRecords(selecting: updated.id)
                }
            } label: {
                Glyph("minus.circle", 12).foregroundStyle(M.sub)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(M.over, in: M.shape(8))
    }

    // MARK: - Actions

    private func toggleLiveDictation() {
        if isRecording {
            isFinalizing = true
            audioLevel = 0
            VoiceNoteBroker.shared.stopLiveDictation { saved in
                DispatchQueue.main.async {
                    isRecording = false
                    isFinalizing = false
                    refreshRecords(selecting: saved?.id)
                    if saved != nil {
                        appState.showToast(t("voicenote.toast.saved"))
                    }
                }
            }
        } else {
            guard onDeviceReady else {
                let msg = tf("voicenote.error.ondevice_unsupported_fmt", locale.rawValue)
                statusText = msg
                statusTone = .warn
                appState.showToast(msg)
                return
            }
            isRecording = true
            isFinalizing = false
            liveText = ""
            statusText = ""
            VoiceNoteBroker.shared.startLiveDictation(
                locale: locale,
                onPartial: { txt, lvl in
                    DispatchQueue.main.async {
                        liveText = txt
                        audioLevel = lvl
                    }
                },
                onError: { msg in
                    DispatchQueue.main.async {
                        isRecording = false
                        isFinalizing = false
                        audioLevel = 0
                        statusText = msg
                        statusTone = .warn
                        refreshRecords(selecting: nil)
                        appState.showToast(msg)
                    }
                }
            )
        }
    }

    private func pickAndTranscribeFile() {
        guard onDeviceReady else {
            let msg = tf("voicenote.error.ondevice_unsupported_fmt", locale.rawValue)
            statusText = msg
            statusTone = .warn
            appState.showToast(msg)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        if panel.runModal() == .OK, let url = panel.url {
            statusText = tf("voicenote.file.preparing_fmt", url.lastPathComponent)
            statusTone = .accent
            VoiceNoteBroker.shared.transcribeAudioFile(
                url: url,
                locale: locale,
                onProgress: { prog in
                    DispatchQueue.main.async {
                        fileProgress = prog
                    }
                },
                completion: { result in
                    DispatchQueue.main.async {
                        fileProgress = nil
                        switch result {
                        case .success(let rec):
                            refreshRecords(selecting: rec.id)
                            statusText = tf("voicenote.file.done_fmt", rec.segments.count)
                            statusTone = .ok
                            appState.showToast(statusText)
                        case .failure(let err):
                            if let vnErr = err as? VoiceNoteError, vnErr == .cancelled {
                                statusText = t("voicenote.file.cancelled")
                                statusTone = .neutral
                            } else {
                                statusText = err.localizedDescription
                                statusTone = .warn
                            }
                            appState.showToast(statusText)
                        }
                    }
                }
            )
        }
    }

    private func saveRecord(_ rec: VoiceTranscriptRecord, format: SubtitleExportFormat) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(rec.title).\(format.fileExtension)"
        if panel.runModal() == .OK, let outURL = panel.url {
            let content = SubtitleFormatter.export(rec, format: format, includeSpeakerLabels: includeSpeakersInExport)
            do {
                try content.write(to: outURL, atomically: true, encoding: .utf8)
                appState.showToast(tf("voicenote.toast.saved_file_fmt", format.title))
            } catch {
                appState.showToast(t("voicenote.toast.save_failed"))
            }
        }
    }

    private func syncFromBroker() {
        records = VoiceNoteBroker.shared.records()
        storageStatus = VoiceNoteBroker.shared.storageStatus()
        diarizationEnabled = VoiceNoteBroker.shared.isDiarizationEnabled()
        fileProgress = VoiceNoteBroker.shared.activeFileTranscriptionProgress()
        if let first = selectedRecord ?? records.first {
            selectRecord(first)
        }
    }

    private func refreshRecords(selecting id: UUID?) {
        records = VoiceNoteBroker.shared.records()
        storageStatus = VoiceNoteBroker.shared.storageStatus()
        if let id, let found = records.first(where: { $0.id == id }) {
            selectRecord(found)
        } else if let current = selectedRecord {
            selectRecord(current)
        } else {
            selectedRecordID = nil
            editingTitle = ""
            segmentDrafts = [:]
            speakerNameDrafts = [:]
        }
    }

    private func selectRecord(_ rec: VoiceTranscriptRecord) {
        selectedRecordID = rec.id
        editingTitle = rec.title
        var drafts: [UUID: String] = [:]
        for seg in rec.segments {
            drafts[seg.id] = seg.text
        }
        segmentDrafts = drafts
        var nameDrafts: [String: String] = [:]
        for spkID in SpeakerDiarizer.orderedSpeakerIDs(in: rec) {
            nameDrafts[spkID] = speakerLabel(for: spkID, in: rec.speakerNames)
        }
        speakerNameDrafts = nameDrafts
    }

    private func handleNotice(_ notice: VoiceNoteNotice) {
        storageStatus = VoiceNoteBroker.shared.storageStatus()
        switch notice {
        case .corruptedStoragePreserved(let bytes):
            statusText = tf("voicenote.notice.corrupted_body_fmt", bytes)
            statusTone = .warn
        case .historyTrimmed(let removed, let limit):
            statusText = tf("voicenote.notice.trimmed_fmt", limit, removed)
            statusTone = .neutral
            appState.showToast(statusText)
        case .partialTranscriptPreserved(let recordID):
            statusText = t("voicenote.notice.partial_preserved")
            statusTone = .ok
            refreshRecords(selecting: recordID)
        }
    }
}

struct VoiceNotePopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }
    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        let count = VoiceNoteBroker.shared.records().count
        let recording = VoiceNoteBroker.shared.isLiveDictationActive()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("waveform.and.mic", 15).foregroundStyle(M.accent)
                Text(t("voicenote.compact.title")).font(M.Fonts.title).foregroundStyle(M.ink)
                Spacer()
                StatusPill(
                    label: recording ? t("voicenote.compact.badge_recording") : t("voicenote.compact.badge_offline"),
                    tone: recording ? .accent : .ok
                )
            }
            Text(t("voicenote.compact.desc"))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
            Text(String(format: t("voicenote.compact.records_fmt"), count))
                .font(M.Fonts.mono(10.5))
                .foregroundStyle(M.accent)
        }
        .padding(14)
    }
}
