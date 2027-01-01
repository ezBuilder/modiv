import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Stage 2B Flagship #1 Studio Module (`modiv.clipboard`).
@MainActor
public struct ClipboardFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.clipboardID

    public init() {}

    public func makeHubStudioView(
        host: PluginHost,
        appState: ModivAppState,
        availableWidth: CGFloat
    ) -> AnyView {
        AnyView(
            ClipboardHubStudioView(
                store: ClipboardStudioStore.shared,
                host: host,
                appState: appState,
                availableWidth: availableWidth
            )
        )
    }

    public func makePopoverCompactView(
        host: PluginHost,
        appState: ModivAppState
    ) -> AnyView {
        AnyView(
            ClipboardPopoverCompactView(
                store: ClipboardStudioStore.shared,
                host: host,
                appState: appState
            )
        )
    }

    public func liveMenuBarSummary() -> String {
        let count = ClipboardStudioStore.shared.cachedTotalCount
        if ClipboardProBroker.shared.purePasteDefault {
            return "Clip \(count) · Pure"
        }
        return "Clip \(count)"
    }

    public func estimatedMemoryBytes() -> UInt64 {
        ClipboardProBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        ClipboardStudioStore.shared.activate(host: host)
    }

    public func suspend() {
        ClipboardStudioStore.shared.suspend()
    }

    public func teardown() {
        ClipboardStudioStore.shared.teardown()
    }
}

// MARK: - Observable Store

@MainActor
final class ClipboardStudioStore: ObservableObject {
    static let shared = ClipboardStudioStore()

    @Published var entries: [ClipboardEntry] = []
    @Published var pinboards: [ClipboardPinboard] = []
    @Published var query: String = ""
    @Published var selectedKind: ClipboardItemKind? = nil
    @Published var selectedPinboardID: String = ClipboardPinboard.allBoardID
    @Published var selectedEntryID: String? = nil
    @Published var isGridMode: Bool = true
    @Published var purePaste: Bool = true
    @Published var stripUTM: Bool = true
    @Published var lastSearchMs: Double = 0.0
    @Published var cachedTotalCount: Int = 0
    @Published var isRunningOCR: Bool = false
    @Published var blockedCount: Int = 0
    @Published var accessibilityGranted: Bool = false
    @Published var pasteStack = PasteStackQueue()

    private weak var boundHost: PluginHost?
    private var isActive: Bool = false

    private init() {}

