import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

// MARK: - SmartCalcFlagshipModule (#16 Soulver 3 + Numi Replacement)

@MainActor
public struct SmartCalcFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.soulverID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(SmartCalcStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(SmartCalcPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        let lang = AppLanguage.system.resolved()
        let engine = SmartMathEngine.shared
        let sheets = engine.currentSheets()
        let active = sheets.first(where: { $0.id == engine.selectedSheetID() }) ?? sheets.first
        if let active {
            let ev = engine.evaluateSheet(content: active.content)
            if let err = ev.summaryError {
                return L10n.tf("soulver.menubar.summary", lang: lang, L10n.t(err.localizationKey, lang: lang))
            }
            let summary = ev.grandTotalFormatted ?? SmartMathEngine.formatNumber(ev.grandTotal)
            return L10n.tf("soulver.menubar.summary", lang: lang, summary)
        }
        return L10n.t("soulver.menubar.idle", lang: lang)
    }

    public func estimatedMemoryBytes() -> UInt64 {
        SmartMathEngine.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        let vault = host.vault
        let pid = Self.pluginID
        let lang = AppLanguage.system.resolved()
        SmartMathEngine.shared.onPersistSheets = { json in
            try? vault.setKV(pluginID: pid, key: "soulver_sheets_json", value: json)
        }
        if let json = try? vault.getKV(pluginID: pid, key: "soulver_sheets_json"), !json.isEmpty {
            if CalcNotePersistenceCodec.losesNotes(from: json) {
                try? vault.setKV(pluginID: pid, key: ResilientPersistenceGuard.backupKVKey(for: "soulver_sheets_json"), value: json)
            }
            SmartMathEngine.shared.importSheetsJSON(
                json,
                defaultFirstTitle: L10n.t("soulver.notes.imported_title", lang: lang)
            )
        }
    }

    public func suspend() {
        SmartMathEngine.shared.flushPersistence()
    }

    public func teardown() {
        SmartMathEngine.shared.flushPersistence()
    }
}

// MARK: - SmartCalcStudioView

