import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - Multi-Item NSDraggingSource Handle (Copy vs Move Explicit)

struct ShelfMultiDragHandle: NSViewRepresentable {
    let urls: [URL]
    let mode: ShelfDragTransferMode
    let title: String
    let onDragCompleted: () -> Void

    func makeNSView(context: Context) -> ShelfMultiDragNSView {
        let view = ShelfMultiDragNSView()
        view.configure(urls: urls, mode: mode, title: title, onDragCompleted: onDragCompleted)
        return view
    }

    func updateNSView(_ nsView: ShelfMultiDragNSView, context: Context) {
        nsView.configure(urls: urls, mode: mode, title: title, onDragCompleted: onDragCompleted)
    }
}

final class ShelfMultiDragNSView: NSView, NSDraggingSource {
    private var urls: [URL] = []
    private var mode: ShelfDragTransferMode = .copy
    private var titleText: String = ""
    private var onDragCompleted: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    func configure(urls: [URL], mode: ShelfDragTransferMode, title: String, onDragCompleted: @escaping () -> Void) {
        self.urls = urls
        self.mode = mode
        self.titleText = title
        self.onDragCompleted = onDragCompleted
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(120, CGFloat(titleText.count) * 8 + 36), height: 28)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
        let bg = mode == .move
            ? NSColor.systemOrange.withAlphaComponent(0.18)
            : NSColor.controlAccentColor.withAlphaComponent(0.16)
        bg.setFill()
        path.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: mode == .move ? NSColor.systemOrange : NSColor.controlAccentColor
        ]
        let str = NSAttributedString(string: titleText, attributes: attrs)
        let size = str.size()
        let pt = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
        str.draw(at: pt)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !urls.isEmpty else { return }
        let draggingItems: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 36, height: 36)
            let offset = CGFloat(min(idx, 4)) * 3
            item.setDraggingFrame(NSRect(x: offset, y: offset, width: 36, height: 36), contents: icon)
            return item
        }
        beginDraggingSession(with: draggingItems, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        mode.dragOperation
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] {
            onDragCompleted?()
        }
    }
}

// MARK: - Copy vs Move Mode Bar & Missing Originals Banner

struct ShelfTransferModeAndSafetyBar: View {
    let items: [NotchShelfItem]
    let mode: ShelfDragTransferMode
    let lang: ResolvedLanguage
    let onModeChange: (ShelfDragTransferMode) -> Void
    let onRefreshStatus: () -> Void
    let onPruneMissing: () -> Void
    let onDragAllCompleted: () -> Void

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private var availableFileURLs: [URL] {
        items.filter { $0.availability == .available }.compactMap(\.fileURL)
    }

    private var missingCount: Int {
        items.filter { $0.availability == .missing }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(t("shelf.drag.mode_label"))
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.sub)

                Action(
                    "doc.on.doc",
                    t("shelf.drag.mode_copy"),
                    kind: mode == .copy ? .selected : .soft
                ) {
                    onModeChange(.copy)
                }

                Action(
                    "arrow.right.doc.on.clipboard",
                    t("shelf.drag.mode_move"),
                    kind: mode == .move ? .selected : .soft
                ) {
                    onModeChange(.move)
                }

                Spacer(minLength: 6)

                if !availableFileURLs.isEmpty {
                    ShelfMultiDragHandle(
                        urls: availableFileURLs,
                        mode: mode,
                        title: L10n.tf("shelf.drag.all_items_count", lang: lang, availableFileURLs.count),
                        onDragCompleted: onDragAllCompleted
                    )
                    .frame(height: 28)
                    .fixedSize(horizontal: true, vertical: true)
                }
            }

            HStack(spacing: 6) {
                Glyph(mode == .copy ? "shield.checkered" : "arrow.uturn.right.circle", 12)
                    .foregroundStyle(mode == .copy ? FlagshipPalette.primary : M.warn)
                Text(mode == .copy ? t("shelf.drag.mode_copy_hint") : t("shelf.drag.mode_move_hint"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Action("arrow.clockwise", t("shelf.safety.refresh_status"), kind: .soft) {
                    onRefreshStatus()
                }
            }

            if missingCount > 0 {
                HStack(spacing: 8) {
                    Glyph("exclamationmark.triangle.fill", 13)
                        .foregroundStyle(M.warn)
                    Text(L10n.tf("shelf.safety.missing_banner_count", lang: lang, missingCount))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.warn)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Action("trash.slash", t("shelf.safety.prune_missing"), kind: .soft) {
                        onPruneMissing()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(M.warn.opacity(0.12), in: M.shape(10))
            }
        }
        .padding(10)
        .background(M.over, in: M.shape(12))
    }
}

// MARK: - Instant Drop Actions Card (Resize / Convert / Cancellable ZIP)