    func activate(host: PluginHost) {
        boundHost = host
        if let dirs = try? host.vault.ensurePluginVault(pluginID: FlagshipCatalog.clipboardID) {
            ClipboardProBroker.shared.configureVault(dataDirectory: dirs.data, cacheDirectory: dirs.cache)
        }
        loadPreferences(from: host)
        ClipboardProBroker.shared.setChangeHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }
        ClipboardProBroker.shared.startMonitoring(captureInitial: true)
        isActive = true
        refreshPermissions()
        reload()
    }

    func suspend() {
        isActive = false
        ClipboardProBroker.shared.stopMonitoring()
    }

    func teardown() {
        isActive = false
        ClipboardProBroker.shared.teardown()
        entries = []
        pinboards = []
        selectedEntryID = nil
        cachedTotalCount = 0
        pasteStack.clear()
        boundHost = nil
    }

    func ensureActivated(host: PluginHost) {
        if !isActive || boundHost !== host {
            activate(host: host)
        }
    }

    func refreshPermissions() {
        accessibilityGranted = PermissionCenter.shared.isGranted(.accessibility)
    }

    func reload() {
        let res = ClipboardProBroker.shared.search(
            query: query,
            kind: selectedKind,
            pinboardID: selectedPinboardID,
            limit: 180
        )
        entries = res.entries
        lastSearchMs = res.elapsedMs
        cachedTotalCount = res.totalCount
        pinboards = ClipboardProBroker.shared.listPinboards()
        blockedCount = ClipboardProBroker.shared.blockedCaptureCount

        if let sel = selectedEntryID, !entries.contains(where: { $0.id == sel }) {
            selectedEntryID = entries.first?.id
        } else if selectedEntryID == nil {
            selectedEntryID = entries.first?.id
        }
    }

    func togglePurePaste() {
        purePaste.toggle()
        ClipboardProBroker.shared.purePasteDefault = purePaste
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "pure_paste", value: purePaste ? "true" : "false")
    }

    func toggleStripUTM() {
        stripUTM.toggle()
        ClipboardProBroker.shared.autoStripTrackingParams = stripUTM
        try? boundHost?.vault.setKV(pluginID: FlagshipCatalog.clipboardID, key: "strip_utm", value: stripUTM ? "true" : "false")
    }

    func captureNow() {
        _ = ClipboardProBroker.shared.captureCurrentPasteboard()
        reload()
    }

    func selectedEntry() -> ClipboardEntry? {
        entries.first { $0.id == selectedEntryID } ?? entries.first
    }

    func moveSelection(delta: Int) {
        selectedEntryID = ClipboardKeyboardNavigator.nextSelectedID(
            currentID: selectedEntryID,
            entryIDs: entries.map(\.id),
            delta: delta
        )
    }

    func handleKeyboardAction(_ action: ClipboardKeyboardAction, appState: ModivAppState) {
        switch action {
        case .moveUp:
            moveSelection(delta: -1)
        case .moveDown:
            moveSelection(delta: 1)
        case .pasteSelected:
            if let entry = selectedEntry() {
                paste(entry: entry, plain: purePaste, appState: appState)
            }
        case .togglePinSelected:
            if let entry = selectedEntry() {
                ClipboardProBroker.shared.togglePin(entryID: entry.id)
                reload()
            }
        case .toggleStackSelected:
            if let entry = selectedEntry() {
                toggleStack(entry: entry, appState: appState)
            }
        case .pasteNextFromStack:
            pasteNextFromStack(appState: appState)
        case .deleteSelected:
            if let entry = selectedEntry() {
                let nextID = ClipboardKeyboardNavigator.nextSelectedIDAfterDelete(
                    deletedID: entry.id,
                    entryIDs: entries.map(\.id)
                )
                ClipboardProBroker.shared.deleteEntry(id: entry.id)
                pasteStack.remove(entry.id)
                selectedEntryID = nextID
                reload()
            }
        case .passthrough:
            break
        }
    }

    func stackPosition(for entryID: String) -> Int? {
        pasteStack.position(of: entryID)
    }

    func nextStackEntry() -> ClipboardEntry? {
        guard let nextID = pasteStack.nextID else { return nil }
        return entries.first { $0.id == nextID } ?? ClipboardProBroker.shared.entry(byID: nextID)
    }

    func toggleStack(entry: ClipboardEntry, appState: ModivAppState) {
        let lang = appState.lang
        if pasteStack.position(of: entry.id) == nil,
           ClipboardProBroker.isBlockedSourceApp(bundleID: entry.sourceAppBundleID) {
            appState.showToast(L10n.t("clipboard.stack_blocked_sensitive", lang: lang))
            return
        }
        pasteStack.toggle(entry.id)
    }

    func enqueueStackEntries(_ candidates: [ClipboardEntry], appState: ModivAppState) {
        let allowed = candidates
            .filter { !ClipboardProBroker.isBlockedSourceApp(bundleID: $0.sourceAppBundleID) }
            .map(\.id)
        let added = pasteStack.enqueueMany(allowed)
        if added > 0 {
            appState.showToast(L10n.tf("clipboard.stack_added_count", lang: appState.lang, added))
        } else if !candidates.isEmpty && allowed.isEmpty {
            appState.showToast(L10n.t("clipboard.stack_blocked_sensitive", lang: appState.lang))
        }
    }

    func pasteNextFromStack(appState: ModivAppState) {
        let lang = appState.lang
        guard let headID = pasteStack.nextID else {
            appState.showToast(L10n.t("clipboard.stack_empty", lang: lang))
            return
        }
        guard let entry = entries.first(where: { $0.id == headID })
                ?? ClipboardProBroker.shared.entry(byID: headID) else {
            pasteStack.remove(headID)
            appState.showToast(L10n.t("clipboard.stack_empty", lang: lang))
            return
        }
        guard !ClipboardProBroker.isBlockedSourceApp(bundleID: entry.sourceAppBundleID) else {
            pasteStack.remove(headID)
            appState.showToast(L10n.t("clipboard.stack_blocked_sensitive", lang: lang))
            return
        }

        let plain = purePaste
        Task { @MainActor [weak self] in
            let outcome = await ClipboardProBroker.shared.pasteEntry(entry, asPlainText: plain)
            guard let self else { return }
            if PasteStackQueue.shouldAdvance(for: outcome) {
                self.pasteStack.remove(headID)
            }
            self.showPasteResult(outcome, plain: plain, appState: appState)
        }
    }

    func clearPasteStack(appState: ModivAppState) {
        guard !pasteStack.isEmpty else { return }
        pasteStack.clear()
        appState.showToast(L10n.t("clipboard.stack_cleared", lang: appState.lang))
    }

    func paste(entry: ClipboardEntry, plain: Bool, appState: ModivAppState) {
        Task { @MainActor in
            let outcome = await ClipboardProBroker.shared.pasteEntry(entry, asPlainText: plain)
            showPasteResult(outcome, plain: plain, appState: appState)
        }
    }

    private func showPasteResult(_ outcome: ClipboardPasteOutcome, plain: Bool, appState: ModivAppState) {
        let lang = appState.lang
        switch outcome {
        case .pastedViaCGEvent:
            appState.showToast(L10n.t(plain ? "clipboard.pure_paste_sent" : "clipboard.pasted_immediately", lang: lang))
        case .copiedFallbackNoAccessibility:
            appState.showToast(L10n.t(plain ? "clipboard.copied_plain" : "clipboard.copied_clipboard", lang: lang))
        case .copiedSelfWindowBlocked:
            appState.showToast(L10n.t("clipboard.copied_self_blocked", lang: lang))
        case .copiedTargetNotActivated:
            appState.showToast(L10n.t("clipboard.copied_target_timeout", lang: lang))
        case .failed:
            appState.showToast(L10n.t("clipboard.copy_failed", lang: lang))
        }
    }

    func runOCR(for entry: ClipboardEntry, appState: ModivAppState) {
        guard !isRunningOCR else { return }
        isRunningOCR = true
        Task { @MainActor [weak self] in
            let text = await ClipboardProBroker.shared.performOCR(entryID: entry.id)
            guard let self else { return }
            self.isRunningOCR = false
            self.reload()
            let lang = appState.lang
            if let text, !text.isEmpty {
                appState.showToast(L10n.tf("clipboard.ocr_extracted", lang: lang, text.count))
            } else {
                appState.showToast(L10n.t("clipboard.ocr_none", lang: lang))
            }
        }
    }

    func createPinboard(name: String) {
        let nextTint = pinboards.count % FlagshipPalette.all.count
        _ = ClipboardProBroker.shared.createPinboard(name: name, tintIndex: nextTint)
        reload()
    }

    func deletePinboard(id: String) {
        if selectedPinboardID == id {
            selectedPinboardID = ClipboardPinboard.allBoardID
        }
        ClipboardProBroker.shared.deletePinboard(id: id)
        reload()
    }

    private func loadPreferences(from host: PluginHost) {
        if let v = try? host.vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "pure_paste") {
            purePaste = (v != "false")
        } else {
            purePaste = host.purePasteEnabled
        }
        if let v = try? host.vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "strip_utm") {
            stripUTM = (v != "false")
        }
        if let d = try? host.vault.getKV(pluginID: FlagshipCatalog.clipboardID, key: "retention_days"),
           let days = Int(d) {
            ClipboardProBroker.shared.retentionDays = max(1, days)
        }
        ClipboardProBroker.shared.purePasteDefault = purePaste
        ClipboardProBroker.shared.autoStripTrackingParams = stripUTM
    }
}