struct SmartCalcStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat

    @State private var sheets: [CalcSheet] = SmartMathEngine.shared.currentSheets()
    @State private var selectedID: UUID? = SmartMathEngine.shared.selectedSheetID()
    @State private var searchQuery: String = ""
    @State private var isRenaming: Bool = false
    @State private var renameDraft: String = ""
    @State private var showFXPanel: Bool = false
    @State private var fxCurrencyDraft: String = "KRW"
    @State private var fxRateDraft: String = ""
    @State private var ratesVersion: Int = 0
    @State private var canUndoDelete: Bool = SmartMathEngine.shared.canUndoDelete()
    @State private var lastDeletedTitle: String? = SmartMathEngine.shared.lastDeletedSheetTitle()
    @State private var isScrubbingNumber: Bool = false

    private var lang: ResolvedLanguage { appState.lang }

    private var currentSheet: CalcSheet {
        if let id = selectedID, let hit = sheets.first(where: { $0.id == id }) {
            return hit
        }
        return sheets.first ?? CalcSheet.builtInSamples[0]
    }

    private var searchResults: [CalcSheetSearchResult] {
        CalcNotePersistenceCodec.search(sheets: sheets, query: searchQuery)
    }

    private var useSidebarLayout: Bool {
        availableWidth >= 680
    }

    var body: some View {
        let _ = ratesVersion
        let sheet = currentSheet
        let eval = SmartMathEngine.shared.evaluateSheet(content: sheet.content)

        VStack(alignment: .leading, spacing: 12) {
            if canUndoDelete, let deletedName = lastDeletedTitle {
                undoDeleteBanner(deletedTitle: deletedName)
            }

            if useSidebarLayout {
                HStack(alignment: .top, spacing: 12) {
                    noteSidebar(activeSheet: sheet)
                        .frame(width: 215)
                    mainWorkspace(sheet: sheet, eval: eval)
                        .frame(maxWidth: .infinity)
                }
            } else {
                compactNoteStrip(activeSheet: sheet)
                mainWorkspace(sheet: sheet, eval: eval)
            }
        }
        .onAppear {
            syncFromEngine()
        }
    }

    // MARK: - Undo Delete Banner

    private func undoDeleteBanner(deletedTitle: String) -> some View {
        HStack(spacing: 10) {
            Glyph("arrow.uturn.backward.circle", 14).foregroundStyle(M.warn)
            Text(L10n.tf("soulver.notes.deleted_toast", lang: lang, deletedTitle))
                .font(M.Fonts.label)
                .foregroundStyle(M.ink)
                .lineLimit(1)
            Spacer()
            Action("arrow.uturn.backward", L10n.t("soulver.notes.undo_delete", lang: lang), kind: .soft) {
                if let restored = SmartMathEngine.shared.undoLastDelete() {
                    syncFromEngine()
                    selectedID = restored.id
                    appState.showToast(L10n.tf("soulver.notes.restored_toast", lang: lang, restored.title))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(M.warn.opacity(0.12), in: M.shape(12))
    }

    // MARK: - Multi-Note Sidebar & Compact Strip

    private func noteSidebar(activeSheet: CalcSheet) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(L10n.t("soulver.notes.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Text(L10n.tf("soulver.notes.count", lang: lang, sheets.count))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                Spacer()
                Tool("plus", L10n.t("soulver.notes.new", lang: lang), side: 26) {
                    createNewNote()
                }
            }

            HStack(spacing: 6) {
                Glyph("magnifyingglass", 12).foregroundStyle(M.sub)
                TextField(L10n.t("soulver.notes.search_placeholder", lang: lang), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.label)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Glyph("xmark.circle.fill", 12).foregroundStyle(M.sub)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(M.over, in: M.shape(9))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    if searchResults.isEmpty {
                        Text(L10n.t("soulver.notes.no_results", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity)
                    } else {
                        ForEach(searchResults) { hit in
                            let isActive = hit.sheet.id == activeSheet.id
                            let rowEval = SmartMathEngine.shared.evaluateSheet(content: hit.sheet.content)
                            Button {
                                selectNote(hit.sheet.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(hit.sheet.title)
                                        .font(M.Fonts.label)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(isActive ? .white : M.ink)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if let err = rowEval.summaryError {
                                            Text(L10n.t(err.localizationKey, lang: lang))
                                                .font(M.Fonts.mono(10.5))
                                                .foregroundStyle(isActive ? .white.opacity(0.9) : M.danger)
                                                .lineLimit(1)
                                        } else {
                                            Text(rowEval.grandTotalFormatted ?? SmartMathEngine.formatNumber(rowEval.grandTotal))
                                                .font(M.Fonts.mono(10.5))
                                                .foregroundStyle(isActive ? .white.opacity(0.85) : M.accent)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text(L10n.tf("soulver.summary.lines", lang: lang, rowEval.numericCount))
                                            .font(M.Fonts.caption)
                                            .foregroundStyle(isActive ? .white.opacity(0.75) : M.sub)
                                            .lineLimit(1)
                                    }
                                    if !searchQuery.isEmpty, let preview = hit.matchedLines.first {
                                        Text(preview)
                                            .font(M.Fonts.mono(10))
                                            .foregroundStyle(isActive ? .white.opacity(0.8) : M.sub)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(isActive ? M.primaryFill : M.over.opacity(0.7), in: M.shape(10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(minHeight: 330, maxHeight: 420)
        }
        .padding(12)
        .elevatedCard(16)
    }

    private func compactNoteStrip(activeSheet: CalcSheet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(searchResults) { hit in
                            let active = hit.sheet.id == activeSheet.id
                            Button { selectNote(hit.sheet.id) } label: {
                                Text(hit.sheet.title)
                                    .font(M.Fonts.label)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(active ? .white : M.ink)
                                    .padding(.horizontal, 11)
                                    .frame(height: 28)
                                    .background(active ? M.primaryFill : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Tool("plus", L10n.t("soulver.notes.new", lang: lang), side: 28) {
                    createNewNote()
                }
            }
            HStack(spacing: 6) {
                Glyph("magnifyingglass", 12).foregroundStyle(M.sub)
                TextField(L10n.t("soulver.notes.search_placeholder", lang: lang), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.label)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(M.over, in: M.shape(9))
        }
    }

    // MARK: - Main Workspace

    private func mainWorkspace(sheet: CalcSheet, eval: CalcSheetEvaluation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Note Header Bar: Title / Rename / Delete / FX / Copy Markdown
            FlagshipFitRow {
                if isRenaming {
                    TextField(L10n.t("soulver.notes.rename_placeholder", lang: lang), text: $renameDraft)
                        .textFieldStyle(.plain)
                        .font(M.Fonts.label)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(M.over, in: M.shape(9))
                        .frame(maxWidth: 200)
                        .onSubmit { commitRename(sheetID: sheet.id) }
                    Action("checkmark", L10n.t("soulver.notes.save_name", lang: lang), kind: .primary) {
                        commitRename(sheetID: sheet.id)
                    }
                } else {
                    Text(sheet.title)
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Tool("pencil", L10n.t("soulver.notes.rename", lang: lang), side: 25) {
                        renameDraft = sheet.title
                        isRenaming = true
                    }
                    Tool("trash", L10n.t("soulver.notes.delete", lang: lang), side: 25) {
                        deleteNote(sheet)
                    }
                }

            } trailing: {
                StatusPill(
                    label: L10n.t("soulver.notes.autosaved", lang: lang),
                    icon: "checkmark.circle",
                    tone: .neutral
                )

                Action(
                    "dollarsign.arrow.circlepath",
                    L10n.t("soulver.action.fx_rates", lang: lang),
                    kind: showFXPanel ? .primary : .soft
                ) {
                    showFXPanel.toggle()
                    if showFXPanel {
                        if let cur = SmartMathEngine.shared.currentRates()[fxCurrencyDraft] {
                            fxRateDraft = SmartMathEngine.formatNumber(cur).replacingOccurrences(of: ",", with: "")
                        }
                    }
                }

                Action("doc.on.clipboard", L10n.t("soulver.action.copy_markdown", lang: lang), kind: .soft) {
                    let md = SmartMathEngine.shared.exportMarkdown(sheet: sheet)
                    ClipboardProBroker.shared.copyPlainString(md)
                    appState.showToast(L10n.t("soulver.action.copied_markdown", lang: lang))
                }
            }

            if showFXPanel {
                offlineFXPanel()
            }

            // 2-Column Live Calculation Note
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(L10n.t("soulver.editor.header", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(L10n.t("soulver.scrubber.hint", lang: lang))
                            .font(M.Fonts.caption)
                            .foregroundStyle(isScrubbingNumber ? M.accent : M.sub.opacity(0.75))
                            .lineLimit(1)
                    }
                    SoulverNoteEditor(
                        text: Binding(
                            get: { sheet.content },
                            set: { newVal in
                                let adjusted = SmartMathEngine.shared.updateSheetContent(
                                    id: sheet.id,
                                    newContent: newVal,
                                    adjustLineRefs: true
                                )
                                if let idx = sheets.firstIndex(where: { $0.id == sheet.id }) {
                                    sheets[idx].content = adjusted
                                    sheets[idx].updatedAt = Date()
                                }
                            }
                        ),
                        undoActionName: L10n.t("soulver.scrubber.undo_action", lang: lang),
                        onScrubStateChanged: { scrubbing in
                            isScrubbingNumber = scrubbing
                        }
                    )
                    .frame(minHeight: 300, maxHeight: .infinity)
                    .padding(6)
                    .background(M.over, in: M.shape(12))
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(L10n.t("soulver.results.header", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .trailing, spacing: 0) {
                            ForEach(eval.lines) { line in
                                resultRow(line: line)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .frame(width: 220)
                    .frame(minHeight: 300)
                    .background(M.over, in: M.shape(12))
                }
            }
            .padding(14)
            .elevatedCard(16)

            // Footer: Totals + Offline FX Badge + Quick Insert Chips
            FlagshipFitRow {
                if let err = eval.summaryError {
                    StatusPill(
                        label: L10n.t(err.localizationKey, lang: lang),
                        icon: "exclamationmark.triangle",
                        tone: .danger
                    )
                } else {
                    StatusPill(
                        label: L10n.tf(
                            "soulver.summary.total",
                            lang: lang,
                            eval.grandTotalFormatted ?? SmartMathEngine.formatNumber(eval.grandTotal)
                        ),
                        tone: .accent
                    )
                    StatusPill(
                        label: L10n.tf(
                            "soulver.summary.avg",
                            lang: lang,
                            eval.averageFormatted ?? SmartMathEngine.formatNumber(eval.average)
                        ),
                        tone: .neutral
                    )
                }
                StatusPill(
                    label: SmartMathEngine.shared.hasCustomRates()
                        ? L10n.t("soulver.fx.custom_badge", lang: lang)
                        : L10n.tf("soulver.fx.offline_badge", lang: lang, SmartMathEngine.shared.ratesReferenceDate()),
                    tone: .neutral
                )
            } trailing: {
                ForEach(["subtotal", "32평 to m2", "199 USD to KRW"], id: \.self) { sample in
                    Button {
                        appendSample(sample, to: sheet.id)
                    } label: {
                        Text(sample)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 25)
                            .background(M.over, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func resultRow(line: CalcLineResult) -> some View {
        Button {
            guard line.error == nil, !line.formatted.isEmpty else { return }
            ClipboardProBroker.shared.copyPlainString(line.formatted)
            appState.showToast(L10n.tf("soulver.action.copied_value", lang: lang, line.formatted))
        } label: {
            HStack(spacing: 6) {
                Text("@\(line.lineIndex + 1)")
                    .font(M.Fonts.mono(10))
                    .foregroundStyle(M.sub.opacity(0.65))
                    .frame(width: 28, alignment: .leading)
                Spacer(minLength: 4)
                if let err = line.error {
                    Text(L10n.t(err.localizationKey, lang: lang))
                        .font(M.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.danger)
                        .lineLimit(1)
                } else {
                    Text(line.formatted.isEmpty ? " " : line.formatted)
                        .font(M.Fonts.mono(13))
                        .fontWeight(line.kind.isSummary ? .bold : .semibold)
                        .foregroundStyle(line.kind.isSummary ? M.ink : M.accent)
                        .lineLimit(1)
                }
            }
            .frame(height: 20)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Offline FX Rates Editor

    private func offlineFXPanel() -> some View {
        let rates = SmartMathEngine.shared.currentRates()
        let orderedCodes = rates.keys.sorted()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(L10n.t("soulver.fx.title", lang: lang))
                    .font(M.Fonts.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(M.ink)
                StatusPill(
                    label: SmartMathEngine.shared.hasCustomRates()
                        ? L10n.t("soulver.fx.custom_badge", lang: lang)
                        : L10n.tf("soulver.fx.offline_badge", lang: lang, SmartMathEngine.shared.ratesReferenceDate()),
                    tone: SmartMathEngine.shared.hasCustomRates() ? .accent : .neutral
                )
                Spacer()
                Action("arrow.counterclockwise", L10n.t("soulver.fx.reset", lang: lang), kind: .soft) {
                    SmartMathEngine.shared.resetRatesToDefault()
                    ratesVersion += 1
                    appState.showToast(L10n.t("soulver.fx.reset_toast", lang: lang))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(orderedCodes, id: \.self) { code in
                        if let val = rates[code] {
                            Button {
                                fxCurrencyDraft = code
                                fxRateDraft = SmartMathEngine.formatNumber(val).replacingOccurrences(of: ",", with: "")
                            } label: {
                                Text("\(code) \(SmartMathEngine.formatNumber(val))")
                                    .font(M.Fonts.mono(11))
                                    .foregroundStyle(fxCurrencyDraft == code ? .white : M.ink)
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .background(fxCurrencyDraft == code ? M.primaryFill : M.over, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                TextField(L10n.t("soulver.fx.currency_placeholder", lang: lang), text: $fxCurrencyDraft)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.mono(12))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(9))
                    .frame(width: 120)
                TextField(L10n.t("soulver.fx.rate_placeholder", lang: lang), text: $fxRateDraft)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.mono(12))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(M.over, in: M.shape(9))
                    .frame(width: 110)
                Action("checkmark", L10n.t("soulver.fx.apply", lang: lang), kind: .primary) {
                    let cleaned = fxRateDraft.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                    if let rate = Double(cleaned), rate > 0 {
                        SmartMathEngine.shared.updateRate(currency: fxCurrencyDraft, perUSD: rate)
                        ratesVersion += 1
                        appState.showToast(L10n.t("soulver.fx.updated_toast", lang: lang))
                    }
                }
                Spacer()
            }
        }
        .padding(12)
        .elevatedCard(14)
    }

    // MARK: - Actions

    private func syncFromEngine() {
        sheets = SmartMathEngine.shared.currentSheets()
        selectedID = SmartMathEngine.shared.selectedSheetID() ?? sheets.first?.id
        canUndoDelete = SmartMathEngine.shared.canUndoDelete()
        lastDeletedTitle = SmartMathEngine.shared.lastDeletedSheetTitle()
    }

    private func selectNote(_ id: UUID) {
        isRenaming = false
        selectedID = id
        SmartMathEngine.shared.setSelectedSheetID(id)
    }

    private func createNewNote() {
        isRenaming = false
        let title = L10n.tf("soulver.notes.default_title", lang: lang, sheets.count + 1)
        let created = SmartMathEngine.shared.createSheet(title: title, content: "100,000 + 10%\n")
        syncFromEngine()
        selectedID = created.id
    }

    private func commitRename(sheetID: UUID) {
        if SmartMathEngine.shared.renameSheet(id: sheetID, title: renameDraft) {
            syncFromEngine()
        }
        isRenaming = false
    }

    private func deleteNote(_ sheet: CalcSheet) {
        isRenaming = false
        let fallback = L10n.tf("soulver.notes.default_title", lang: lang, 1)
        if let removed = SmartMathEngine.shared.deleteSheet(id: sheet.id, fallbackTitle: fallback) {
            syncFromEngine()
            appState.showToast(L10n.tf("soulver.notes.deleted_toast", lang: lang, removed.sheet.title))
        }
    }

    private func appendSample(_ sample: String, to sheetID: UUID) {
        guard let cur = sheets.first(where: { $0.id == sheetID }) else { return }
        let updated = cur.content.isEmpty ? sample : "\(cur.content)\n\(sample)"
        _ = SmartMathEngine.shared.updateSheetContent(id: sheetID, newContent: updated, adjustLineRefs: false)
        syncFromEngine()
    }
}

// MARK: - SoulverNoteEditor (Borderless, Transparent, No-Scrollbar-Strip NSTextView + Number Scrubber)

private struct SoulverNoteEditor: NSViewRepresentable {
    @Binding var text: String
    var undoActionName: String = "Scrub Number"
    var onScrubStateChanged: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ScrubbableNoteTextView()
        textView.delegate = context.coordinator
        textView.undoActionName = undoActionName
        textView.onScrubStateChanged = { scrubbing in
            onScrubStateChanged?(scrubbing)
        }
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isRichText = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        textView.font = font
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.defaultParagraphStyle = style
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]
        textView.string = text

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ScrubbableNoteTextView else { return }
        context.coordinator.parent = self
        textView.undoActionName = undoActionName
        textView.onScrubStateChanged = { scrubbing in
            onScrubStateChanged?(scrubbing)
        }
        if !textView.isScrubbing && textView.string != text {
            let selected = textView.selectedRange()
            textView.string = text
            let clamped = NSRange(location: min(selected.location, text.utf16.count), length: 0)
            textView.setSelectedRange(clamped)
        }
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: SoulverNoteEditor
        init(_ parent: SoulverNoteEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
        }
    }
}

private final class ScrubbableNoteTextView: NSTextView {
    struct ScrubSession {
        let originalMatch: SmartMathNumberMatch
        var currentRange: NSRange
        let startX: CGFloat
        var lastFormatted: String
        let originalText: String
        var didMutate: Bool
    }

    var undoActionName: String = "Scrub Number"
    var onScrubStateChanged: ((Bool) -> Void)?

    private var hoverMatch: SmartMathNumberMatch?
    private var activeSession: ScrubSession?
    private var hoverTrackingArea: NSTrackingArea?

    var isScrubbing: Bool { activeSession != nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard activeSession == nil else { return }
        if event.modifierFlags.contains(.shift), let window {
            updateHover(at: window.mouseLocationOutsideOfEventStream, shiftHeld: true)
        } else {
            clearHover()
            NSCursor.iBeam.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        if activeSession == nil {
            let shiftHeld = event.modifierFlags.contains(.shift)
            if updateHover(at: event.locationInWindow, shiftHeld: shiftHeld) {
                NSCursor.resizeLeftRight.set()
                return
            }
        }
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        if activeSession == nil {
            clearHover()
        }
        super.mouseExited(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift),
           let charIndex = characterIndexForHover(at: event.locationInWindow),
           let match = SmartMathNumberScrubber.findNumber(in: string, atUTF16Index: charIndex) {
            window?.makeFirstResponder(self)
            let localX = convert(event.locationInWindow, from: nil).x
            activeSession = ScrubSession(
                originalMatch: match,
                currentRange: match.range,
                startX: localX,
                lastFormatted: match.rawText,
                originalText: string,
                didMutate: false
            )
            applyHighlight(range: match.range)
            NSCursor.resizeLeftRight.set()
            onScrubStateChanged?(true)
            return
        }
        clearHover()
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var session = activeSession else {
            super.mouseDragged(with: event)
            return
        }
        let localX = convert(event.locationInWindow, from: nil).x
        let deltaX = Double(localX - session.startX)
        let nextValue = SmartMathNumberScrubber.computeValue(
            baseValue: session.originalMatch.value,
            deltaX: deltaX,
            decimalPlaces: session.originalMatch.decimalPlaces
        )
        let formatted = SmartMathNumberScrubber.formatValue(
            nextValue,
            decimalPlaces: session.originalMatch.decimalPlaces,
            usesGrouping: session.originalMatch.usesGrouping
        )

        if formatted != session.lastFormatted, let storage = textStorage {
            let nsLen = (string as NSString).length
            if NSMaxRange(session.currentRange) <= nsLen {
                clearHighlight(range: session.currentRange)
                undoManager?.disableUndoRegistration()
                storage.beginEditing()
                storage.replaceCharacters(in: session.currentRange, with: formatted)
                storage.endEditing()
                undoManager?.enableUndoRegistration()

                let updatedRange = NSRange(location: session.currentRange.location, length: (formatted as NSString).length)
                session.currentRange = updatedRange
                session.lastFormatted = formatted
                session.didMutate = true
                activeSession = session

                applyHighlight(range: updatedRange)
                delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: self))
            }
        }
        NSCursor.resizeLeftRight.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard let session = activeSession else {
            super.mouseUp(with: event)
            return
        }
        clearHighlight(range: session.currentRange)
        activeSession = nil
        onScrubStateChanged?(false)

        if session.didMutate, string != session.originalText {
            let finalText = string
            let originalText = session.originalText
            undoManager?.registerUndo(withTarget: self) { target in
                target.applyUndoableText(originalText, replacingWith: finalText)
            }
            undoManager?.setActionName(undoActionName)
        }

        if event.modifierFlags.contains(.shift) {
            if updateHover(at: event.locationInWindow, shiftHeld: true) {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.iBeam.set()
            }
        } else {
            clearHover()
            NSCursor.iBeam.set()
        }
    }

    private func applyUndoableText(_ targetText: String, replacingWith currentText: String) {
        guard let storage = textStorage else { return }
        clearHover()
        let fullRange = NSRange(location: 0, length: (string as NSString).length)
        undoManager?.disableUndoRegistration()
        storage.beginEditing()
        storage.replaceCharacters(in: fullRange, with: targetText)
        storage.endEditing()
        undoManager?.enableUndoRegistration()

        let clampedSel = NSRange(location: min(selectedRange().location, (targetText as NSString).length), length: 0)
        setSelectedRange(clampedSel)

        undoManager?.registerUndo(withTarget: self) { target in
            target.applyUndoableText(currentText, replacingWith: targetText)
        }
        undoManager?.setActionName(undoActionName)
        delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: self))
    }

    @discardableResult
    private func updateHover(at windowPoint: NSPoint, shiftHeld: Bool) -> Bool {
        guard shiftHeld,
              let charIndex = characterIndexForHover(at: windowPoint),
              let match = SmartMathNumberScrubber.findNumber(in: string, atUTF16Index: charIndex) else {
            clearHover()
            return false
        }
        if hoverMatch?.range != match.range {
            clearHover()
            hoverMatch = match
            applyHighlight(range: match.range)
        }
        return true
    }

    private func clearHover() {
        if let existing = hoverMatch {
            clearHighlight(range: existing.range)
            hoverMatch = nil
        }
    }

    private func applyHighlight(range: NSRange) {
        guard let lm = layoutManager, NSMaxRange(range) <= (string as NSString).length else { return }
        lm.addTemporaryAttributes([
            .foregroundColor: NSColor.controlAccentColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: NSColor.controlAccentColor.withAlphaComponent(0.65)
        ], forCharacterRange: range)
    }

    private func clearHighlight(range: NSRange) {
        guard let lm = layoutManager else { return }
        let safeRange = NSIntersectionRange(range, NSRange(location: 0, length: (string as NSString).length))
        guard safeRange.length > 0 else { return }
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: safeRange)
        lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: safeRange)
        lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: safeRange)
    }

    private func characterIndexForHover(at windowPoint: NSPoint) -> Int? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let localPoint = convert(windowPoint, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: localPoint.x - origin.x, y: localPoint.y - origin.y)
        let glyphRange = lm.glyphRange(for: tc)
        guard glyphRange.length > 0 else { return nil }
        let usedRect = lm.usedRect(for: tc)
        guard containerPoint.x >= 0, containerPoint.y >= 0,
              containerPoint.x <= usedRect.maxX + 6,
              containerPoint.y <= usedRect.maxY + 4 else { return nil }
        var fraction: CGFloat = 0
        let glyphIndex = lm.glyphIndex(for: containerPoint, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard glyphIndex < glyphRange.upperBound else { return nil }
        let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: tc)
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else { return nil }
        let charIndex = lm.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < (string as NSString).length else { return nil }
        return charIndex
    }
}

// MARK: - SmartCalcPopoverCompactView

struct SmartCalcPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    @State private var quickExpr: String = "199 USD to KRW"

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        let ev = SmartMathEngine.shared.evaluateSheet(content: quickExpr)
        let lastLine = ev.lines.last
        let answer = lastLine?.formatted ?? ""
        let errText = lastLine?.error.map { L10n.t($0.localizationKey, lang: lang) }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("function", 15).foregroundStyle(M.accent)
                Text(L10n.t("soulver.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
            }
            TextField(L10n.t("soulver.popover.placeholder", lang: lang), text: $quickExpr)
                .textFieldStyle(.plain)
                .font(M.Fonts.mono(13))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(M.over, in: M.shape(10))
            HStack {
                if let errText {
                    Text(errText)
                        .font(M.Fonts.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(M.danger)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(answer.isEmpty ? "-" : answer)
                            .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(M.accent)
                        if lastLine?.kind == .currency {
                            Text(
                                SmartMathEngine.shared.hasCustomRates()
                                    ? L10n.t("soulver.fx.custom_badge", lang: lang)
                                    : L10n.tf("soulver.fx.offline_badge", lang: lang, SmartMathEngine.shared.ratesReferenceDate())
                            )
                            .font(M.Fonts.caption)
                            .foregroundStyle(M.sub)
                            .lineLimit(1)
                        }
                    }
                }
                Spacer()
                if errText == nil && !answer.isEmpty {
                    Action("doc.on.doc", L10n.t("soulver.action.copy", lang: lang), kind: .soft) {
                        ClipboardProBroker.shared.copyPlainString(answer)
                        appState.showToast(L10n.tf("soulver.action.copied_value", lang: lang, answer))
                    }
                }
            }
            .padding(12)
            .elevatedCard(12)
        }
        .padding(14)
    }
}
