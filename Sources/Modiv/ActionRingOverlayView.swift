import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Observable view model for live Action Ring updates without recreating NSHostingView.
@MainActor
final class ActionRingViewModel: ObservableObject {
    @Published var context: ActionRingContext
    @Published var selectedIndex: Int?
    @Published var lang: ResolvedLanguage
    @Published var statusBanner: String?

    init(
        context: ActionRingContext = ActionRingLogic.resolveContext(urls: []),
        selectedIndex: Int? = nil,
        lang: ResolvedLanguage = .ko,
        statusBanner: String? = nil
    ) {
        self.context = context
        self.selectedIndex = selectedIndex
        self.lang = lang
        self.statusBanner = statusBanner
    }
}

/// Borderless Liquid Glass radial Action Ring view displayed around the pointer.
/// Supports both live interactive mode (`ActionRingViewModel`) and deterministic headless preview rendering.
struct ActionRingOverlayView: View {
    @ObservedObject var viewModel: ActionRingViewModel
    var onSelectPlugin: (ActionRingPluginDescriptor) -> Void
    var onHoverIndex: (Int?) -> Void
    var onDismiss: () -> Void

    init(
        viewModel: ActionRingViewModel,
        onSelectPlugin: @escaping (ActionRingPluginDescriptor) -> Void,
        onHoverIndex: @escaping (Int?) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onSelectPlugin = onSelectPlugin
        self.onHoverIndex = onHoverIndex
        self.onDismiss = onDismiss
    }

    /// Convenience initializer for deterministic headless rendering / previews.
    init(
        context: ActionRingContext,
        selectedIndex: Int?,
        lang: ResolvedLanguage,
        statusBanner: String? = nil,
        onSelectPlugin: @escaping (ActionRingPluginDescriptor) -> Void = { _ in },
        onHoverIndex: @escaping (Int?) -> Void = { _ in },
        onDismiss: @escaping () -> Void = {}
    ) {
        self.viewModel = ActionRingViewModel(
            context: context,
            selectedIndex: selectedIndex,
            lang: lang,
            statusBanner: statusBanner
        )
        self.onSelectPlugin = onSelectPlugin
        self.onHoverIndex = onHoverIndex
        self.onDismiss = onDismiss
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var context: ActionRingContext { viewModel.context }
    private var selectedIndex: Int? { viewModel.selectedIndex }
    private var lang: ResolvedLanguage { viewModel.lang }
    private var statusBanner: String? { viewModel.statusBanner }

    private var diameter: CGFloat { ActionRingGeometry.panelDiameter }
    private var ringDiameter: CGFloat { ActionRingGeometry.outerRingDiameter }
    private var center: CGPoint { CGPoint(x: diameter / 2, y: diameter / 2) }
    private var activePlugin: ActionRingPluginDescriptor? {
        guard let idx = selectedIndex, idx >= 0, idx < context.plugins.count else { return nil }
        return context.plugins[idx]
    }

    private func localizedTitle(for plugin: ActionRingPluginDescriptor) -> String {
        let translated = L10n.t(plugin.titleKey, lang: lang)
        return translated == plugin.titleKey ? plugin.fallbackTitle : translated
    }

    var body: some View {
        ZStack {
            // Outer radial glass halo (padded inside panelDiameter so shadow never clips)
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: ringDiameter, height: ringDiameter)
                .overlay(
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 28,
                                endRadius: ringDiameter / 2
                            )
                        )
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.38 : 0.15), radius: 16, y: 6)

            // Active directional wedge highlight
            if let idx = selectedIndex, !context.plugins.isEmpty {
                ActionRingWedgeShape(
                    index: idx,
                    count: context.plugins.count,
                    innerRadius: 48,
                    outerRadius: (ringDiameter - 4) / 2
                )
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16))
                .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: idx)
            }

            // Orbiting plugin nodes (up to 8 slices)
            ForEach(Array(context.plugins.enumerated()), id: \.element.id) { index, plugin in
                let count = context.plugins.count
                let orbitRadius: CGFloat = count >= 7 ? 106 : ActionRingGeometry.outerOrbitRadius
                let offset = ActionRingGeometry.itemOffset(
                    index: index,
                    count: count,
                    radius: orbitRadius
                )
                let isSelected = selectedIndex == index
                let circleSize: CGFloat = isSelected ? 40 : (count >= 7 ? 33 : 36)

                Button {
                    onSelectPlugin(plugin)
                } label: {
                    VStack(spacing: 3) {
                        ZStack {
                            Circle()
                                .fill(
                                    isSelected
                                        ? Color.accentColor
                                        : (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07))
                                )
                                .frame(width: circleSize, height: circleSize)

                            Image(systemName: plugin.symbolName)
                                .font(.system(size: isSelected ? 15 : 13.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }

                        Text(localizedTitle(for: plugin))
                            .font(.system(size: count >= 7 ? 9.5 : 10, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: count >= 7 ? 66 : 74)
                    }
                    .scaleEffect(isSelected && !reduceMotion ? 1.07 : 1.0)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: isSelected)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ring.plugin.\(plugin.id)")
                .offset(x: offset.x, y: offset.y)
            }

            // Center hub badge
            centerHub
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let vec = CGVector(dx: location.x - center.x, dy: location.y - center.y)
                let idx = ActionRingGeometry.selectedIndex(offset: vec, itemCount: context.plugins.count)
                onHoverIndex(idx)
            case .ended:
                onHoverIndex(nil)
            }
        }
    }

    private var centerHub: some View {
        ZStack {
            VStack(spacing: 3) {
                if let plugin = activePlugin {
                    Image(systemName: plugin.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(localizedTitle(for: plugin))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 72)
                } else {
                    ModivMark(size: 16)
                    Text(centerHeadline)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 74)
                    if let statusBanner, !statusBanner.isEmpty {
                        Text(statusBanner)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 72)
                    } else if !context.urls.isEmpty {
                        Text(context.urls.count == 1
                             ? context.urls[0].lastPathComponent
                             : L10n.tf("ring.center.files_count", lang: lang, context.urls.count))
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 72)
                    }
                }
            }
            .frame(width: 86, height: 86)
            .background(
                Circle()
                    .fill(colorScheme == .dark ? Color.black.opacity(0.46) : Color.white.opacity(0.82))
            )

            // Drag (> 3pt) moves the Ring natively; short click dismisses.
            RingCenterDragOrClickOverlay(onClick: onDismiss)
                .frame(width: 86, height: 86)
                .clipShape(Circle())
        }
    }

    private var centerHeadline: String {
        if context.urls.isEmpty {
            return L10n.t("ring.center.quick_actions", lang: lang)
        }
        return L10n.t("ring.title", lang: lang)
    }
}

