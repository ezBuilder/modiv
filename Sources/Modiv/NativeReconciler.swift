import AppKit
import ModivCore
import SwiftUI

/// Zero-WebView 선언적 UI 네이티브 렌더러.
/// Wasm 플러그인이 방출한 JSON UITree를 100% 네이티브 SwiftUI 뷰로 매핑한다.
struct NativeReconcilerView: View {
    let tree: UITree
    @Binding var selectedItemID: String?
    var compact: Bool = false
    var onAction: (_ actionID: String, _ payload: [String: JSONValue]) -> Void

    @Environment(\.appLanguage) private var lang
    @State private var inputDrafts: [String: String] = [:]
    @State private var sliderDrafts: [String: Double] = [:]
    @State private var hoveredRowID: String?
    @State private var copiedRowID: String?
    @State private var isDropTargeted: Bool = false

    var body: some View {
        renderNode(tree.root)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onKeyPress(.upArrow) {
                moveSelection(delta: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(delta: 1)
                return .handled
            }
            .onKeyPress(.return) {
                triggerSelectedCopy(purePaste: false)
                return .handled
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "pP")) { press in
                guard press.modifiers.contains(.command) else { return .ignored }
                triggerSelectedPin()
                return .handled
            }
    }

    private var listItemNodes: [UINode] {
        collectListItems(from: tree.root)
    }

    private func collectListItems(from node: UINode) -> [UINode] {
        var found: [UINode] = []
        if node.type == .list || node.type == .commandList {
            if let items = node.items { found.append(contentsOf: items) }
        }
        if let children = node.children {
            for child in children {
                found.append(contentsOf: collectListItems(from: child))
            }
        }
        return found
    }

    private func moveSelection(delta: Int) {
        let items = listItemNodes
        guard !items.isEmpty else { return }
        if let current = selectedItemID, let idx = items.firstIndex(where: { $0.id == current }) {
            let next = max(0, min(items.count - 1, idx + delta))
            selectedItemID = items[next].id
        } else {
            selectedItemID = items.first?.id
        }
    }

    private func triggerSelectedCopy(purePaste: Bool) {
        let items = listItemNodes
        let target = items.first(where: { $0.id == selectedItemID }) ?? items.first
        guard let target else { return }
        if let btn = findButton(in: target, actionID: "copy_item") {
            var payload = btn.payload ?? [:]
            if purePaste { payload["pure_paste"] = .bool(true) }
            onAction("copy_item", payload)
        }
    }

    private func triggerSelectedPin() {
        let items = listItemNodes
        let target = items.first(where: { $0.id == selectedItemID }) ?? items.first
        guard let target else { return }
        if let btn = findButton(in: target, actionID: "toggle_pin") {
            onAction("toggle_pin", btn.payload ?? [:])
        }
    }

    private func findButton(in node: UINode, actionID: String) -> UINode? {
        if node.type == .button && node.actionId == actionID { return node }
        for child in node.children ?? [] {
            if let found = findButton(in: child, actionID: actionID) { return found }
        }
        return nil
    }

