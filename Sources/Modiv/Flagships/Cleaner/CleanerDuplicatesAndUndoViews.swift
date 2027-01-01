import AppKit
import ImageIO
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Deletion Preview Sheet

struct CleanerDeletionPreviewSheet: View {
    let plan: CleanerDeletionPlan
    let lang: ResolvedLanguage
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Glyph("eye.circle.fill", 20)
                    .foregroundStyle(FlagshipPalette.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("cleaner.preview.title"))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                    Text(t("cleaner.preview.subtitle"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                }
                Spacer()
                StatusPill(
                    label: CleanerSunburstView.formatBytes(plan.plannedReclaimBytes),
                    icon: "internaldrive",
                    tone: .accent
                )
            }

            HStack(spacing: 10) {
                summaryChip(
                    title: t("cleaner.preview.will_trash"),
                    value: "\(plan.willTrashItems.count)",
                    tint: FlagshipPalette.primary
                )
                summaryChip(
                    title: t("cleaner.preview.will_skip"),
                    value: "\(plan.willSkipItems.count)",
                    tint: M.warn
                )
                summaryChip(
                    title: t("cleaner.preview.estimated_reclaim"),
                    value: CleanerSunburstView.formatBytes(plan.plannedReclaimBytes),
                    tint: FlagshipPalette.indigo
                )
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    if !plan.willTrashItems.isEmpty {
                        Text(t("cleaner.preview.will_trash"))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.sub)

                        ForEach(plan.willTrashItems) { item in
                            HStack(spacing: 10) {
                                Glyph("trash", 13)
                                    .foregroundStyle(FlagshipPalette.primary)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.displayName)
                                            .font(M.Fonts.body)
                                            .fontWeight(.medium)
                                            .foregroundStyle(M.ink)
                                            .lineLimit(1)
                                        StatusPill(label: item.category, tone: .neutral)
                                    }
                                    Text(item.reason)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.sub)
                                        .lineLimit(1)
                                    Text(item.path)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 8)
                                Text(CleanerSunburstView.formatBytes(item.diskBytes))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.ink)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.over, in: M.shape(10))
                        }
                    }

                    if !plan.willSkipItems.isEmpty {
                        Text(t("cleaner.preview.will_skip"))
                            .font(M.Fonts.label)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.warn)
                            .padding(.top, 4)

                        ForEach(plan.willSkipItems) { item in
                            HStack(spacing: 10) {
                                Glyph("shield.fill", 13)
                                    .foregroundStyle(M.warn)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(M.Fonts.body)
                                        .fontWeight(.medium)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    if let reason = item.skipReason {
                                        Text(skipReasonText(reason))
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.warn)
                                            .lineLimit(2)
                                    }
                                    Text(item.path)
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.quiet)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(M.warn.opacity(0.08), in: M.shape(10))
                        }
                    }

                    if plan.willTrashItems.isEmpty && plan.willSkipItems.isEmpty {
                        FlagshipEmptyState(
                            icon: "checkmark.shield",
                            title: t("cleaner.preview.empty"),
                            subtitle: t("cleaner.preview.subtitle")
                        )
                    }
                }
            }
            .frame(minHeight: 180, maxHeight: 340)

            HStack(spacing: 10) {
                Action("xmark", t("cleaner.preview.cancel"), kind: .soft) {
                    onCancel()
                }
                Spacer()
                if !plan.willTrashItems.isEmpty {
                    Primary(
                        title: "\(t("cleaner.preview.confirm")) (\(plan.willTrashItems.count))",
                        icon: "trash"
                    ) {
                        onConfirm()
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 600)
        .background(M.canvas)
    }

    private func summaryChip(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .lineLimit(1)
            Text(value)
                .font(M.Fonts.metric)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M.cell, in: M.shape(10))
    }

    private func skipReasonText(_ reason: CleanerSkipReason) -> String {
        let base = t(reason.localizationKey)
        return reason.detail.isEmpty ? base : "\(base) (\(reason.detail))"
    }
}

// MARK: - Last Execution Report Banner