/// Radial slice shape aligned with `ActionRingGeometry` (index 0 centered at 12 o'clock, clockwise).
private struct ActionRingWedgeShape: Shape {
    let index: Int
    let count: Int
    let innerRadius: CGFloat
    let outerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard count > 0 else { return Path() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let step = 360.0 / Double(count)
        // SwiftUI Angle 0° is 3 o'clock; 12 o'clock is -90°
        let midDeg = -90.0 + Double(index) * step
        let startAngle = Angle(degrees: midDeg - step / 2 + 2)
        let endAngle = Angle(degrees: midDeg + step / 2 - 2)

        var path = Path()
        path.addArc(center: center, radius: outerRadius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        path.addArc(center: center, radius: innerRadius, startAngle: endAngle, endAngle: startAngle, clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// Center hub overlay: dragging moves the floating panel natively; short click invokes `onClick`.
private struct RingCenterDragOrClickOverlay: NSViewRepresentable {
    var onClick: () -> Void

    func makeNSView(context: Context) -> RingDragOrClickNSView {
        let view = RingDragOrClickNSView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: RingDragOrClickNSView, context: Context) {
        nsView.onClick = onClick
    }
}

private final class RingDragOrClickNSView: NSView {
    var onClick: (() -> Void)?
    private var mouseDownScreenPoint: CGPoint?
    private var mouseDownWindowOrigin: CGPoint?
    private var didDrag: Bool = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPoint = NSEvent.mouseLocation
        mouseDownWindowOrigin = window?.frame.origin
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startScreen = mouseDownScreenPoint,
              let startOrigin = mouseDownWindowOrigin,
              let win = window
        else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - startScreen.x
        let dy = current.y - startScreen.y
        if !didDrag && hypot(dx, dy) < 3.0 {
            return
        }
        didDrag = true
        let newOrigin = CGPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        win.setFrameOrigin(newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownScreenPoint = nil
            mouseDownWindowOrigin = nil
            didDrag = false
        }
        if didDrag {
            if let win = window {
                let center = CGPoint(x: win.frame.midX, y: win.frame.midY)
                if let screen = NSScreen.modivScreen(containing: center) {
                    let clamped = FloatingPanelGeometry.clampFrame(
                        win.frame,
                        to: screen.visibleFrame,
                        margin: 12,
                        scale: screen.backingScaleFactor
                    )
                    if clamped != win.frame {
                        win.setFrame(clamped, display: true)
                    }
                }
            }
            return
        }
        onClick?()
    }
}
