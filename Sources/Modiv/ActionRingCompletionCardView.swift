import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Borderless Liquid Glass completion card shown after an Action Ring plugin finishes.
/// Displays result summary, data detail, Show in Finder, and Undo actions.
struct ActionRingCompletionCardView: View {
    let result: ActionRingPluginResult
    let lang: ResolvedLanguage
    let isUndone: Bool
    var onShowInFinder: () -> Void
    var onUndo: () -> Void
    var onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var statusSymbol: String {
        if isUndone { return "arrow.uturn.backward.circle.fill" }
        return result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
    }

    private var statusTint: Color {
        if isUndone { return M.accent }
        return result.succeeded ? M.ok : M.danger
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: statusSymbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(statusTint)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(isUndone ? L10n.t("ring.card.undone", lang: lang) : result.summary)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let detail = result.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if result.succeeded && !isUndone && result.canRevealInFinder && !result.outputURLs.isEmpty {
                    Button(action: onShowInFinder) {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L10n.t("ring.card.show_in_finder", lang: lang))
                                .font(.system(size: 11, weight: .semibold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07))
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ring.card.show_in_finder")
                }

                if result.succeeded && !isUndone && result.undoRecord != nil {
                    Button(action: onUndo) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                            Text(L10n.t("ring.card.undo", lang: lang))
                                .font(.system(size: 11, weight: .semibold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(M.accent)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ring.card.undo")
                }

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ring.card.dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minWidth: 360, maxWidth: 480, minHeight: 54)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 14, y: 5)
        )
        .padding(12)
    }
}

/// Manages presentation and auto-dismissal of the Action Ring completion card.
@MainActor
final class ActionRingCompletionCardController {
    static let shared = ActionRingCompletionCardController()

    private var panel: ModivFloatingPanel?
    var activePanel: ModivFloatingPanel? { panel }
    private var dismissWorkItem: DispatchWorkItem?
    private(set) var currentResult: ActionRingPluginResult?
    private(set) var isVisible: Bool = false

    private init() {}

    func show(
        result: ActionRingPluginResult,
        lang: ResolvedLanguage,
        near anchorScreenPoint: CGPoint,
        autoDismissSeconds: TimeInterval = 5.5,
        onUndo: @escaping (ActionRingUndoRecord) -> Bool
    ) {
        dismissWorkItem?.cancel()
        currentResult = result
        isVisible = true

        renderPanel(result: result, lang: lang, isUndone: false, anchorScreenPoint: anchorScreenPoint, onUndo: onUndo)
        scheduleAutoDismiss(after: autoDismissSeconds)
    }

    func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        isVisible = false
        panel?.orderOut(nil)
    }

    private func renderPanel(
        result: ActionRingPluginResult,
        lang: ResolvedLanguage,
        isUndone: Bool,
        anchorScreenPoint: CGPoint,
        onUndo: @escaping (ActionRingUndoRecord) -> Bool
    ) {
        let size = CGSize(width: 488, height: 80)
        let screen = NSScreen.modivScreen(containing: anchorScreenPoint)
        let descriptor = screen?.modivDescriptor ?? FloatingScreenDescriptor(
            id: "display-main",
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            backingScaleFactor: 2.0
        )
        let preferredPoint = CGPoint(x: anchorScreenPoint.x, y: anchorScreenPoint.y - 120)
        let frame = FloatingPanelGeometry.clampCentered(
            at: preferredPoint,
            size: size,
            to: descriptor.visibleFrame,
            margin: 16,
            scale: descriptor.backingScaleFactor
        )

        let cardPanel: ModivFloatingPanel
        if let existing = panel {
            cardPanel = existing
            cardPanel.setFrame(frame, display: true)
        } else {
            let p = ModivFloatingPanel(
                contentRect: frame,
                level: .floating,
                policy: FloatingPanelPolicy(
                    isMovable: true,
                    isMovableByWindowBackground: true,
                    isResizable: false,
                    canBecomeKey: false,
                    activatesAppOnShow: false,
                    ignoresMouseEvents: false,
                    minSize: size,
                    maxSize: size
                ),
                title: "Modiv Action Ring Result"
            )
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel = p
            cardPanel = p
        }

        let view = ActionRingCompletionCardView(
            result: result,
            lang: lang,
            isUndone: isUndone,
            onShowInFinder: { [weak self] in
                if !result.outputURLs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputURLs)
                }
                self?.dismiss()
            },
            onUndo: { [weak self] in
                guard let self, let record = result.undoRecord else { return }
                let restored = onUndo(record)
                if restored {
                    self.renderPanel(
                        result: result,
                        lang: lang,
                        isUndone: true,
                        anchorScreenPoint: anchorScreenPoint,
                        onUndo: onUndo
                    )
                    self.scheduleAutoDismiss(after: 2.2)
                }
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        cardPanel.contentView = hosting
        cardPanel.orderFrontRegardless()
    }

    private func scheduleAutoDismiss(after seconds: TimeInterval) {
        dismissWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.dismiss()
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
}
