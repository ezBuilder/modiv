import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Lazy Page Organizer View (Drag & Keyboard Reorder, Rotate, Delete, Undo)

struct PDFPageOrganizerView: View {
    let documentURL: URL
    let password: String?
    let lang: ResolvedLanguage
    @Binding var organizer: PDFPageOrganizerState
    let isBusy: Bool
    let onSaveOrder: ([PDFPageDraft]) -> Void

    @State private var selectedPageID: UUID?
    @State private var draggedPageID: UUID?

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 136), spacing: 10)
    ]

    var body: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.organizer.title", lang: lang),
            icon: "rectangle.grid.2x2.fill",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("pdfstudio.organizer.subtitle", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                FlowChipLayout(spacing: 6, rowSpacing: 6) {
                    Action("arrow.left", L10n.t("pdfstudio.organizer.move_prev", lang: lang), kind: .soft) {
                        guard let id = selectedPageID else { return }
                        _ = organizer.movePage(id: id, by: -1)
                    }
                    .disabled(isBusy || selectedPageID == nil)

                    Action("arrow.right", L10n.t("pdfstudio.organizer.move_next", lang: lang), kind: .soft) {
                        guard let id = selectedPageID else { return }
                        _ = organizer.movePage(id: id, by: 1)
                    }
                    .disabled(isBusy || selectedPageID == nil)

                    Action("rotate.left", L10n.t("pdfstudio.organizer.rotate_ccw", lang: lang), kind: .soft) {
                        guard let id = selectedPageID else { return }
                        _ = organizer.rotatePage(id: id, by: -90)
                    }
                    .disabled(isBusy || selectedPageID == nil)

                    Action("rotate.right", L10n.t("pdfstudio.organizer.rotate_cw", lang: lang), kind: .soft) {
                        guard let id = selectedPageID else { return }
                        _ = organizer.rotatePage(id: id, by: 90)
                    }
                    .disabled(isBusy || selectedPageID == nil)

                    Action("trash", L10n.t("pdfstudio.organizer.delete", lang: lang), kind: .soft) {
                        guard let id = selectedPageID else { return }
                        if organizer.deletePage(id: id) {
                            selectedPageID = organizer.pages.first?.id
                        }
                    }
                    .disabled(isBusy || selectedPageID == nil || organizer.pages.count <= 1)

                    Action("arrow.uturn.backward", L10n.t("pdfstudio.organizer.undo", lang: lang), kind: .soft) {
                        _ = organizer.undo()
                    }
                    .disabled(isBusy || !organizer.canUndo)

                    Action("arrow.uturn.forward", L10n.t("pdfstudio.organizer.redo", lang: lang), kind: .soft) {
                        _ = organizer.redo()
                    }
                    .disabled(isBusy || !organizer.canRedo)

                    Action("square.and.arrow.down", L10n.t("pdfstudio.organizer.save", lang: lang), kind: .primary) {
                        onSaveOrder(organizer.pages)
                    }
                    .disabled(isBusy || !organizer.hasChanges)
                }

                Text(L10n.t("pdfstudio.organizer.keyboard_hint", lang: lang))
                    .font(M.Fonts.small)
                    .foregroundStyle(M.sub)

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Array(organizer.pages.enumerated()), id: \.element.id) { index, draft in
                            PDFPageThumbnailCard(
                                documentURL: documentURL,
                                password: password,
                                draft: draft,
                                displayOrder: index + 1,
                                isSelected: selectedPageID == draft.id,
                                lang: lang,
                                onSelect: { selectedPageID = draft.id }
                            )
                            .onDrag {
                                draggedPageID = draft.id
                                return NSItemProvider(object: draft.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [UTType.plainText],
                                delegate: PDFPageDropDelegate(
                                    targetID: draft.id,
                                    draggedID: $draggedPageID,
                                    organizer: $organizer
                                )
                            )
                        }
                    }
                    .padding(4)
                }
                .frame(minHeight: 168, maxHeight: 280)
                .background(M.over, in: M.shape(10))
                .focusable()
                .onKeyPress { press in
                    handleKeyPress(press)
                }
            }
        }
        .onAppear {
            if selectedPageID == nil {
                selectedPageID = organizer.pages.first?.id
            }
        }
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard !isBusy else { return .ignored }
        if press.modifiers.contains(.command), press.characters.lowercased() == "z" {
            if press.modifiers.contains(.shift) {
                return organizer.redo() ? .handled : .ignored
            }
            return organizer.undo() ? .handled : .ignored
        }
        guard let id = selectedPageID else { return .ignored }
        switch press.key {
        case .leftArrow:
            return organizer.movePage(id: id, by: -1) ? .handled : .ignored
        case .rightArrow:
            return organizer.movePage(id: id, by: 1) ? .handled : .ignored
        case .delete, .deleteForward:
            if organizer.deletePage(id: id) {
                selectedPageID = organizer.pages.first?.id
                return .handled
            }
            return .ignored
        default:
            let ch = press.characters.lowercased()
            if ch == "r" {
                return organizer.rotatePage(id: id, by: 90) ? .handled : .ignored
            }
            if ch == "l" {
                return organizer.rotatePage(id: id, by: -90) ? .handled : .ignored
            }
            return .ignored
        }
    }
}

private struct PDFPageThumbnailCard: View {
    let documentURL: URL
    let password: String?
    let draft: PDFPageDraft
    let displayOrder: Int
    let isSelected: Bool
    let lang: ResolvedLanguage
    let onSelect: () -> Void

    @State private var image: NSImage?

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(M.card)
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding(4)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .frame(height: 112)

                HStack(spacing: 4) {
                    Text(L10n.tf("pdfstudio.organizer.page_label", lang: lang, displayOrder))
                        .font(M.Fonts.small.monospacedDigit())
                        .fontWeight(.semibold)
                        .foregroundStyle(isSelected ? M.accent : M.ink)
                        .lineLimit(1)
                    if draft.effectiveRotation != 0 {
                        Text("\(draft.effectiveRotation)°")
                            .font(M.Fonts.mono(10))
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                    }
                }
            }
            .padding(7)
            .background(isSelected ? M.accent.opacity(0.14) : M.card, in: M.shape(10))
        }
        .buttonStyle(.plain)
        .task(id: "\(documentURL.path)#\(draft.sourcePageIndex)#\(draft.effectiveRotation)") {
            let url = documentURL
            let idx = draft.sourcePageIndex
            let rot = draft.effectiveRotation
            let pw = password
            let rendered = await Task.detached(priority: .utility) {
                PDFStudioBroker.shared.thumbnail(
                    for: url,
                    pageIndex: idx,
                    rotationOverride: rot,
                    maxDimension: 180,
                    password: pw
                )
            }.value
            if !Task.isCancelled {
                image = rendered
            }
        }
    }
}

private struct PDFPageDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggedID: UUID?
    @Binding var organizer: PDFPageOrganizerState

    func dropEntered(info: DropInfo) {
        guard let draggedID, draggedID != targetID,
              let fromIdx = organizer.pages.firstIndex(where: { $0.id == draggedID }),
              let toIdx = organizer.pages.firstIndex(where: { $0.id == targetID }) else {
            return
        }
        _ = organizer.movePage(from: fromIdx, to: toIdx)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}
