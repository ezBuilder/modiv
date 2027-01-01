import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Multi-type borderless clipboard card (supports Grid and List density modes).
struct ClipboardEntryCard: View {
    let entry: ClipboardEntry
    let isSelected: Bool
    let isGrid: Bool
    let shortcutIndex: Int?
    let lang: ResolvedLanguage
    let onSelect: () -> Void
    let onPrimaryPaste: () -> Void
    let onPurePaste: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    var stackPosition: Int? = nil
    var onToggleStack: (() -> Void)? = nil

    @State private var isHovered = false

    private var kindTint: Color {
        switch entry.kind {
        case .text: return FlagshipPalette.primary
        case .code: return FlagshipPalette.indigo
        case .image: return FlagshipPalette.rose
        case .color: return FlagshipPalette.amber
        case .file: return FlagshipPalette.cyan
        case .link: return FlagshipPalette.secondary
        }
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: isGrid ? 10 : 6) {
                headerRow
                contentPreview
                if isGrid { Spacer(minLength: 0) }
                footerRow
            }
            .padding(isGrid ? 13 : 11)
            .frame(maxWidth: .infinity, minHeight: isGrid ? 158 : 78, maxHeight: isGrid ? 158 : nil, alignment: .topLeading)
            .background(cardBackground, in: M.shape(14))
            .shadow(color: Color.black.opacity(isSelected ? 0.09 : 0.045), radius: isSelected ? 9 : 6, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(L10n.t("clipboard.paste_immediately", lang: lang), action: onPrimaryPaste)
            Button(L10n.t("clipboard.paste_plain", lang: lang), action: onPurePaste)
            if let onToggleStack {
                Button(L10n.t(stackPosition == nil ? "clipboard.stack_add" : "clipboard.stack_remove", lang: lang), action: onToggleStack)
            }
            Button(L10n.t(entry.isPinned ? "clipboard.unpin" : "clipboard.pin", lang: lang), action: onTogglePin)
            Button(L10n.t("clipboard.delete", lang: lang), role: .destructive, action: onDelete)
        }
    }

    private var cardBackground: Color {
        if isSelected { return M.selectedRow }
        if isHovered { return M.hoverRow }
        return M.card
    }

    private var headerRow: some View {
        HStack(spacing: 7) {
            Glyph(entry.kind.iconSymbol, 11.5)
                .foregroundStyle(kindTint)
                .frame(width: 22, height: 22)
                .background(kindTint.opacity(0.14), in: M.shape(6))

            Text(L10n.t(entry.kind.localizationKey, lang: lang))
                .font(M.Fonts.caption)
                .fontWeight(.semibold)
                .foregroundStyle(kindTint)
                .lineLimit(1)

            if let lang = entry.codeLanguage {
                Text(lang)
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(M.over, in: Capsule())
            }

            if entry.strippedTrackingParamsCount > 0 {
                Text("-\(entry.strippedTrackingParamsCount) UTM")
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(M.ok)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(M.ok.opacity(0.13), in: Capsule())
            }

            if let ocr = entry.ocrText, !ocr.isEmpty {
                Text("OCR")
                    .font(M.Fonts.mono(9.5))
                    .foregroundStyle(M.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(M.accent.opacity(0.13), in: Capsule())
            }

            Spacer(minLength: 4)

            if let pos = stackPosition {
                Text("#\(pos)")
                    .font(M.Fonts.mono(9.5).monospacedDigit())
                    .fontWeight(.semibold)
                    .foregroundStyle(M.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(M.accent.opacity(0.13), in: Capsule())
            }

            if let idx = shortcutIndex, idx >= 1, idx <= 9 {
                KeyCap(label: "⌘\(idx)")
            }

            if entry.isPinned {
                Glyph("pin.fill", 11)
                    .foregroundStyle(M.accent)
            }
        }
    }

    @ViewBuilder
    private var contentPreview: some View {
        switch entry.kind {
        case .color:
            if let info = entry.colorInfo {
                let swatch = Color(red: info.r, green: info.g, blue: info.b)
                let ink = contrastInk(r: info.r, g: info.g, b: info.b)
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(swatch)
                        .frame(width: isGrid ? 58 : 44, height: isGrid ? 54 : 36)
                        .overlay {
                            Text(info.hex)
                                .font(M.Fonts.mono(9.5))
                                .fontWeight(.bold)
                                .foregroundStyle(ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 4)
                        }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.hex)
                            .font(M.Fonts.mono(13))
                            .fontWeight(.semibold)
                            .foregroundStyle(M.ink)
                        Text(info.rgbString)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                        Text(info.hslString)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }

        case .image:
            HStack(spacing: 10) {
                if let img = ClipboardProBroker.shared.thumbnailImage(for: entry) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: isGrid ? 96 : 56, height: isGrid ? 64 : 42)
                        .clipShape(M.shape(9))
                } else {
                    ZStack {
                        M.shape(9).fill(M.over)
                        Glyph("photo", 18).foregroundStyle(M.quiet)
                    }
                    .frame(width: isGrid ? 96 : 56, height: isGrid ? 64 : 42)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.previewTitle.replacingOccurrences(of: " x ", with: "×"))
                        .font(M.Fonts.mono(12))
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Text(M.formatBytes(Int64(entry.byteSize)))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                    if let ocr = entry.ocrText, !ocr.isEmpty {
                        Text(ocr)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.muted)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

        case .code:
            Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(M.Fonts.mono(11))
                .foregroundStyle(M.ink)
                .lineLimit(isGrid ? 4 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(M.over, in: M.shape(9))

        case .link:
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.urlHost ?? entry.previewTitle)
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ok)
                    .lineLimit(1)
                Text(entry.text)
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.sub)
                    .lineLimit(isGrid ? 3 : 1)
                    .truncationMode(.middle)
            }

        case .file:
            HStack(spacing: 9) {
                Glyph("doc.fill", 18)
                    .foregroundStyle(FlagshipPalette.cyan)
                    .frame(width: 34, height: 34)
                    .background(FlagshipPalette.cyan.opacity(0.14), in: M.shape(9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.previewTitle)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(entry.filePath ?? entry.text)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let sz = entry.fileSizeBytes {
                    Text(M.formatBytes(Int64(sz)))
                        .font(M.Fonts.metric)
                        .foregroundStyle(M.sub)
                }
            }

        case .text:
            Text(entry.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(M.Fonts.body)
                .foregroundStyle(M.ink)
                .lineLimit(isGrid ? 4 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footerRow: some View {
        HStack(spacing: 6) {
            AppGlyph(bundle: entry.sourceAppBundleID, size: 14)
            Text(entry.sourceAppName ?? L10n.t("clipboard.clipboard_fallback", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(Self.relativeTimestamp(entry.updatedAt, lang: lang))
                .font(M.Fonts.caption.monospacedDigit())
                .foregroundStyle(M.quiet)

            Button(action: onPrimaryPaste) {
                Glyph("doc.on.clipboard", 11)
                    .foregroundStyle(M.accent)
                    .frame(width: 22, height: 22)
                    .background(M.accent.opacity(0.13), in: M.shape(6))
            }
            .buttonStyle(.plain)
            .opacity((isHovered || isSelected) ? 1 : 0)
            .allowsHitTesting(isHovered || isSelected)
            .help(L10n.t("clipboard.copy_and_paste", lang: lang))
        }
        .frame(height: 22)
    }

    private func contrastInk(r: Double, g: Double, b: Double) -> Color {
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.62 ? Color(red: 0.06, green: 0.09, blue: 0.14) : .white
    }

    static func relativeTimestamp(_ date: Date, lang: ResolvedLanguage) -> String {
        let sec = max(0, Int(Date().timeIntervalSince(date)))
        if sec < 60 { return L10n.t("clipboard.time_now", lang: lang) }
        let mins = sec / 60
        if mins < 60 { return L10n.tf("clipboard.time_min", lang: lang, mins) }
        let hrs = mins / 60
        if hrs < 24 { return L10n.tf("clipboard.time_hr", lang: lang, hrs) }
        let days = hrs / 24
        return L10n.tf("clipboard.time_day", lang: lang, days)
    }
}

/// Right-hand detail & transformation inspector for Clipboard Pro Studio.
struct ClipboardDetailInspectorView: View {
    let entry: ClipboardEntry
    let pinboards: [ClipboardPinboard]
    let isRunningOCR: Bool
    let lang: ResolvedLanguage
    let onPaste: (_ plain: Bool) -> Void
    let onRunOCR: () -> Void
    let onCopyText: (String) -> Void
    let onCleanURL: () -> Void
    let onTogglePin: () -> Void
    let onAssignPinboard: (_ boardID: String, _ assigned: Bool) -> Void
    let onDelete: () -> Void
    var stackPosition: Int? = nil
    var onToggleStack: (() -> Void)? = nil

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack(spacing: 10) {
                    AppGlyph(bundle: entry.sourceAppBundleID, size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.previewTitle.isEmpty ? L10n.t(entry.kind.localizationKey, lang: lang) : entry.previewTitle)
                            .font(M.Fonts.title)
                            .foregroundStyle(M.ink)
                            .lineLimit(1)
                        Text("\(entry.sourceAppName ?? "macOS") · \(M.formatBytes(Int64(entry.byteSize)))")
                            .font(M.Fonts.caption.monospacedDigit())
                            .foregroundStyle(M.sub)
                    }
                    Spacer()
                    Tool(entry.isPinned ? "pin.fill" : "pin", L10n.t(entry.isPinned ? "clipboard.unpin" : "clipboard.pin", lang: lang), selected: entry.isPinned, side: 28, action: onTogglePin)
                    Tool("trash", L10n.t("clipboard.delete", lang: lang), side: 28, action: onDelete)
                }

                // Primary Actions
                HStack(spacing: 8) {
                    Primary(
                        title: L10n.t("clipboard.paste", lang: lang),
                        icon: "arrow.turn.down.left"
                    ) { onPaste(false) }

                    Action("doc.plaintext", L10n.t("clipboard.pure_paste", lang: lang), kind: .soft) {
                        onPaste(true)
                    }
                }

                if let onToggleStack {
                    Action(
                        stackPosition == nil ? "list.number" : "minus.circle",
                        stackPosition.map { "\(L10n.t("clipboard.stack_remove", lang: lang)) (#\($0))" }
                            ?? L10n.t("clipboard.stack_add", lang: lang),
                        kind: stackPosition == nil ? .soft : .selected,
                        action: onToggleStack
                    )
                }

                // Rich Preview Surface
                previewBody

                // Vision OCR Section for Images
                if entry.kind == .image {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Glyph("text.viewfinder", 13).foregroundStyle(M.accent)
                            Text(L10n.t("clipboard.ocr_title", lang: lang))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.ink)
                            Spacer()
                            Action(
                                isRunningOCR ? "hourglass" : "sparkles",
                                L10n.t(isRunningOCR ? "clipboard.ocr_scanning" : "clipboard.ocr_extract", lang: lang),
                                kind: .selected,
                                action: onRunOCR
                            )
                            .disabled(isRunningOCR)
                        }

                        if let ocr = entry.ocrText, !ocr.isEmpty {
                            Text(ocr)
                                .font(M.Fonts.body)
                                .foregroundStyle(M.ink)
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(M.over, in: M.shape(10))

                            HStack {
                                Action("doc.on.doc", L10n.t("clipboard.ocr_copy", lang: lang), kind: .soft) {
                                    onCopyText(ocr)
                                }
                                Spacer()
                            }
                        }
                    }
                    .padding(12)
                    .background(M.over.opacity(0.6), in: M.shape(12))
                }

                // URL Tracking Strip Transform
                if entry.kind == .link {
                    let cleaned = ClipboardProBroker.cleanTrackingParameters(from: entry.rawText)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Glyph("link.badge.plus", 13).foregroundStyle(M.ok)
                            Text(L10n.t("clipboard.url_pipeline", lang: lang))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                            Spacer()
                            if entry.strippedTrackingParamsCount > 0 || cleaned.removedCount > 0 {
                                StatusPill(
                                    label: L10n.t("clipboard.tracking_stripped", lang: lang),
                                    tone: .ok
                                )
                            }
                        }
                        HStack(spacing: 8) {
                            Action("safari", L10n.t("clipboard.open_link", lang: lang), kind: .soft) {
                                if let url = URL(string: entry.text) {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Action("wand.and.stars", L10n.t("clipboard.copy_clean_url", lang: lang), kind: .selected, action: onCleanURL)
                        }
                    }
                    .padding(12)
                    .background(M.over.opacity(0.6), in: M.shape(12))
                }

                // File Reveal Action
                if entry.kind == .file, let path = entry.filePath {
                    HStack(spacing: 8) {
                        Action("folder", L10n.t("clipboard.reveal_finder", lang: lang), kind: .soft) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                        Action("doc.on.doc", L10n.t("clipboard.copy_path", lang: lang), kind: .soft) {
                            onCopyText(path)
                        }
                    }
                }

                // Pinboards Assignment
                if !pinboards.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("clipboard.pinboards", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                        FlowChipLayout(spacing: 6, rowSpacing: 6) {
                            ForEach(pinboards) { board in
                                let assigned = entry.pinboardIDs.contains(board.id)
                                Button {
                                    onAssignPinboard(board.id, !assigned)
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(FlagshipPalette.series(board.tintIndex))
                                            .frame(width: 7, height: 7)
                                        Text(board.name)
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(assigned ? M.selectedInk : M.sub)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(assigned ? M.selectedRow : M.over, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Metadata rows
                VStack(spacing: 6) {
                    FlagshipMetricRow(
                        label: L10n.t("clipboard.type", lang: lang),
                        value: L10n.t(entry.kind.localizationKey, lang: lang),
                        icon: entry.kind.iconSymbol,
                        monospaced: false
                    )
                    FlagshipMetricRow(
                        label: L10n.t("clipboard.chars_lines", lang: lang),
                        value: "\(entry.text.count) · \(entry.text.components(separatedBy: .newlines).count)L",
                        icon: "textformat.123"
                    )
                }
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .elevatedCard(16)
    }

    @ViewBuilder
    private var previewBody: some View {
        switch entry.kind {
        case .color:
            if let info = entry.colorInfo {
                let swatch = Color(red: info.r, green: info.g, blue: info.b)
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(swatch)
                        .frame(height: 92)
                    FlagshipMetricRow(label: "HEX", value: info.hex, icon: "number") { onCopyText(info.hex) }
                    FlagshipMetricRow(label: "RGB", value: info.rgbString, icon: "circle.lefthalf.filled") { onCopyText(info.rgbString) }
                    FlagshipMetricRow(label: "HSL", value: info.hslString, icon: "dial.medium") { onCopyText(info.hslString) }
                }
            }

        case .image:
            if let data = ClipboardProBroker.shared.fullImageData(for: entry),
               let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(M.shape(12))
                    .background(M.over, in: M.shape(12))
            } else {
                Text(entry.previewTitle)
                    .font(M.Fonts.mono(12))
                    .foregroundStyle(M.sub)
            }

        case .code:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(entry.text)
                    .font(M.Fonts.mono(11.5))
                    .foregroundStyle(M.ink)
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
            .background(M.over, in: M.shape(12))

        default:
            Text(entry.text)
                .font(M.Fonts.body)
                .foregroundStyle(M.ink)
                .textSelection(.enabled)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M.over, in: M.shape(12))
        }
    }
}