// MARK: - Main Hub Studio View

struct ClipboardHubStudioView: View {
    @ObservedObject var store: ClipboardStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var newPinboardName: String = ""
    @State private var isCreatingPinboard: Bool = false

    private var lang: ResolvedLanguage { appState.lang }
    private var showSideInspector: Bool { availableWidth >= 940 }
    private var showPinboardRail: Bool { availableWidth >= 700 }

    private var selectedEntry: ClipboardEntry? {
        store.entries.first { $0.id == store.selectedEntryID } ?? store.entries.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topToolbar
            typeFilterBar

            if !store.pasteStack.isEmpty {
                pasteStackBar
            }

            if !store.accessibilityGranted {
                FlagshipPermissionBanner(kind: .accessibility, lang: appState.lang) {
                    store.refreshPermissions()
                }
            }

            mainContentArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { store.ensureActivated(host: host) }
        .onChange(of: store.query) { _, _ in store.reload() }
        .onChange(of: store.selectedKind) { _, _ in store.reload() }
        .onChange(of: store.selectedPinboardID) { _, _ in store.reload() }
        .modifier(ClipboardKeyboardMonitorModifier { action in
            store.handleKeyboardAction(action, appState: appState)
        })
    }

    private var topToolbar: some View {
        HStack(spacing: 8) {
            Field(
                hint: L10n.t("clipboard.search_placeholder", lang: lang),
                value: $store.query
            )
            .frame(minWidth: 150, maxWidth: .infinity)

            if availableWidth >= 780 {
                StatusPill(
                    label: String(format: "%.1f ms", store.lastSearchMs),
                    icon: "bolt.fill",
                    tone: .ok
                )
            }

            Button {
                store.toggleStripUTM()
                appState.showToast(
                    L10n.t(store.stripUTM ? "clipboard.utm_enabled" : "clipboard.utm_disabled", lang: lang)
                )
            } label: {
                StatusPill(
                    label: L10n.t("clipboard.strip_utm", lang: lang),
                    icon: "link",
                    tone: store.stripUTM ? .accent : .neutral
                )
            }
            .buttonStyle(.plain)

            if availableWidth >= 860 {
                StatusPill(
                    label: L10n.t(availableWidth >= 1040 ? "clipboard.vaults_blocked" : "clipboard.vault_safe", lang: lang),
                    icon: "lock.shield.fill",
                    tone: .neutral
                )
            }

            Tool(
                store.isGridMode ? "list.bullet" : "square.grid.2x2",
                L10n.t(store.isGridMode ? "clipboard.list_view" : "clipboard.grid_view", lang: lang),
                side: 30
            ) {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.isGridMode.toggle()
                }
            }

            Tool("arrow.clockwise", L10n.t("clipboard.capture_now", lang: lang), side: 30) {
                store.captureNow()
            }

            Action("trash", L10n.t("clipboard.clear_unpinned", lang: lang), kind: .soft) {
                let removed = ClipboardProBroker.shared.clearUnpinnedHistory()
                store.reload()
                let validIDs = Set(ClipboardProBroker.shared.search(limit: 5000).entries.map(\.id))
                store.pasteStack.prune(validIDs: validIDs)
                appState.showToast(L10n.tf("clipboard.cleared_items", lang: lang, removed))
            }
        }
        .padding(12)
        .elevatedCard(16)
    }

    private var typeFilterBar: some View {
        FlowChipLayout(spacing: 6, rowSpacing: 6) {
            filterChip(label: L10n.tf("clipboard.all_count", lang: lang, store.cachedTotalCount), icon: "tray.full", selected: store.selectedKind == nil) {
                store.selectedKind = nil
            }
            ForEach(ClipboardItemKind.allCases) { kind in
                filterChip(label: L10n.t(kind.localizationKey, lang: lang), icon: kind.iconSymbol, selected: store.selectedKind == kind) {
                    store.selectedKind = (store.selectedKind == kind) ? nil : kind
                }
            }
        }
    }

    private func filterChip(label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Glyph(icon, 11)
                Text(label)
                    .font(M.Fonts.label.monospacedDigit())
                    .fontWeight(selected ? .semibold : .medium)
            }
            .foregroundStyle(selected ? M.selectedInk : M.sub)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(selected ? M.selectedRow : M.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var mainContentArea: some View {
        HStack(alignment: .top, spacing: 12) {
            if showPinboardRail {
                pinboardSideRail
                    .frame(width: 176)
            }

            cardsFeed
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showSideInspector, let entry = selectedEntry {
                ClipboardDetailInspectorView(
                    entry: entry,
                    pinboards: store.pinboards,
                    isRunningOCR: store.isRunningOCR,
                    lang: lang,
                    onPaste: { plain in store.paste(entry: entry, plain: plain, appState: appState) },
                    onRunOCR: { store.runOCR(for: entry, appState: appState) },
                    onCopyText: { text in
                        ClipboardProBroker.shared.copyPlainString(text)
                        appState.showToast(L10n.t("clipboard.copied", lang: lang))
                    },
                    onCleanURL: {
                        let cleaned = ClipboardProBroker.cleanTrackingParameters(from: entry.rawText).cleaned
                        ClipboardProBroker.shared.copyPlainString(cleaned)
                        appState.showToast(L10n.t("clipboard.clean_url_copied", lang: lang))
                    },
                    onTogglePin: {
                        ClipboardProBroker.shared.togglePin(entryID: entry.id)
                        store.reload()
                    },
                    onAssignPinboard: { boardID, assigned in
                        ClipboardProBroker.shared.assign(entryID: entry.id, toPinboard: boardID, assigned: assigned)
                        store.reload()
                    },
                    onDelete: {
                        ClipboardProBroker.shared.deleteEntry(id: entry.id)
                        store.pasteStack.remove(entry.id)
                        store.reload()
                    },
                    stackPosition: store.stackPosition(for: entry.id),
                    onToggleStack: { store.toggleStack(entry: entry, appState: appState) }
                )
                .frame(width: 310)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pinboardSideRail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.t("clipboard.pinboards", lang: lang))
                    .font(M.Fonts.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.sub)
                Spacer()
                Tool("plus", L10n.t("clipboard.new_pinboard", lang: lang), side: 22) {
                    isCreatingPinboard.toggle()
                }
            }
            .padding(.horizontal, 6)

            if isCreatingPinboard {
                HStack(spacing: 4) {
                    TextField(L10n.t("clipboard.board_name", lang: lang), text: $newPinboardName)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.label)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(M.over, in: M.shape(8))
                        .onSubmit { commitNewPinboard() }
                    Tool("checkmark", L10n.t("clipboard.add", lang: lang), selected: true, side: 24) {
                        commitNewPinboard()
                    }
                }
            }

            pinboardRow(id: ClipboardPinboard.allBoardID, title: L10n.t("clipboard.all_history", lang: lang), icon: "clock.arrow.circlepath", tint: M.accent, removable: false)
            pinboardRow(id: ClipboardPinboard.pinnedBoardID, title: L10n.t("clipboard.pinned", lang: lang), icon: "pin.fill", tint: FlagshipPalette.amber, removable: false)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(store.pinboards) { board in
                        pinboardRow(
                            id: board.id,
                            title: board.name,
                            icon: "folder.fill",
                            tint: FlagshipPalette.series(board.tintIndex),
                            removable: true
                        )
                    }
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.t("clipboard.privacy_guard", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                Text(L10n.tf("clipboard.blocked_count", lang: lang, store.blockedCount))
                    .font(M.Fonts.metric)
                    .foregroundStyle(M.ink)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(M.over, in: M.shape(10))
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .elevatedCard(16)
    }

    private func pinboardRow(id: String, title: String, icon: String, tint: Color, removable: Bool) -> some View {
        let selected = store.selectedPinboardID == id
        return HStack(spacing: 7) {
            Button {
                store.selectedPinboardID = id
            } label: {
                HStack(spacing: 7) {
                    Glyph(icon, 11.5)
                        .foregroundStyle(selected ? M.selectedInk : tint)
                    Text(title)
                        .font(M.Fonts.label)
                        .fontWeight(selected ? .semibold : .medium)
                        .foregroundStyle(selected ? M.selectedInk : M.ink)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 8)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if removable {
                Tool("xmark", L10n.t("clipboard.delete", lang: lang), side: 20) {
                    store.deletePinboard(id: id)
                }
                .padding(.trailing, 4)
            }
        }
        .background(selected ? M.selectedRow : Color.clear, in: M.shape(9))
    }

    @ViewBuilder
    private var cardsFeed: some View {
        if store.entries.isEmpty {
            FlagshipEmptyState(
                icon: "doc.on.clipboard",
                title: L10n.t("clipboard.empty_title", lang: lang),
                subtitle: L10n.t("clipboard.empty_subtitle", lang: lang),
                actionTitle: L10n.t("clipboard.capture_current", lang: lang),
                actionIcon: "arrow.down.doc"
            ) {
                store.captureNow()
            }
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                if store.isGridMode {
                    let cols = [GridItem(.adaptive(minimum: 220, maximum: 340), spacing: 10)]
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(Array(store.entries.enumerated()), id: \.element.id) { idx, entry in
                            cardView(entry: entry, index: idx)
                        }
                    }
                    .padding(.bottom, 12)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(store.entries.enumerated()), id: \.element.id) { idx, entry in
                            cardView(entry: entry, index: idx)
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func cardView(entry: ClipboardEntry, index: Int) -> some View {
        ClipboardEntryCard(
            entry: entry,
            isSelected: store.selectedEntryID == entry.id,
            isGrid: store.isGridMode,
            shortcutIndex: index < 9 ? index + 1 : nil,
            lang: lang,
            onSelect: { store.selectedEntryID = entry.id },
            onPrimaryPaste: { store.paste(entry: entry, plain: store.purePaste, appState: appState) },
            onPurePaste: { store.paste(entry: entry, plain: true, appState: appState) },
            onTogglePin: {
                ClipboardProBroker.shared.togglePin(entryID: entry.id)
                store.reload()
            },
            onDelete: {
                ClipboardProBroker.shared.deleteEntry(id: entry.id)
                store.pasteStack.remove(entry.id)
                store.reload()
            },
            stackPosition: store.stackPosition(for: entry.id),
            onToggleStack: { store.toggleStack(entry: entry, appState: appState) }
        )
    }

    private var pasteStackBar: some View {
        HStack(spacing: 8) {
            StatusPill(
                label: L10n.tf("clipboard.stack_remaining", lang: lang, store.pasteStack.count),
                icon: "list.number",
                tone: .accent
            )

            if let next = store.nextStackEntry() {
                Text(next.text.replacingOccurrences(of: "\n", with: " "))
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Action("arrow.turn.down.left", L10n.t("clipboard.stack_paste_next", lang: lang), kind: .selected) {
                store.pasteNextFromStack(appState: appState)
            }

            Action("xmark", L10n.t("clipboard.stack_clear", lang: lang), kind: .soft) {
                store.clearPasteStack(appState: appState)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.over, in: M.shape(12))
    }

    private func commitNewPinboard() {
        let name = newPinboardName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.createPinboard(name: name)
        newPinboardName = ""
        isCreatingPinboard = false
    }
}

// MARK: - Popover Keyboard-First Compact View (Maccy Style Cmd+1..9)

struct ClipboardPopoverCompactView: View {
    @ObservedObject var store: ClipboardStudioStore
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Field(hint: L10n.t("clipboard.search_compact", lang: lang), value: $store.query)
                Tool("doc.plaintext", "Pure Paste", selected: store.purePaste, side: 30) {
                    store.togglePurePaste()
                }
            }

            // Compact type pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    compactChip(label: L10n.t("clipboard.all", lang: lang), selected: store.selectedKind == nil) {
                        store.selectedKind = nil
                    }
                    ForEach(ClipboardItemKind.allCases) { kind in
                        compactChip(label: L10n.t(kind.localizationKey, lang: lang), selected: store.selectedKind == kind) {
                            store.selectedKind = (store.selectedKind == kind) ? nil : kind
                        }
                    }
                }
            }

            if !store.pasteStack.isEmpty {
                HStack(spacing: 6) {
                    StatusPill(
                        label: L10n.tf("clipboard.stack_remaining", lang: lang, store.pasteStack.count),
                        icon: "list.number",
                        tone: .accent
                    )
                    Spacer(minLength: 4)
                    Action("arrow.turn.down.left", L10n.t("clipboard.stack_paste_next", lang: lang), kind: .selected) {
                        store.pasteNextFromStack(appState: appState)
                    }
                    Tool("xmark", L10n.t("clipboard.stack_clear", lang: lang), side: 24) {
                        store.clearPasteStack(appState: appState)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(M.over, in: M.shape(10))
            }

            // Keyboard-first Cmd+1..9 list
            if store.entries.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Glyph("doc.on.clipboard", 22).foregroundStyle(M.quiet)
                    Text(L10n.t("clipboard.compact_empty", lang: lang))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(store.entries.prefix(25).enumerated()), id: \.element.id) { idx, entry in
                            compactRow(entry: entry, index: idx)
                        }
                    }
                }
            }

            // Footer
            HStack {
                StatusPill(
                    label: String(format: "FTS5 %.1fms", store.lastSearchMs),
                    tone: .ok
                )
                Spacer()
                Text(L10n.t("clipboard.quick_paste_hint", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.quiet)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(M.cell, in: M.shape(14))
        .onAppear { store.ensureActivated(host: host) }
        .onChange(of: store.query) { _, _ in store.reload() }
        .onChange(of: store.selectedKind) { _, _ in store.reload() }
        .modifier(ClipboardKeyboardMonitorModifier { action in
            store.handleKeyboardAction(action, appState: appState)
        })
    }

    private func compactChip(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(M.Fonts.caption)
                .fontWeight(selected ? .semibold : .medium)
                .foregroundStyle(selected ? M.selectedInk : M.sub)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(selected ? M.selectedRow : M.over, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func compactRow(entry: ClipboardEntry, index: Int) -> some View {
        let button = Button {
            store.paste(entry: entry, plain: store.purePaste, appState: appState)
        } label: {
            HStack(spacing: 8) {
                if entry.kind == .color, let c = entry.colorInfo {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color(red: c.r, green: c.g, blue: c.b))
                        .frame(width: 22, height: 22)
                } else {
                    Glyph(entry.kind.iconSymbol, 11.5)
                        .foregroundStyle(M.accent)
                        .frame(width: 22, height: 22)
                        .background(M.accent.opacity(0.12), in: M.shape(6))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.text.replacingOccurrences(of: "\n", with: " "))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text("\(entry.sourceAppName ?? "macOS") · \(ClipboardEntryCard.relativeTimestamp(entry.updatedAt, lang: lang))")
                        .font(M.Fonts.caption.monospacedDigit())
                        .foregroundStyle(M.quiet)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let pos = store.stackPosition(for: entry.id) {
                    Text("#\(pos)")
                        .font(M.Fonts.mono(9.5).monospacedDigit())
                        .fontWeight(.semibold)
                        .foregroundStyle(M.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(M.accent.opacity(0.13), in: Capsule())
                }
                if entry.isPinned {
                    Glyph("pin.fill", 10).foregroundStyle(M.accent)
                }
                if index < 9 {
                    KeyCap(label: "⌘\(index + 1)")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(store.selectedEntryID == entry.id ? M.selectedRow : M.over, in: M.shape(9))
        }
        .buttonStyle(.plain)

        return Group {
            if index < 9, let keyChar = Character("\(index + 1)") as Character? {
                button.keyboardShortcut(KeyEquivalent(keyChar), modifiers: .command)
            } else {
                button
            }
        }
    }
}

// MARK: - Local Keyboard Monitor (Hub & Popover)

private struct ClipboardKeyboardMonitorModifier: ViewModifier {
    let onAction: (ClipboardKeyboardAction) -> Void
    @State private var monitor: Any?
    @State private var host = ClipboardHostWindowBox()

    func body(content: Content) -> some View {
        content
            .background(ClipboardHostWindowReader(box: host))
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    // The hub and popover can be open together; each handles only its own window.
                    guard let window = host.view?.window, event.window === window else { return event }
                    let firstResponder = window.firstResponder
                    let textView = firstResponder as? NSTextView
                    let isSearchFocused = (textView != nil)
                    let isIMEComposing = (textView?.hasMarkedText() == true)

                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    var modifiers: ClipboardKeyModifiers = []
                    if flags.contains(.command) { modifiers.insert(.command) }
                    if flags.contains(.option) { modifiers.insert(.option) }
                    if flags.contains(.control) { modifiers.insert(.control) }
                    if flags.contains(.shift) { modifiers.insert(.shift) }

                    let key: ClipboardKeyInput.Key
                    switch event.keyCode {
                    case 126: key = .upArrow
                    case 125: key = .downArrow
                    case 36, 76: key = .returnKey
                    case 51, 117: key = .delete
                    // Korean, Japanese and similar layouts report a non-Latin character for the P and Q keys.
                    case 35 where event.charactersIgnoringModifiers?.allSatisfy(\.isASCII) != true: key = .character("p")
                    case 12 where event.charactersIgnoringModifiers?.allSatisfy(\.isASCII) != true: key = .character("q")
                    default:
                        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
                            key = .character(chars)
                        } else {
                            key = .other
                        }
                    }

                    let action = ClipboardKeyboardNavigator.resolveAction(
                        input: ClipboardKeyInput(key: key, modifiers: modifiers),
                        isSearchFieldFocused: isSearchFocused,
                        isIMEComposing: isIMEComposing
                    )
                    guard action != .passthrough else { return event }
                    onAction(action)
                    return nil
                }
            }
            .onDisappear {
                if let existing = monitor {
                    NSEvent.removeMonitor(existing)
                    monitor = nil
                }
            }
    }
}

private final class ClipboardHostWindowBox {
    weak var view: NSView?
}

private struct ClipboardHostWindowReader: NSViewRepresentable {
    let box: ClipboardHostWindowBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}
