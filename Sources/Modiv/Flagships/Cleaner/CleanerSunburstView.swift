import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// DaisyDisk급 60fps SwiftUI `Canvas` 인터랙티브 방사형 Sunburst 디스크 맵 + 드릴다운 + 수집함(Collector).
/// 보더리스·무녹색 고대비(FlagshipPalette) 규율을 준수하며, 호버·클릭 극좌표 히트 테스트를 제공한다.
struct CleanerSunburstView: View {
    let rootNode: DiskNode
    let breadcrumbPath: [DiskNode]
    let collectedPaths: Set<String>
    let lang: ResolvedLanguage
    let compact: Bool
    let onDrillDown: (DiskNode) -> Void
    let onSelectBreadcrumb: (Int) -> Void
    let onGoUp: () -> Void
    let onToggleCollect: (DiskNode) -> Void
    let onRevealInFinder: (String) -> Void

    @State private var hoveredArcID: String?

    private struct SunburstArc: Identifiable {
        let id: String
        let node: DiskNode
        let ring: Int // 1...4
        let startAngle: Double // radians, -pi/2 top
        let endAngle: Double
        let color: Color
        let isOtherBucket: Bool
    }

    private var arcs: [SunburstArc] {
        buildArcs(from: rootNode)
    }

    private var hoveredNode: DiskNode? {
        guard let id = hoveredArcID else { return nil }
        return arcs.first(where: { $0.id == id })?.node
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            breadcrumbBar

            if compact {
                VStack(spacing: 14) {
                    sunburstCanvasPanel
                    rankedChildrenList
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    sunburstCanvasPanel
                        .frame(width: 316, height: 316)
                    rankedChildrenList
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - Breadcrumb Trail

    private var breadcrumbBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(breadcrumbPath.enumerated()), id: \.element.id) { idx, node in
                    let isLast = idx == breadcrumbPath.count - 1
                    Button {
                        if !isLast { onSelectBreadcrumb(idx) }
                    } label: {
                        HStack(spacing: 4) {
                            if idx == 0 {
                                Glyph("internaldrive.fill", 11).foregroundStyle(FlagshipPalette.primary)
                            }
                            Text(node.name)
                                .font(M.Fonts.small)
                                .fontWeight(isLast ? .bold : .medium)
                                .foregroundStyle(isLast ? M.ink : M.sub)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(isLast ? M.selectedRow : M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if !isLast {
                        Glyph("chevron.right", 9).foregroundStyle(M.quiet)
                    }
                }
            }
        }
    }

    // MARK: - Interactive 60fps Sunburst Canvas

    private var sunburstCanvasPanel: some View {
        let activeFocus = hoveredNode ?? rootNode
        let canGoUp = breadcrumbPath.count > 1

        return GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let outerR = side * 0.48
            let innerR = side * 0.19
            let ringStep = (outerR - innerR) / 4.0

            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width * 0.5, y: size.height * 0.5)

                    // Subtle concentric base track
                    var baseCircle = Path()
                    baseCircle.addArc(center: c, radius: outerR, startAngle: .radians(0), endAngle: .radians(.pi * 2), clockwise: false)
                    ctx.fill(baseCircle, with: .color(Color.primary.opacity(0.035)))

                    for arc in arcs {
                        let r0 = innerR + CGFloat(arc.ring - 1) * ringStep + 1.5
                        let r1 = innerR + CGFloat(arc.ring) * ringStep - 1.5
                        let isHovered = (hoveredArcID == arc.id)
                        let isCollected = collectedPaths.contains(arc.node.path)
                        let padAngle = min(0.014, (arc.endAngle - arc.startAngle) * 0.14)
                        let a0 = arc.startAngle + padAngle * 0.5
                        let a1 = max(a0 + 0.008, arc.endAngle - padAngle * 0.5)

                        var wedge = Path()
                        wedge.addArc(center: c, radius: r1 + (isHovered ? 3.5 : 0), startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                        wedge.addArc(center: c, radius: r0, startAngle: .radians(a1), endAngle: .radians(a0), clockwise: true)
                        wedge.closeSubpath()

                        let opacity: Double
                        if isHovered {
                            opacity = 1.0
                        } else if hoveredArcID != nil {
                            opacity = 0.58
                        } else {
                            opacity = max(0.45, 0.94 - Double(arc.ring - 1) * 0.14)
                        }

                        let fillColor = isCollected ? M.danger : arc.color
                        ctx.fill(wedge, with: .color(fillColor.opacity(opacity)))
                    }

                    // Center Liquid Glass hub cutout
                    let hubRect = CGRect(x: c.x - innerR + 2, y: c.y - innerR + 2, width: (innerR - 2) * 2, height: (innerR - 2) * 2)
                    ctx.fill(Path(ellipseIn: hubRect), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.92)))
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let pt):
                        hoveredArcID = hitTestArc(point: pt, center: center, innerR: innerR, ringStep: ringStep)?.id
                    case .ended:
                        hoveredArcID = nil
                    }
                }
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        let pt = value.location
                        let dist = hypot(pt.x - center.x, pt.y - center.y)
                        if dist <= innerR {
                            if canGoUp { onGoUp() }
                            return
                        }
                        if let hit = hitTestArc(point: pt, center: center, innerR: innerR, ringStep: ringStep) {
                            if hit.isOtherBucket { return }
                            if hit.node.isDirectory && !hit.node.children.isEmpty {
                                onDrillDown(hit.node)
                            } else {
                                onToggleCollect(hit.node)
                            }
                        }
                    }
                )

                // Center readout hub
                VStack(spacing: 3) {
                    if canGoUp && hoveredNode == nil {
                        Glyph("arrow.uturn.backward", 10.5)
                            .foregroundStyle(FlagshipPalette.primary)
                    }
                    Text(Self.formatBytes(activeFocus.sizeBytes))
                        .font(.system(size: 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(activeFocus.name)
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: innerR * 1.55)
                    Text(L10n.tf("cleaner.sunburst.items_count", lang: lang, activeFocus.fileCount))
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(M.quiet)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 280)
    }

    // MARK: - Ranked Children List

    private var rankedChildrenList: some View {
        let total = max(UInt64(1), rootNode.sizeBytes)
        let items = rootNode.children.filter { !$0.path.hasSuffix("/__modiv_other__") }

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("cleaner.sunburst.largest_entries", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer()
                Text(Self.formatBytes(rootNode.sizeBytes))
                    .font(M.Fonts.metric)
                    .foregroundStyle(FlagshipPalette.primary)
            }

            if items.isEmpty {
                FlagshipEmptyState(
                    icon: "folder",
                    title: L10n.t("cleaner.sunburst.no_subentries_title", lang: lang),
                    subtitle: L10n.t("cleaner.sunburst.no_subentries_subtitle", lang: lang)
                )
            } else {
                VStack(spacing: 5) {
                    ForEach(Array(items.prefix(12).enumerated()), id: \.element.id) { idx, child in
                        let frac = Double(child.sizeBytes) / Double(total)
                        let color = FlagshipPalette.series(idx)
                        let isProtected = DiskMapScanner.isProtectedPath(child.path)
                        let isCollected = collectedPaths.contains(child.path)
                        let isHovered = hoveredArcID == child.id

                        HStack(spacing: 9) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(isCollected ? M.danger : color)
                                .frame(width: 4, height: 28)

                            Glyph(child.isDirectory ? "folder.fill" : "doc.fill", 13)
                                .foregroundStyle(isCollected ? M.danger : color)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(child.name)
                                        .font(M.Fonts.body)
                                        .fontWeight(.medium)
                                        .foregroundStyle(M.ink)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if isProtected {
                                        Glyph("lock.shield.fill", 10).foregroundStyle(M.quiet)
                                    }
                                }
                                GeometryReader { barGeo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(M.over)
                                        Capsule()
                                            .fill((isCollected ? M.danger : color).opacity(0.8))
                                            .frame(width: max(4, barGeo.size.width * min(1, frac)))
                                    }
                                }
                                .frame(height: 4)
                            }

                            Spacer(minLength: 4)

                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Self.formatBytes(child.sizeBytes))
                                    .font(M.Fonts.metric)
                                    .foregroundStyle(M.ink)
                                Text(String(format: "%.1f%%", frac * 100.0))
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(M.quiet)
                            }
                            .frame(width: 72, alignment: .trailing)

                            Tool("folder", L10n.t("cleaner.common.reveal_in_finder", lang: lang), side: 24) {
                                onRevealInFinder(child.path)
                            }

                            if !isProtected {
                                Tool(
                                    isCollected ? "minus.circle.fill" : "plus.circle",
                                    isCollected ? L10n.t("cleaner.sunburst.remove_from_basket", lang: lang) : L10n.t("cleaner.sunburst.add_to_basket", lang: lang),
                                    selected: isCollected,
                                    side: 24
                                ) {
                                    onToggleCollect(child)
                                }
                            }

                            if child.isDirectory && !child.children.isEmpty {
                                Tool("chevron.right", L10n.t("cleaner.sunburst.inspect_subfolder", lang: lang), side: 24) {
                                    onDrillDown(child)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(isHovered ? M.selectedRow : M.over, in: M.shape(11))
                        .contentShape(Rectangle())
                        .onHover { over in
                            hoveredArcID = over ? child.id : (hoveredArcID == child.id ? nil : hoveredArcID)
                        }
                        .onTapGesture {
                            if child.isDirectory && !child.children.isEmpty {
                                onDrillDown(child)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sunburst Geometry & Polar Hit-Testing

    private func buildArcs(from root: DiskNode) -> [SunburstArc] {
        guard root.sizeBytes > 0, !root.children.isEmpty else { return [] }
        var result: [SunburstArc] = []
        let startAngle = -Double.pi / 2.0
        appendRing(
            nodes: root.children,
            parentBytes: root.sizeBytes,
            ring: 1,
            rangeStart: startAngle,
            rangeEnd: startAngle + Double.pi * 2.0,
            inheritedColor: nil,
            into: &result
        )
        return result
    }

    private func appendRing(
        nodes: [DiskNode],
        parentBytes: UInt64,
        ring: Int,
        rangeStart: Double,
        rangeEnd: Double,
        inheritedColor: Color?,
        into output: inout [SunburstArc]
    ) {
        guard ring <= 4, parentBytes > 0 else { return }
        let span = rangeEnd - rangeStart
        guard span > 0.03 else { return }

        let minSweep = 0.028 // ~1.6 deg minimum visual wedge
        var cursor = rangeStart
        var otherSweep = 0.0

        for (idx, child) in nodes.enumerated() {
            let frac = Double(child.sizeBytes) / Double(parentBytes)
            let sweep = span * frac
            let isOther = child.path.hasSuffix("/__modiv_other__")

            if sweep < minSweep || isOther {
                otherSweep += sweep
                continue
            }

            let segEnd = min(rangeEnd, cursor + sweep)
            let color = inheritedColor ?? FlagshipPalette.series(idx)
            output.append(SunburstArc(
                id: child.id,
                node: child,
                ring: ring,
                startAngle: cursor,
                endAngle: segEnd,
                color: color,
                isOtherBucket: false
            ))

            if ring < 4 && !child.children.isEmpty && sweep >= 0.07 {
                appendRing(
                    nodes: child.children,
                    parentBytes: child.sizeBytes,
                    ring: ring + 1,
                    rangeStart: cursor,
                    rangeEnd: segEnd,
                    inheritedColor: color,
                    into: &output
                )
            }
            cursor = segEnd
        }

        if otherSweep >= 0.02, cursor < rangeEnd {
            let remainingBytes = UInt64((Double(parentBytes) * (otherSweep / span)).rounded())
            let placeholder = DiskNode(
                name: L10n.t("cleaner.sunburst.other_small_items", lang: lang),
                path: "\(rootNode.path)/__sunburst_other_\(ring)_\(Int(cursor * 100))",
                sizeBytes: remainingBytes,
                isDirectory: false,
                fileCount: 0,
                depth: ring
            )
            output.append(SunburstArc(
                id: placeholder.id,
                node: placeholder,
                ring: ring,
                startAngle: cursor,
                endAngle: min(rangeEnd, cursor + otherSweep),
                color: inheritedColor?.opacity(0.45) ?? M.quiet,
                isOtherBucket: true
            ))
        }
    }

    private func hitTestArc(
        point: CGPoint,
        center: CGPoint,
        innerR: CGFloat,
        ringStep: CGFloat
    ) -> SunburstArc? {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let dist = hypot(dx, dy)
        guard dist > Double(innerR), ringStep > 1 else { return nil }

        let ring = Int(floor((dist - Double(innerR)) / Double(ringStep))) + 1
        guard (1...4).contains(ring) else { return nil }

        var angle = atan2(dy, dx)
        let top = -Double.pi / 2.0
        while angle < top { angle += Double.pi * 2.0 }
        while angle >= top + Double.pi * 2.0 { angle -= Double.pi * 2.0 }

        return arcs.first { arc in
            arc.ring == ring && angle >= arc.startAngle && angle <= arc.endAngle
        }
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let d = Double(bytes)
        if d >= 1_073_741_824 { return String(format: "%.2f GB", d / 1_073_741_824) }
        if d >= 1_048_576 { return String(format: "%.1f MB", d / 1_048_576) }
        if d >= 1024 { return String(format: "%.0f KB", d / 1024) }
        return "\(bytes) B"
    }
}