struct CleanerExecutionReportBanner: View {
    let report: CleanerExecutionReport
    let lang: ResolvedLanguage
    let onDismiss: () -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Glyph(report.failed.isEmpty ? "checkmark.shield.fill" : "exclamationmark.triangle.fill", 15)
                    .foregroundStyle(report.failed.isEmpty ? FlagshipPalette.primary : M.warn)
                Text(t("cleaner.report.title"))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                Spacer()
                Tool("xmark", t("cleaner.preview.cancel"), side: 22) {
                    onDismiss()
                }
            }

            HStack(spacing: 6) {
                StatusPill(
                    label: "\(t("cleaner.report.trashed")) \(report.trashed.count)",
                    tone: .ok
                )
                .fixedSize(horizontal: true, vertical: false)
                if !report.skipped.isEmpty {
                    StatusPill(
                        label: "\(t("cleaner.report.skipped")) \(report.skipped.count)",
                        tone: .warn
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                if !report.failed.isEmpty {
                    StatusPill(
                        label: "\(t("cleaner.report.failed")) \(report.failed.count)",
                        tone: .danger
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
                StatusPill(
                    label: "\(t("cleaner.report.reclaimed")) \(CleanerSunburstView.formatBytes(report.reclaimedBytes))",
                    tone: .accent
                )
                .fixedSize(horizontal: true, vertical: false)
                if report.matchesPreview {
                    StatusPill(label: t("cleaner.report.matches_preview"), tone: .neutral)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer(minLength: 0)
            }

            if !report.skipped.isEmpty || !report.failed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(report.skipped.prefix(4)) { item in
                        let base = t(item.reason.localizationKey)
                        let msg = item.reason.detail.isEmpty ? base : "\(base) (\(item.reason.detail))"
                        Text("\(item.displayName): \(msg)")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.warn)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    ForEach(report.failed.prefix(4)) { item in
                        Text("\(item.displayName): \(t(item.reason.localizationKey))")
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.danger)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .padding(12)
        .background(M.cell, in: M.shape(14))
    }
}

// MARK: - Tab 5: Duplicate & Large File Finder

struct CleanerDuplicatesTabView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @ObservedObject var appState: ModivAppState

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }

    private let largeThresholdOptions: [(label: String, bytes: UInt64)] = [
        ("10 MB", 10 * 1_024 * 1_024),
        ("50 MB", 50 * 1_024 * 1_024),
        ("200 MB", 200 * 1_024 * 1_024)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FlagshipSectionCard(
                title: t("cleaner.dup.title"),
                icon: "doc.on.doc.fill",
                tint: FlagshipPalette.primary,
                headerTrailing: {
                    if viewModel.isScanningDuplicates {
                        Action("stop.fill", t("cleaner.dup.cancel_scan"), kind: .destructive) {
                            viewModel.cancelDuplicateScan()
                        }
                    } else {
                        Action("magnifyingglass", t("cleaner.dup.start_scan"), kind: .primary) {
                            viewModel.startDuplicateScan(root: viewModel.duplicateScanRootURL)
                        }
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Action("folder", t("cleaner.dup.scan_folder"), kind: .soft) {
                            chooseDuplicateFolder()
                        }
                        Text(viewModel.duplicateScanRootURL.path)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(t("cleaner.dup.min_large"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.quiet)
                        ForEach(largeThresholdOptions, id: \.bytes) { opt in
                            Action(
                                "internaldrive",
                                opt.label,
                                kind: viewModel.minLargeFileBytes == opt.bytes ? .selected : .soft
                            ) {
                                viewModel.minLargeFileBytes = opt.bytes
                            }
                        }
                    }

                    if viewModel.isScanningDuplicates, let prog = viewModel.duplicateProgress {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(phaseLabel(prog.phase))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Text("\(prog.scannedFiles) files · \(prog.hashedFiles)/\(prog.candidateFiles)")
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)
                        }
                        .padding(10)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }

            if let result = viewModel.duplicateResult {
                duplicateGroupsCard(result)
                largeFilesCard(result)
            } else if !viewModel.isScanningDuplicates {
                FlagshipEmptyState(
                    icon: "doc.on.doc",
                    title: t("cleaner.dup.title"),
                    subtitle: t("cleaner.dup.empty")
                )
            }

            CleanerSimilarPhotosSectionView(viewModel: viewModel, appState: appState)
        }
    }

    private func duplicateGroupsCard(_ result: DuplicateScanResult) -> some View {
        FlagshipSectionCard(
            title: "\(t("cleaner.dup.groups_title")) (\(result.duplicateGroups.count))",
            icon: "square.stack.3d.up.fill",
            tint: FlagshipPalette.indigo,
            headerTrailing: {
                HStack(spacing: 6) {
                    if !result.duplicateGroups.isEmpty {
                        Action("wand.and.stars", t("cleaner.dup.auto_select"), kind: .soft) {
                            viewModel.autoSelectRedundantDuplicates()
                        }
                    }
                    if !viewModel.selectedDuplicatePaths.isEmpty {
                        Action("eye", "\(t("cleaner.preview.button")) (\(viewModel.selectedDuplicatePaths.count))", kind: .primary) {
                            viewModel.presentDuplicateDeletionPreview()
                        }
                    }
                }
            }
        ) {
            if result.duplicateGroups.isEmpty {
                FlagshipEmptyState(
                    icon: "checkmark.circle",
                    title: t("cleaner.dup.no_dups"),
                    subtitle: result.rootPath
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(result.duplicateGroups.prefix(30)) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("\(group.items.count)x · \(CleanerSunburstView.formatBytes(group.logicalSize))")
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(M.ink)
                                StatusPill(
                                    label: CleanerSunburstView.formatBytes(group.reclaimableBytes),
                                    tone: .accent
                                )
                                Spacer()
                                Text(String(group.sha256.prefix(12)))
                                    .font(M.Fonts.caption.monospaced())
                                    .foregroundStyle(M.quiet)
                            }

                            ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = viewModel.selectedDuplicatePaths.contains(item.path)
                                HStack(spacing: 8) {
                                    Button {
                                        viewModel.toggleDuplicateSelection(path: item.path, group: group)
                                    } label: {
                                        Glyph(isSelected ? "checkmark.circle.fill" : "circle", 15)
                                            .foregroundStyle(isSelected ? FlagshipPalette.indigo : M.quiet)
                                    }
                                    .buttonStyle(.plain)

                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 6) {
                                            Text(item.fileName)
                                                .font(M.Fonts.body)
                                                .foregroundStyle(M.ink)
                                                .lineLimit(1)
                                            if idx == 0 && !isSelected {
                                                StatusPill(label: t("cleaner.dup.keep_one_badge"), tone: .ok)
                                            }
                                        }
                                        Text(item.path)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(M.quiet)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Tool("folder", "Finder", side: 22) {
                                        _ = CleanerAuditBroker.shared.revealPath(item.path)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(M.over, in: M.shape(8))
                            }
                        }
                        .padding(10)
                        .background(M.cell, in: M.shape(12))
                    }
                }
            }
        }
    }

    private func largeFilesCard(_ result: DuplicateScanResult) -> some View {
        FlagshipSectionCard(
            title: "\(t("cleaner.dup.large_title")) (\(result.largeFiles.count))",
            icon: "externaldrive.fill.badge.exclamationmark",
            tint: FlagshipPalette.secondary,
            headerTrailing: {
                if !viewModel.selectedLargeFilePaths.isEmpty {
                    Action("eye", "\(t("cleaner.preview.button")) (\(viewModel.selectedLargeFilePaths.count))", kind: .primary) {
                        viewModel.presentLargeFileDeletionPreview()
                    }
                }
            }
        ) {
            if result.largeFiles.isEmpty {
                FlagshipEmptyState(
                    icon: "checkmark.circle",
                    title: t("cleaner.dup.no_large"),
                    subtitle: result.rootPath
                )
            } else {
                VStack(spacing: 6) {
                    ForEach(result.largeFiles.prefix(30)) { item in
                        let selected = viewModel.selectedLargeFilePaths.contains(item.path)
                        HStack(spacing: 10) {
                            Button {
                                if selected { viewModel.selectedLargeFilePaths.remove(item.path) }
                                else { viewModel.selectedLargeFilePaths.insert(item.path) }
                            } label: {
                                Glyph(selected ? "checkmark.circle.fill" : "circle", 15)
                                    .foregroundStyle(selected ? FlagshipPalette.primary : M.quiet)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.fileName)
                                    .font(M.Fonts.body)
                                    .fontWeight(.medium)
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Text(item.path)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.quiet)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Text(CleanerSunburstView.formatBytes(item.allocatedSize))
                                .font(M.Fonts.metric)
                                .foregroundStyle(M.ink)
                            Tool("folder", "Finder", side: 22) {
                                _ = CleanerAuditBroker.shared.revealPath(item.path)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }

    private func phaseLabel(_ phase: DuplicateScanPhase) -> String {
        switch phase {
        case .enumerating: return t("cleaner.dup.phase.enumerating")
        case .partialHashing: return t("cleaner.dup.phase.partial")
        case .fullHashing: return t("cleaner.dup.phase.full")
        case .cancelled: return t("cleaner.dup.phase.cancelled")
        case .completed: return t("cleaner.dup.title")
        }
    }

    private func chooseDuplicateFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = t("cleaner.dup.scan_folder")
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.startDuplicateScan(root: url)
        }
    }
}

// MARK: - Similar Photos Section (Perceptual Hash, Borderless)

private struct SimilarPhotoThumbnailView: View {
    let path: String
    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Glyph("photo", 16)
                    .foregroundStyle(M.quiet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(M.cell)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(M.shape(8))
        .task(id: path) {
            let filePath = path
            let loaded = await Task.detached(priority: .utility) { () -> NSImage? in
                let url = URL(fileURLWithPath: filePath)
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 96
                ]
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                    return nil
                }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            thumbnail = loaded
        }
    }
}

struct CleanerSimilarPhotosSectionView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @ObservedObject var appState: ModivAppState

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }

    private var thresholdOptions: [(label: String, distance: Int)] {
        [
            (t("cleaner.similar.threshold.strict"), 4),
            (t("cleaner.similar.threshold.balanced"), 8),
            (t("cleaner.similar.threshold.loose"), 12)
        ]
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("cleaner.similar.title"),
            icon: "photo.on.rectangle.angled",
            tint: FlagshipPalette.primary,
            headerTrailing: {
                HStack(spacing: 6) {
                    if !viewModel.selectedSimilarPhotoPaths.isEmpty {
                        Action("eye", "\(t("cleaner.preview.button")) (\(viewModel.selectedSimilarPhotoPaths.count))", kind: .primary) {
                            viewModel.presentSimilarPhotoDeletionPreview()
                        }
                    }
                    if viewModel.isScanningSimilarPhotos {
                        Action("stop.fill", t("cleaner.similar.cancel_scan"), kind: .destructive) {
                            viewModel.cancelSimilarPhotoScan()
                        }
                    } else {
                        Action("magnifyingglass", t("cleaner.similar.start_scan"), kind: .soft) {
                            viewModel.startSimilarPhotoScan(root: viewModel.duplicateScanRootURL)
                        }
                    }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(t("cleaner.similar.threshold"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                    ForEach(thresholdOptions, id: \.distance) { opt in
                        Action(
                            "slider.horizontal.3",
                            opt.label,
                            kind: viewModel.similarPhotoMaxDistance == opt.distance ? .selected : .soft
                        ) {
                            viewModel.similarPhotoMaxDistance = opt.distance
                        }
                    }
                    Spacer()
                    if let result = viewModel.similarPhotoResult {
                        Text(L10n.tf("cleaner.similar.scan_summary", lang: appState.lang, result.scannedPhotos, result.groups.count))
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.sub)
                    }
                }

                if viewModel.isScanningSimilarPhotos, let prog = viewModel.similarPhotoProgress {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(similarPhaseLabel(prog.phase))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.ink)
                        Spacer()
                        Text("\(prog.hashedPhotos)/\(prog.candidatePhotos)")
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.sub)
                    }
                    .padding(10)
                    .background(M.over, in: M.shape(10))
                } else if let result = viewModel.similarPhotoResult {
                    if result.groups.isEmpty {
                        FlagshipEmptyState(
                            icon: "checkmark.circle",
                            title: t("cleaner.similar.no_groups"),
                            subtitle: result.rootPath
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(result.groups.prefix(30)) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text("\(group.items.count)x")
                                            .font(M.Fonts.label)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(M.ink)
                                        StatusPill(
                                            label: CleanerSunburstView.formatBytes(group.reclaimableBytes),
                                            tone: .accent
                                        )
                                        StatusPill(
                                            label: L10n.tf("cleaner.similar.distance_badge", lang: appState.lang, group.maxHammingDistance),
                                            tone: .neutral
                                        )
                                        Spacer()
                                        Text(String(format: "%016llx", group.referenceHash).prefix(12))
                                            .font(M.Fonts.caption.monospaced())
                                            .foregroundStyle(M.quiet)
                                    }

                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                        let isSelected = viewModel.selectedSimilarPhotoPaths.contains(item.path)
                                        HStack(spacing: 8) {
                                            Button {
                                                viewModel.toggleSimilarPhotoSelection(path: item.path, group: group)
                                            } label: {
                                                Glyph(isSelected ? "checkmark.circle.fill" : "circle", 15)
                                                    .foregroundStyle(isSelected ? FlagshipPalette.primary : M.quiet)
                                            }
                                            .buttonStyle(.plain)

                                            SimilarPhotoThumbnailView(path: item.path)

                                            VStack(alignment: .leading, spacing: 1) {
                                                HStack(spacing: 6) {
                                                    Text(item.fileName)
                                                        .font(M.Fonts.body)
                                                        .foregroundStyle(M.ink)
                                                        .lineLimit(1)
                                                    if idx == 0 && !isSelected {
                                                        StatusPill(label: t("cleaner.similar.keep_badge"), tone: .ok)
                                                    }
                                                }
                                                Text("\(item.resolutionLabel) · \(CleanerSunburstView.formatBytes(item.allocatedSize))")
                                                    .font(M.Fonts.caption.monospacedDigit())
                                                    .foregroundStyle(M.sub)
                                                Text(item.path)
                                                    .font(M.Fonts.caption)
                                                    .foregroundStyle(M.quiet)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                            Spacer()
                                            Tool("folder", "Finder", side: 22) {
                                                _ = CleanerAuditBroker.shared.revealPath(item.path)
                                            }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(M.over, in: M.shape(8))
                                    }
                                }
                                .padding(10)
                                .background(M.cell, in: M.shape(12))
                            }
                        }
                    }
                } else {
                    FlagshipEmptyState(
                        icon: "photo.on.rectangle.angled",
                        title: t("cleaner.similar.title"),
                        subtitle: t("cleaner.similar.empty")
                    )
                }
            }
        }
    }

    private func similarPhaseLabel(_ phase: SimilarPhotoScanPhase) -> String {
        switch phase {
        case .enumerating: return t("cleaner.similar.phase.enumerating")
        case .hashing: return t("cleaner.similar.phase.hashing")
        case .grouping: return t("cleaner.similar.phase.grouping")
        case .cancelled: return t("cleaner.similar.phase.cancelled")
        case .completed: return t("cleaner.similar.title")
        }
    }
}