struct ShelfInstantActionsCard: View {
    let items: [NotchShelfItem]
    let lang: ResolvedLanguage
    let isRunning: Bool
    let statusMessage: String?
    let onResize: (Int) -> Void
    let onConvert: (ShelfImageFormat) -> Void
    let onArchiveZIP: () -> Void
    let onCancel: () -> Void

    @State private var selectedResizePx: Int = 1280
    @State private var selectedFormat: ShelfImageFormat = .png

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    private var imageCount: Int {
        items.filter { $0.isImageFile }.count
    }

    private var fileCount: Int {
        items.filter { $0.availability == .available && $0.fileURL != nil }.count
    }

    var body: some View {
        FlagshipSectionCard(
            title: t("shelf.actions.title"),
            icon: "bolt.fill",
            tint: FlagshipPalette.secondary
        ) {
            if isRunning {
                Action("xmark.circle.fill", t("shelf.actions.cancel"), kind: .destructive) {
                    onCancel()
                }
            } else {
                StatusPill(label: L10n.tf("shelf.actions.counts_pill", lang: lang, fileCount, imageCount), tone: .neutral)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(t("shelf.actions.resize"))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.sub)
                        .frame(minWidth: 96, idealWidth: 124, maxWidth: 160, alignment: .leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach([800, 1280, 1920], id: \.self) { px in
                        Action(
                            "arrow.up.left.and.arrow.down.right",
                            "\(px)px",
                            kind: selectedResizePx == px ? .selected : .soft
                        ) {
                            selectedResizePx = px
                        }
                    }

                    Spacer(minLength: 4)

                    Action("wand.and.stars", t("shelf.actions.resize"), kind: .primary) {
                        onResize(selectedResizePx)
                    }
                    .disabled(isRunning || imageCount == 0)
                }

                HStack(spacing: 8) {
                    Text(t("shelf.actions.convert"))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.sub)
                        .frame(minWidth: 96, idealWidth: 124, maxWidth: 160, alignment: .leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(ShelfImageFormat.allCases, id: \.self) { fmt in
                        Action(
                            "photo",
                            fmt.displayLabel,
                            kind: selectedFormat == fmt ? .selected : .soft
                        ) {
                            selectedFormat = fmt
                        }
                    }

                    Spacer(minLength: 4)

                    Action("arrow.triangle.2.circlepath", t("shelf.actions.convert"), kind: .primary) {
                        onConvert(selectedFormat)
                    }
                    .disabled(isRunning || imageCount == 0)
                }

                HStack(spacing: 8) {
                    Action("doc.zipper", t("shelf.actions.zip"), kind: .selected) {
                        onArchiveZIP()
                    }
                    .disabled(isRunning || fileCount == 0)

                    if isRunning {
                        ProgressView().controlSize(.small)
                        Text(t("shelf.actions.running"))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                    } else if let statusMessage, !statusMessage.isEmpty {
                        Text(statusMessage)
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

// MARK: - Per-App Ignore List Card

struct ShelfAppIgnoreCard: View {
    let ignoredBundleIDs: [String]
    let lang: ResolvedLanguage
    let onAdd: (String) -> Void
    let onRemove: (String) -> Void

    @State private var bundleIDInput: String = ""

    private func t(_ key: String) -> String { L10n.t(key, lang: lang) }

    var body: some View {
        FlagshipSectionCard(
            title: t("shelf.ignore.title"),
            icon: "hand.raised.slash.fill",
            tint: FlagshipPalette.indigo
        ) {
            StatusPill(label: "\(ignoredBundleIDs.count)", tone: .neutral)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("shelf.ignore.subtitle"))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)

                HStack(spacing: 8) {
                    Field(
                        hint: t("shelf.ignore.placeholder"),
                        value: $bundleIDInput,
                        icon: "app.badge"
                    )
                    Action("plus.circle.fill", t("shelf.ignore.add"), kind: .primary) {
                        let trimmed = bundleIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onAdd(trimmed)
                        bundleIDInput = ""
                    }
                }

                if ignoredBundleIDs.isEmpty {
                    Text(t("shelf.ignore.empty"))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                } else {
                    FlowChipLayout(spacing: 6, rowSpacing: 6) {
                        ForEach(ignoredBundleIDs, id: \.self) { bid in
                            HStack(spacing: 5) {
                                Text(bid)
                                    .font(M.Fonts.caption.monospaced())
                                    .foregroundStyle(M.ink)
                                    .lineLimit(1)
                                Button {
                                    onRemove(bid)
                                } label: {
                                    Glyph("xmark", 9)
                                        .foregroundStyle(M.sub)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L10n.t("common.remove", lang: lang))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(M.over, in: M.shape(8))
                        }
                    }
                }
            }
        }
    }
}