    private func renderNode(_ node: UINode) -> AnyView {
        switch node.type {
        case .stack, .section:
            return AnyView(renderStack(node))
        case .scroll:
            return AnyView(
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: CGFloat(node.spacing ?? 8)) {
                        ForEach(node.children ?? []) { child in
                            renderNode(child)
                        }
                    }
                }
            )
        case .text, .markdownDetail:
            return AnyView(renderText(node))
        case .badge, .menuBarPill:
            return AnyView(renderBadge(node))
        case .button:
            return AnyView(renderButton(node))
        case .toggle, .toggleSwitch:
            return AnyView(renderToggle(node))
        case .input:
            return AnyView(renderInput(node))
        case .list, .commandList:
            return AnyView(renderList(node))
        case .swatch:
            return AnyView(renderSwatch(node))
        case .metricGrid:
            return AnyView(renderMetricGrid(node))
        case .metricCard:
            return AnyView(renderMetricCard(node))
        case .actionGrid:
            return AnyView(renderActionGrid(node))
        case .progressBar:
            return AnyView(renderProgressBar(node))
        case .gaugeRing:
            return AnyView(ModivGaugeRingView(node: node, compact: compact))
        case .sparkline:
            return AnyView(ModivSparklineView(node: node, compact: compact))
        case .splitBar:
            return AnyView(ModivSplitBarView(node: node, compact: compact))
        case .segmented:
            return AnyView(ModivPluginSegmentedView(node: node, onAction: onAction))
        case .kvGrid:
            return AnyView(ModivKVGridView(node: node, compact: compact, onAction: onAction))
        case .colorStrip:
            return AnyView(ModivColorStripView(node: node, compact: compact, onAction: onAction))
        case .gradientBox:
            return AnyView(ModivGradientBoxView(node: node, compact: compact))
        case .shadowBox:
            return AnyView(ModivShadowBoxView(node: node, compact: compact))
        case .symbolGrid:
            return AnyView(ModivSymbolGridView(node: node, compact: compact, onAction: onAction))
        case .divider:
            // 보더리스 원칙: 1px 선 대신 8pt 투명 여백으로 구분
            return AnyView(
                Spacer()
                    .frame(
                        width: node.orientation == "vertical" ? 8 : nil,
                        height: node.orientation == "vertical" ? 1 : 8
                    )
                    .accessibilityHidden(true)
            )
        case .smoothSlider:
            return AnyView(renderSlider(node))
        case .dropShelfZone:
            return AnyView(renderDropShelf(node))
        case .thumbnailGrid, .preferenceForm, .notchCard:
            return AnyView(
                VStack(alignment: .leading, spacing: 8) {
                    if let label = node.label {
                        Text(label).font(M.Fonts.title)
                    }
                    ForEach(node.children ?? []) { child in
                        renderNode(child)
                    }
                }
                .padding(12)
                .background(M.card, in: M.shape(14))
            )
        }
    }

    @ViewBuilder private func renderStack(_ node: UINode) -> some View {
        let spacing = CGFloat(node.spacing ?? (compact ? 6 : 8))
        let children = node.children ?? []
        if node.axis == "horizontal" {
            let hasInput = children.contains { $0.type == .input }
            let visibleChildren = (compact && hasInput)
                ? children.filter { $0.actionId != "toggle_pure_paste" }
                : children
            let isPureActionBar = visibleChildren.count >= 3
                && visibleChildren.allSatisfy {
                    $0.type == .button || $0.type == .badge || $0.type == .toggle || $0.type == .toggleSwitch
                }
            let isTitleWithTrailingButton = visibleChildren.count == 2
                && visibleChildren[0].type == .text
                && visibleChildren[1].type == .button
            if isPureActionBar {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: verticalAlignment(node.alignment), spacing: spacing) {
                        ForEach(visibleChildren) { child in
                            renderNode(child)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: verticalAlignment(node.alignment), spacing: spacing) {
                            ForEach(visibleChildren) { child in
                                renderNode(child)
                            }
                        }
                    }
                }
            } else if isTitleWithTrailingButton {
                HStack(alignment: .center, spacing: spacing) {
                    renderNode(visibleChildren[0])
                    Spacer(minLength: 8)
                    renderNode(visibleChildren[1])
                }
            } else {
                HStack(alignment: verticalAlignment(node.alignment), spacing: spacing) {
                    ForEach(visibleChildren) { child in
                        renderNode(child)
                    }
                }
            }
        } else {
            VStack(alignment: horizontalAlignment(node.alignment), spacing: spacing) {
                ForEach(children) { child in
                    renderNode(child)
                }
            }
        }
    }

    private func renderText(_ node: UINode) -> some View {
        let content = node.content ?? node.label ?? ""
        switch node.style {
        case "hero":
            return AnyView(
                Text(content)
                    .font(.system(size: compact ? 28 : 36, weight: .bold, design: .rounded).monospacedDigit())
                    .tracking(-0.5)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, compact ? 14 : 20)
                    .elevatedCard(16)
            )
        case "mono":
            return AnyView(
                Text(content)
                    .font(M.Fonts.mono(12))
                    .foregroundStyle(M.ink)
                    .lineLimit(node.lineLimit)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(M.card, in: M.shape(10))
            )
        case "title":
            return AnyView(
                Text(content)
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                    .lineLimit(node.lineLimit)
            )
        case "caption":
            return AnyView(
                Text(content)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(node.lineLimit)
            )
        default:
            return AnyView(
                Text(content)
                    .font(compact ? M.Fonts.label : M.Fonts.body)
                    .foregroundStyle(M.ink)
                    .lineLimit(node.lineLimit ?? 1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            )
        }
    }

    private func renderBadge(_ node: UINode) -> some View {
        let label = node.label ?? node.content ?? ""
        let tone: StatusPill.Tone
        switch node.tone {
        case "accent": tone = .accent
        case "success": tone = .ok
        case "warning": tone = .warn
        case "danger": tone = .danger
        default: tone = .neutral
        }
        return StatusPill(label: label, icon: node.icon, tone: tone)
    }

    private func renderButton(_ node: UINode) -> some View {
        let label = node.label ?? ""
        let icon = node.icon ?? ""
        let kind: TapStyle.Kind
        switch node.variant {
        case "primary": kind = .primary
        case "secondary": kind = .soft
        case "danger": kind = .destructive
        default: kind = .plain
        }
        let actionID = node.actionId ?? ""
        let payload = node.payload ?? [:]
        if label.isEmpty || (compact && !icon.isEmpty && (actionID == "toggle_pin" || actionID == "delete_item" || actionID == "copy_item")) {
            return AnyView(
                Tool(icon.isEmpty ? "circle" : icon, label.isEmpty ? actionID : label, side: compact ? 26 : 28) {
                    onAction(actionID, payload)
                }
            )
        }
        return AnyView(
            Action(icon, label, kind: kind) {
                onAction(actionID, payload)
            }
        )
    }

    private func renderToggle(_ node: UINode) -> some View {
        let checked = node.checked ?? false
        let actionID = node.actionId ?? ""
        let payload = node.payload ?? [:]
        // 검색 바 옆 인라인 토글(예: 순수 복사)은 컴팩트 알약, 독립 토글은 macOS 제어 센터형 전체 폭 스위치 행
        if actionID == "toggle_pure_paste" {
            return AnyView(
                Button {
                    onAction(actionID, payload)
                } label: {
                    HStack(spacing: 6) {
                        Glyph(checked ? "checkmark.circle.fill" : "circle", 13)
                            .foregroundStyle(checked ? M.ok : M.sub)
                        Text(node.label ?? "")
                            .font(M.Fonts.label)
                            .foregroundStyle(M.ink)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(checked ? M.ok.opacity(0.13) : M.cell, in: Capsule())
                }
                .buttonStyle(.plain)
            )
        }
        return AnyView(
            Button {
                onAction(actionID, payload)
            } label: {
                HStack(spacing: 12) {
                    Text(node.label ?? "")
                        .font(compact ? M.Fonts.label : M.Fonts.body)
                        .fontWeight(.medium)
                        .foregroundStyle(M.ink)
                    Spacer()
                    ModivSwitch(isOn: checked)
                }
                .padding(.horizontal, 14)
                .frame(height: compact ? 40 : 46)
                .frame(maxWidth: .infinity, alignment: .leading)
                .elevatedCard(14)
            }
            .buttonStyle(.plain)
        )
    }

    private func renderInput(_ node: UINode) -> some View {
        let serverValue = node.value ?? ""
        let binding = Binding<String>(
            get: { inputDrafts[node.id] ?? serverValue },
            set: { newValue in
                inputDrafts[node.id] = newValue
                if let actionID = node.actionId {
                    var payload = node.payload ?? [:]
                    payload["query"] = .string(newValue)
                    payload["value"] = .string(newValue)
                    onAction(actionID, payload)
                }
            }
        )
        return Field(hint: node.placeholder ?? L10n.t("common.search", lang: lang), value: binding, icon: node.icon ?? "magnifyingglass")
            .onChange(of: serverValue) { _, updated in
                if updated.isEmpty && !(inputDrafts[node.id] ?? "").isEmpty {
                    inputDrafts[node.id] = ""
                }
            }
    }

    private func renderList(_ node: UINode) -> some View {
        let items = node.items ?? []
        if items.isEmpty {
            return AnyView(
                VStack(spacing: 8) {
                    Glyph("doc.on.clipboard", 22).foregroundStyle(M.quiet)
                    Text(node.emptyText ?? L10n.t("shell.module.empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(M.cell, in: M.shape(14))
            )
        }
        return AnyView(
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: compact ? 6 : 8) {
                    ForEach(items) { item in
                        let isSelected = selectedItemID == item.id
                        let isHovered = hoveredRowID == item.id
                        let isCopied = copiedRowID == item.id
                        HStack(spacing: 8) {
                            renderNode(item)
                            if isCopied {
                                StatusPill(label: L10n.t("common.copied", lang: lang), icon: "checkmark", tone: .ok)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .padding(.horizontal, compact ? 10 : 12)
                        .padding(.vertical, compact ? 8 : 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isCopied ? M.ok.opacity(0.14) : (isSelected ? M.wash : (isHovered ? M.over : M.cell)),
                            in: M.shape(12)
                        )
                        .animation(.easeOut(duration: 0.14), value: isHovered)
                        .animation(.spring(response: 0.24, dampingFraction: 0.8), value: isCopied)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            hoveredRowID = inside ? item.id : (hoveredRowID == item.id ? nil : hoveredRowID)
                        }
                        .onTapGesture {
                            selectedItemID = item.id
                            if let copyBtn = findButton(in: item, actionID: "copy_item") {
                                onAction("copy_item", copyBtn.payload ?? [:])
                                copiedRowID = item.id
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.1))
                                    if copiedRowID == item.id { copiedRowID = nil }
                                }
                            }
                        }
                    }
                }
            }
        )
    }

    private func renderMetricGrid(_ node: UINode) -> some View {
        let children = node.children ?? []
        let maxCols = compact ? min(max(1, children.count), 2) : min(max(1, children.count), 4)
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: maxCols)
        return LazyVGrid(columns: cols, spacing: 12) {
            ForEach(children) { child in
                renderNode(child)
            }
        }
    }

    private func renderMetricCard(_ node: UINode) -> some View {
        let tint = toneColor(node.tone)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if let icon = node.icon, !icon.isEmpty {
                    Glyph(icon, 13)
                        .foregroundStyle(tint)
                        .frame(width: 24, height: 24)
                        .background(tint.opacity(0.14), in: M.shape(7))
                }
                Text(node.label ?? "")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            Text(node.value ?? "-")
                .font((compact ? M.Fonts.heading : M.Fonts.hero).monospacedDigit())
                .foregroundStyle(M.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let sub = node.content, !sub.isEmpty {
                Text(sub)
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                    .lineLimit(1)
            }
            if let pct = node.numericValue {
                let ratio = min(1.0, max(0.03, pct / 100.0))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(M.over)
                        Capsule()
                            .fill(tint)
                            .frame(width: max(6, geo.size.width * ratio))
                    }
                }
                .frame(height: 5)
            }
            Spacer(minLength: 0)
        }
        .padding(compact ? 11 : 14)
        .frame(maxWidth: .infinity, minHeight: compact ? 86 : 108, maxHeight: .infinity, alignment: .topLeading)
        .elevatedCard(14)
    }

    private func renderActionGrid(_ node: UINode) -> some View {
        let children = node.children ?? []
        let maxCols = compact ? min(max(1, children.count), 2) : min(max(1, children.count), 4)
        let cols = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: maxCols)
        return LazyVGrid(columns: cols, spacing: 10) {
            ForEach(children) { child in
                let active = child.variant == "primary"
                let actionID = child.actionId ?? ""
                let payload = child.payload ?? [:]
                Button {
                    onAction(actionID, payload)
                } label: {
                    VStack(spacing: 6) {
                        if let icon = child.icon, !icon.isEmpty {
                            Glyph(icon, 17)
                                .foregroundStyle(active ? M.accent : M.ink)
                        }
                        Text(child.label ?? "")
                            .font(M.Fonts.label)
                            .fontWeight(active ? .semibold : .medium)
                            .foregroundStyle(active ? M.accent : M.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(active ? M.wash : M.card, in: M.shape(14))
                    .shadow(color: Color.black.opacity(0.045), radius: 5, y: 2)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func renderProgressBar(_ node: UINode) -> some View {
        let tint = toneColor(node.tone)
        let pct = min(100.0, max(0.0, node.numericValue ?? 0))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(node.label ?? "")
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
                Spacer()
                Text(node.value ?? "\(Int(pct.rounded()))%")
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.sub)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(M.over)
                    Capsule()
                        .fill(tint)
                        .frame(width: max(6, geo.size.width * (pct / 100.0)))
                }
            }
            .frame(height: 6)
        }
        .padding(12)
        .elevatedCard(12)
    }

    private func toneColor(_ raw: String?) -> Color {
        switch raw {
        case "success": return M.ok
        case "warning": return M.warn
        case "danger": return M.danger
        case "neutral": return M.sub
        default: return M.accent
        }
    }

    private func renderSwatch(_ node: UINode) -> some View {
        let hex = node.hex ?? node.colorHex ?? "#2563EB"
        let swatchColor = M.hexColor(hex) ?? M.accent
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(swatchColor)
            .frame(width: 18, height: 18)
            .shadow(color: swatchColor.opacity(0.32), radius: 3, y: 1)
            .accessibilityLabel(L10n.tf("shell.module.color_fmt", lang: lang, hex))
    }

    private func renderSlider(_ node: UINode) -> some View {
        let serverVal = node.numericValue ?? 50
        let currentVal = sliderDrafts[node.id] ?? serverVal
        let minV = node.minValue ?? 0
        let maxV = node.maxValue ?? 100
        let actionID = node.actionId ?? "set_slider"
        let binding = Binding<Double>(
            get: { sliderDrafts[node.id] ?? serverVal },
            set: { next in
                sliderDrafts[node.id] = next
                var payload = node.payload ?? [:]
                payload["value"] = .double(next)
                onAction(actionID, payload)
            }
        )
        let lowerLabel = (node.label ?? "").lowercased()
        let unitSuffix: String = {
            if lowerLabel.contains("각도") || lowerLabel.contains("angle") { return "°" }
            if lowerLabel.contains("밝기") || lowerLabel.contains("볼륨") || lowerLabel.contains("음량")
                || lowerLabel.contains("투명도") || lowerLabel.contains("bright")
                || lowerLabel.contains("vol") || lowerLabel.contains("opacity") {
                return "%"
            }
            return ""
        }()
        return HStack(spacing: 12) {
            if let label = node.label {
                Text(label).font(M.Fonts.label).foregroundStyle(M.ink)
            }
            Slider(value: binding, in: minV...maxV)
                .tint(M.accent)
            Text("\(Int(currentVal.rounded()))\(unitSuffix)")
                .font(M.Fonts.metric)
                .foregroundStyle(M.accent)
                .frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(M.card, in: M.shape(14))
    }

    private func renderDropShelf(_ node: UINode) -> some View {
        VStack(spacing: 8) {
            Glyph(isDropTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down", 24)
                .foregroundStyle(M.accent)
            Text(node.label ?? L10n.t("shell.module.drop_files", lang: lang))
                .font(M.Fonts.label)
                .foregroundStyle(isDropTargeted ? M.accent : M.sub)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(isDropTargeted ? M.wash : M.card, in: M.shape(16))
        .scaleEffect(isDropTargeted ? 1.015 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        var payload = node.payload ?? [:]
                        payload["path"] = .string(url.path)
                        onAction(node.actionId ?? "drop_file", payload)
                    }
                }
            }
            return true
        }
    }

    private func horizontalAlignment(_ raw: String?) -> HorizontalAlignment {
        switch raw {
        case "center": return .center
        case "trailing": return .trailing
        default: return .leading
        }
    }

    private func verticalAlignment(_ raw: String?) -> VerticalAlignment {
        switch raw {
        case "top": return .top
        case "bottom": return .bottom
        default: return .center
        }
    }
}