// MARK: - Tab 6: Undo & Trash History

struct CleanerUndoHistoryTabView: View {
    @ObservedObject var viewModel: CleanerViewModel
    @ObservedObject var appState: ModivAppState

    private func t(_ key: String) -> String { L10n.t(key, lang: appState.lang) }

    var body: some View {
        FlagshipSectionCard(
            title: "\(t("cleaner.undo.title")) (\(viewModel.trashRecords.count))",
            icon: "arrow.uturn.backward.circle.fill",
            tint: FlagshipPalette.primary
        ) {
            if viewModel.trashRecords.isEmpty {
                FlagshipEmptyState(
                    icon: "arrow.uturn.backward",
                    title: t("cleaner.undo.title"),
                    subtitle: t("cleaner.undo.empty")
                )
            } else {
                VStack(spacing: 7) {
                    ForEach(viewModel.trashRecords.prefix(50)) { rec in
                        HStack(spacing: 10) {
                            Glyph(rec.isRestored ? "checkmark.circle.fill" : "trash.circle", 15)
                                .foregroundStyle(rec.isRestored ? FlagshipPalette.primary : M.sub)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(rec.displayName)
                                        .font(M.Fonts.body)
                                        .fontWeight(.medium)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                    StatusPill(label: rec.category, tone: .neutral)
                                }
                                Text(rec.originalPath)
                                    .font(M.Fonts.caption)
                                    .foregroundStyle(M.quiet)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if !rec.isRestorable, let reasonKey = rec.unrestorableReason, !reasonKey.isEmpty {
                                    Text(t(reasonKey))
                                        .font(M.Fonts.caption)
                                        .foregroundStyle(M.warn)
                                        .lineLimit(2)
                                }
                            }

                            Spacer(minLength: 8)

                            Text(CleanerSunburstView.formatBytes(rec.diskBytes))
                                .font(M.Fonts.caption.monospacedDigit())
                                .foregroundStyle(M.sub)

                            if rec.isRestored {
                                StatusPill(label: t("cleaner.undo.restored"), tone: .ok)
                            } else if !rec.isRestorable {
                                StatusPill(label: t("cleaner.undo.not_restorable"), tone: .warn)
                            } else {
                                Action("arrow.uturn.backward", t("cleaner.undo.restore"), kind: .selected) {
                                    let outcome = viewModel.restoreTrashRecord(rec)
                                    switch outcome {
                                    case .restored:
                                        appState.showToast(t("cleaner.undo.restore_ok"))
                                    case .failed(_, _, let reason):
                                        appState.showToast("\(t("cleaner.undo.restore_failed")): \(t(reason.localizationKey))")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(M.over, in: M.shape(10))
                    }
                }
            }
        }
    }
}
