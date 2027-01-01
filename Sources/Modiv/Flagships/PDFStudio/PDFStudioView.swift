import AppKit
import ModivBrokers
import ModivCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - PDFStudioFlagshipModule (#22 PDF Squeezer + PDF Expert + PDFgear Replacement)

@MainActor
public struct PDFStudioFlagshipModule: FlagshipStudioModule {
    public static let pluginID: String = FlagshipCatalog.pdfStudioID

    public init() {}

    public func makeHubStudioView(host: PluginHost, appState: ModivAppState, availableWidth: CGFloat) -> AnyView {
        AnyView(PDFStudioView(host: host, appState: appState, availableWidth: availableWidth))
    }

    public func makePopoverCompactView(host: PluginHost, appState: ModivAppState) -> AnyView {
        AnyView(PDFStudioPopoverCompactView(host: host, appState: appState))
    }

    public func liveMenuBarSummary() -> String {
        L10n.t("pdfstudio.menubar.summary", lang: AppLanguage.system.resolved())
    }

    public func estimatedMemoryBytes() -> UInt64 {
        PDFStudioBroker.shared.estimatedMemoryBytes()
    }

    public func activate(host: PluginHost) {
        PDFStudioBroker.shared.activate()
    }

    public func suspend() {
        PDFStudioBroker.shared.suspend()
    }

    public func teardown() {
        PDFStudioBroker.shared.teardown()
    }
}

struct PDFStudioView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState
    let availableWidth: CGFloat
    var initialURLs: [URL] = []

    @State private var selectedURLs: [URL] = []
    @State private var summary: PDFDocumentSummary?
    @State private var unlockPasswordInput: String = ""
    /// Ephemeral in-memory password for the currently unlocked document; never persisted or logged.
    @State private var activeDocumentPassword: String?

    @State private var preset: PDFCompressionPreset = .ebook150
    @State private var compressionMode: PDFCompressionMode = .preserveText
    @State private var rasterLossConfirmed: Bool = false

    @State private var rangeExpr: String = "1-3"
    @State private var rotateDeg: Int = 0
    @State private var watermarkText: String = "CONFIDENTIAL"
    @State private var protectPassword: String = ""

    @State private var extractedText: String = ""
    @State private var ocrTruncationNotice: String = ""
    @State private var lastOutcomeText: String = ""
    @State private var lastOutcomeTone: StatusPill.Tone = .ok

    @State private var organizer: PDFPageOrganizerState = PDFPageOrganizerState(pageCount: 0)

    @State private var isBusy: Bool = false
    @State private var progressFraction: Double = 0
    @State private var progressLabel: String = ""
    @State private var activeCancelToken: PDFCancellationToken?
    @State private var pendingUnencryptedAction: PendingUnencryptedAction?

    private enum PendingUnencryptedAction: Equatable {
        case merge
        case exportPNG
        case extractPages
        case watermark
        case organizePages(inputURL: URL, plan: [PDFPageDraft])
        case compress
        case redact(inputURL: URL, regions: [PDFRedactionRegion], options: PDFRedactionOptions)
        case fillForm(inputURL: URL, values: [String: PDFFormValue], stamps: [PDFStampPlacement])

        var isRestrictionOnlyNotice: Bool {
            switch self {
            case .merge, .exportPNG:
                return false
            case .extractPages, .watermark, .organizePages, .compress, .redact, .fillForm:
                return true
            }
        }
    }

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                kpiHeader
                if let summary, summary.isLocked {
                    passwordUnlockCard
                }
                if isBusy {
                    progressBanner
                }
                workspaceCard
                if let firstURL = selectedURLs.first, let summary, !summary.isLocked, summary.pageCount > 0 {
                    PDFCompareView(
                        leftURL: firstURL,
                        initialRightURL: selectedURLs.count >= 2 ? selectedURLs[1] : nil,
                        leftPassword: activeDocumentPassword,
                        lang: lang,
                        isBusy: isBusy
                    )
                }
                if let firstURL = selectedURLs.first, summary?.isLocked == false, !organizer.pages.isEmpty {
                    PDFPageOrganizerView(
                        documentURL: firstURL,
                        password: activeDocumentPassword,
                        lang: lang,
                        organizer: $organizer,
                        isBusy: isBusy,
                        onSaveOrder: { plan in
                            runSavePageOrder(inputURL: firstURL, plan: plan)
                        }
                    )
                }
                if let firstURL = selectedURLs.first, let summary, !summary.isLocked, summary.pageCount > 0 {
                    PDFRedactionView(
                        documentURL: firstURL,
                        pageCount: summary.pageCount,
                        password: activeDocumentPassword,
                        lang: lang,
                        isBusy: isBusy,
                        onSaveRedacted: { regions, options in
                            runRedact(inputURL: firstURL, regions: regions, options: options)
                        }
                    )
                }
                if let firstURL = selectedURLs.first, let summary, !summary.isLocked, summary.pageCount > 0 {
                    PDFFormFillView(
                        documentURL: firstURL,
                        pageCount: summary.pageCount,
                        password: activeDocumentPassword,
                        lang: lang,
                        isBusy: isBusy,
                        onSave: { values, stamps in
                            runFillForm(inputURL: firstURL, values: values, stamps: stamps)
                        }
                    )
                    .id(firstURL)
                }
                compressionCard
                toolsCard
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            if selectedURLs.isEmpty && !initialURLs.isEmpty {
                selectedURLs = initialURLs
                reloadSelectionMetadata()
            }
        }
        .onDisappear {
            activeCancelToken?.cancel()
        }
        .alert(
            pendingUnencryptedAction?.isRestrictionOnlyNotice == true
                ? L10n.t("pdfstudio.alert.unencrypted_restrictions_title", lang: lang)
                : L10n.t("pdfstudio.alert.unencrypted_title", lang: lang),
            isPresented: Binding(
                get: { pendingUnencryptedAction != nil },
                set: { if !$0 { pendingUnencryptedAction = nil } }
            )
        ) {
            Button(L10n.t("pdfstudio.alert.cancel", lang: lang), role: .cancel) {
                pendingUnencryptedAction = nil
            }
            Button(L10n.t("pdfstudio.alert.continue", lang: lang)) {
                let action = pendingUnencryptedAction
                pendingUnencryptedAction = nil
                switch action {
                case .merge:
                    performMerge()
                case .exportPNG:
                    performExportPNGs()
                case .extractPages:
                    performExtractPages()
                case .watermark:
                    performWatermark()
                case .organizePages(let inputURL, let plan):
                    performSavePageOrder(inputURL: inputURL, plan: plan)
                case .compress:
                    performCompress()
                case .redact(let inputURL, let regions, let options):
                    performRedact(inputURL: inputURL, regions: regions, options: options)
                case .fillForm(let inputURL, let values, let stamps):
                    performFillForm(inputURL: inputURL, values: values, stamps: stamps)
                case .none:
                    break
                }
            }
        } message: {
            Text(unencryptedAlertMessage(for: pendingUnencryptedAction))
        }
    }

    // MARK: - KPI Header

    private var kpiHeader: some View {
        HStack(spacing: 12) {
            FlagshipKPITile(
                icon: "doc.richtext.fill",
                tint: M.accent,
                title: L10n.t("pdfstudio.kpi.selected_title", lang: lang),
                value: L10n.tf("pdfstudio.kpi.selected_count", lang: lang, selectedURLs.count),
                subtitle: kpiSubtitle
            )
            FlagshipKPITile(
                icon: "lock.shield.fill",
                tint: M.ok,
                title: L10n.t("pdfstudio.kpi.ondevice_title", lang: lang),
                value: L10n.t("pdfstudio.kpi.ondevice_value", lang: lang),
                subtitle: L10n.t("pdfstudio.kpi.ondevice_sub", lang: lang)
            )
        }
    }

    private var kpiSubtitle: String {
        guard let summary else {
            return L10n.t("pdfstudio.kpi.selected_empty", lang: lang)
        }
        let base = L10n.tf("pdfstudio.kpi.summary_meta", lang: lang, summary.pageCount, M.formatBytes(summary.byteSize))
        if summary.isLocked {
            return "\(base) · \(L10n.t("pdfstudio.kpi.locked_badge", lang: lang))"
        }
        if summary.isEncrypted {
            return "\(base) · \(L10n.t("pdfstudio.kpi.encrypted_badge", lang: lang))"
        }
        return base
    }

    // MARK: - Password Unlock Banner

    private var passwordUnlockCard: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.password.prompt_title", lang: lang),
            icon: "key.fill",
            tint: M.warn
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("pdfstudio.password.prompt_sub", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
                HStack(spacing: 8) {
                    SecureField(L10n.t("pdfstudio.password.placeholder", lang: lang), text: $unlockPasswordInput)
                        .textFieldStyle(.roundedBorder)
                    Action("lock.open.fill", L10n.t("pdfstudio.action.unlock", lang: lang), kind: .primary) {
                        unlockSelectedPDF()
                    }
                    .disabled(unlockPasswordInput.isEmpty || isBusy)
                }
            }
        }
    }

    // MARK: - Async Progress & Cancellation Banner

    private var progressBanner: some View {
        HStack(spacing: 10) {
            ProgressView(value: progressFraction)
                .progressViewStyle(.linear)
                .frame(maxWidth: .infinity)
            Text(progressLabel.isEmpty ? L10n.t("pdfstudio.progress.working", lang: lang) : progressLabel)
                .font(M.Fonts.small.monospacedDigit())
                .foregroundStyle(M.sub)
                .lineLimit(1)
            Action("xmark.circle.fill", L10n.t("pdfstudio.action.cancel", lang: lang), kind: .soft) {
                activeCancelToken?.cancel()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(M.over, in: M.shape(10))
    }

    // MARK: - Workspace Card

    private var workspaceCard: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.workspace.title", lang: lang),
            icon: "folder.badge.plus",
            tint: M.accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                FlowChipLayout(spacing: 8, rowSpacing: 8) {
                    Action("doc.badge.plus", L10n.t("pdfstudio.action.choose", lang: lang), kind: .primary) {
                        choosePDFs()
                    }
                    .disabled(isBusy)

                    if selectedURLs.count >= 2 {
                        Action("doc.on.doc.fill", L10n.tf("pdfstudio.action.merge_count", lang: lang, selectedURLs.count), kind: .soft) {
                            runMerge()
                        }
                        .disabled(isBusy)
                    }

                    Action("photo.on.rectangle.angled", L10n.t("pdfstudio.action.export_png", lang: lang), kind: .soft) {
                        runExportPNGs()
                    }
                    .disabled(isBusy)

                    Action("text.viewfinder", L10n.t("pdfstudio.action.extract_ocr", lang: lang), kind: .soft) {
                        runExtractOCR()
                    }
                    .disabled(isBusy)
                }

                if !lastOutcomeText.isEmpty {
                    StatusPill(
                        label: lastOutcomeText,
                        icon: statusIcon(for: lastOutcomeTone),
                        tone: lastOutcomeTone
                    )
                }

                if !ocrTruncationNotice.isEmpty {
                    StatusPill(
                        label: ocrTruncationNotice,
                        icon: "exclamationmark.triangle.fill",
                        tone: .warn
                    )
                }

                if !extractedText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L10n.t("pdfstudio.ocr.preview_title", lang: lang))
                                .font(M.Fonts.caption)
                                .foregroundStyle(M.sub)
                            Spacer()
                            Action("doc.on.clipboard", L10n.t("pdfstudio.action.copy_all", lang: lang), kind: .soft) {
                                ClipboardProBroker.shared.copyPlainString(extractedText)
                                appState.showToast(L10n.t("pdfstudio.toast.copied_text", lang: lang))
                            }
                        }
                        ScrollView(.vertical) {
                            Text(extractedText)
                                .font(M.Fonts.mono(11))
                                .foregroundStyle(M.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 84)
                        .padding(8)
                        .background(M.over, in: M.shape(9))
                    }
                }
            }
        }
    }

    // MARK: - Compression Card (Text-Preserving Default + Raster Warning)

    private var compressionCard: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.compress.title", lang: lang),
            icon: "arrow.down.right.and.arrow.up.left",
            tint: FlagshipPalette.cyan
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(PDFCompressionMode.allCases) { mode in
                        let active = compressionMode == mode
                        Button {
                            compressionMode = mode
                            if mode == .preserveText {
                                rasterLossConfirmed = false
                            }
                        } label: {
                            Text(modeLabel(mode))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .padding(.horizontal, 8)
                                .background(active ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if compressionMode == .rasterizeImages {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top, spacing: 6) {
                            Glyph("exclamationmark.triangle.fill", 12)
                                .foregroundStyle(M.warn)
                            Text(L10n.t("pdfstudio.compress.raster_warning", lang: lang))
                                .font(M.Fonts.small)
                                .foregroundStyle(M.warn)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Toggle(isOn: $rasterLossConfirmed) {
                            Text(L10n.t("pdfstudio.compress.raster_confirm", lang: lang))
                                .font(M.Fonts.small)
                                .foregroundStyle(M.ink)
                        }
                        .toggleStyle(.checkbox)
                    }
                    .padding(10)
                    .background(M.warn.opacity(0.11), in: M.shape(9))
                }

                HStack(spacing: 6) {
                    ForEach(PDFCompressionPreset.allCases) { item in
                        let active = preset == item
                        Button { preset = item } label: {
                            Text(presetLabel(item))
                                .font(M.Fonts.label)
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .padding(.horizontal, 6)
                                .background(active ? M.primaryFill : M.over, in: M.shape(9))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Action("bolt.fill", L10n.t("pdfstudio.compress.action", lang: lang), kind: .primary, expand: true) {
                    runCompress()
                }
                .disabled(isBusy || (compressionMode == .rasterizeImages && !rasterLossConfirmed))
            }
        }
    }

    // MARK: - Extract, Rotate, Watermark, Protect Card

    private var toolsCard: some View {
        FlagshipSectionCard(
            title: L10n.t("pdfstudio.tools.title", lang: lang),
            icon: "scissors",
            tint: FlagshipPalette.indigo
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L10n.t("pdfstudio.tools.range_placeholder", lang: lang), text: $rangeExpr)
                        .textFieldStyle(.roundedBorder)
                    ForEach([-90, 0, 90, 180, 270], id: \.self) { deg in
                        let active = rotateDeg == deg
                        Button { rotateDeg = deg } label: {
                            Text("\(deg)°")
                                .font(M.Fonts.mono(11))
                                .fontWeight(.semibold)
                                .foregroundStyle(active ? .white : M.ink)
                                .padding(.horizontal, 7)
                                .frame(height: 26)
                                .background(active ? M.primaryFill : M.over, in: M.shape(7))
                        }
                        .buttonStyle(.plain)
                    }
                    Action("scissors", L10n.t("pdfstudio.tools.extract", lang: lang), kind: .soft) {
                        runExtractPages()
                    }
                    .disabled(isBusy)
                }

                HStack(spacing: 8) {
                    TextField(L10n.t("pdfstudio.tools.watermark_placeholder", lang: lang), text: $watermarkText)
                        .textFieldStyle(.roundedBorder)
                    Action("drop.halffull", L10n.t("pdfstudio.tools.watermark_action", lang: lang), kind: .soft) {
                        runWatermark()
                    }
                    .disabled(isBusy || watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HStack(spacing: 8) {
                    SecureField(L10n.t("pdfstudio.tools.protect_placeholder", lang: lang), text: $protectPassword)
                        .textFieldStyle(.roundedBorder)
                    Action("lock.fill", L10n.t("pdfstudio.tools.protect_action", lang: lang), kind: .soft) {
                        runProtect()
                    }
                    .disabled(isBusy || protectPassword.isEmpty)
                }
            }
        }
    }

    // MARK: - Selection & Unlock

    private func choosePDFs() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            selectedURLs = panel.urls
            activeDocumentPassword = nil
            unlockPasswordInput = ""
            ocrTruncationNotice = ""
            reloadSelectionMetadata()
        }
    }

    private func reloadSelectionMetadata() {
        guard let first = selectedURLs.first else {
            summary = nil
            organizer = PDFPageOrganizerState(pageCount: 0)
            return
        }
        let info = PDFStudioBroker.shared.inspect(url: first, password: activeDocumentPassword)
        summary = info
        if let info, !info.isLocked {
            let rotations = (try? PDFStudioBroker.shared.pageRotations(url: first, password: activeDocumentPassword).get()) ?? []
            organizer = PDFPageOrganizerState(pageCount: info.pageCount, rotations: rotations)
        } else {
            organizer = PDFPageOrganizerState(pageCount: 0)
        }
    }

    private func unlockSelectedPDF() {
        guard let first = selectedURLs.first else { return }
        let candidate = unlockPasswordInput
        guard !candidate.isEmpty else { return }
        let inspected = PDFStudioBroker.shared.inspect(url: first, password: candidate)
        if let inspected, !inspected.isLocked {
            activeDocumentPassword = candidate
            unlockPasswordInput = ""
            summary = inspected
            let rotations = (try? PDFStudioBroker.shared.pageRotations(url: first, password: candidate).get()) ?? []
            organizer = PDFPageOrganizerState(pageCount: inspected.pageCount, rotations: rotations)
            reportStatus(L10n.t("pdfstudio.toast.unlocked", lang: lang), tone: .ok)
        } else {
            reportStatus(L10n.t("pdfstudio.toast.wrong_password", lang: lang), tone: .danger)
        }
    }

    // MARK: - Background Operations

    private func startAsyncTask<T: Sendable>(
        work: @escaping @Sendable (PDFCancellationToken, @escaping @Sendable (PDFOperationProgress) -> Void) -> T,
        onComplete: @escaping @MainActor (T) -> Void
    ) {
        let token = PDFCancellationToken()
        activeCancelToken = token
        isBusy = true
        progressFraction = 0
        progressLabel = L10n.t("pdfstudio.progress.working", lang: lang)

        Task.detached(priority: .userInitiated) {
            let result = work(token) { progress in
                Task { @MainActor in
                    self.progressFraction = progress.fraction
                    if let page = progress.currentPage, progress.totalUnits > 0 {
                        self.progressLabel = L10n.tf("pdfstudio.progress.page", lang: self.lang, page, progress.totalUnits)
                    } else if let file = progress.currentFile, progress.totalUnits > 0 {
                        self.progressLabel = L10n.tf("pdfstudio.progress.file", lang: self.lang, file, min(progress.completedUnits + 1, progress.totalUnits), progress.totalUnits)
                    }
                }
            }
            await MainActor.run {
                self.isBusy = false
                self.activeCancelToken = nil
                self.progressFraction = 0
                self.progressLabel = ""
                onComplete(result)
            }
        }
    }

    private func unencryptedAlertMessage(for action: PendingUnencryptedAction?) -> String {
        switch action {
        case .merge:
            return L10n.t("pdfstudio.alert.unencrypted_merge_message", lang: lang)
        case .exportPNG:
            return L10n.t("pdfstudio.alert.unencrypted_png_message", lang: lang)
        case .extractPages, .watermark, .organizePages, .compress, .redact, .fillForm:
            return L10n.t("pdfstudio.alert.unencrypted_restrictions_message", lang: lang)
        case .none:
            return ""
        }
    }

    private func runMerge() {
        guard !selectedURLs.isEmpty else { return }
        if summary?.isEncrypted == true || PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: selectedURLs, operation: .merge, password: activeDocumentPassword) {
            pendingUnencryptedAction = .merge
            return
        }
        performMerge()
    }

    private func performMerge() {
        guard let first = selectedURLs.first else { return }
        let urls = selectedURLs
        let out = first.deletingLastPathComponent().appendingPathComponent("merged_\(Int(Date().timeIntervalSince1970)).pdf")
        var pwMap: [URL: String] = [:]
        if let pw = activeDocumentPassword { pwMap[first] = pw }
        let passwords = pwMap

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.mergePDFsDetailed(
                urls: urls,
                outputURL: out,
                passwords: passwords,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed:
                reportStatus(L10n.tf("pdfstudio.merge.done", lang: lang, res.pageCount, M.formatBytes(res.outputBytes)), tone: .ok)
            case .partial:
                let failedNames = res.failures.compactMap(\.fileName).joined(separator: ", ")
                reportStatus(L10n.tf("pdfstudio.merge.partial", lang: lang, res.pageCount, res.failures.count, failedNames), tone: .warn)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runExportPNGs() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        if summary?.isEncrypted == true || PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [first], operation: .exportPNG, password: activeDocumentPassword) {
            pendingUnencryptedAction = .exportPNG
            return
        }
        performExportPNGs()
    }

    private func performExportPNGs() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let dir = first.deletingLastPathComponent().appendingPathComponent("\(first.deletingPathExtension().lastPathComponent)_pages", isDirectory: true)
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.exportPagesToPNGDetailed(
                inputURL: first,
                outputDirectory: dir,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed:
                reportStatus(L10n.tf("pdfstudio.png.done", lang: lang, res.outputURLs.count), tone: .ok)
            case .partial:
                reportStatus(L10n.tf("pdfstudio.png.partial", lang: lang, res.outputURLs.count, res.expectedPageCount, res.failures.count), tone: .warn)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runExtractOCR() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let pw = activeDocumentPassword
        ocrTruncationNotice = ""

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.extractTextWithVisionOCRDetailed(
                inputURL: first,
                maxPages: 20,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                extractedText = res.text
                if res.truncatedByLimit {
                    ocrTruncationNotice = L10n.tf("pdfstudio.ocr.truncated_notice", lang: lang, res.processedPages, res.totalPages)
                }
                let msg = res.usedOCR
                    ? L10n.tf("pdfstudio.ocr.done_vision", lang: lang, res.text.count, res.processedPages, res.totalPages)
                    : L10n.tf("pdfstudio.ocr.done_direct", lang: lang, res.text.count)
                reportStatus(msg, tone: res.truncatedByLimit || res.status == .partial ? .warn : .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runCompress() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let op: PDFUnencryptedOutputOperation = (compressionMode == .preserveText) ? .compressPreserveText : .compressRasterize
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [first], operation: op, password: activeDocumentPassword) {
            pendingUnencryptedAction = .compress
            return
        }
        performCompress()
    }

    private func performCompress() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let out = first.deletingLastPathComponent().appendingPathComponent("\(first.deletingPathExtension().lastPathComponent)_compressed.pdf")
        let chosenPreset = preset
        let chosenMode = compressionMode
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.compressPDFDetailed(
                inputURL: first,
                outputURL: out,
                preset: chosenPreset,
                mode: chosenMode,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                if res.keptOriginal {
                    let msg = L10n.tf(
                        "pdfstudio.compress.kept_original",
                        lang: lang,
                        M.formatBytes(res.attemptedOutputBytes),
                        M.formatBytes(res.originalBytes),
                        max(0, res.sizeDeltaPercent)
                    )
                    reportStatus(msg, tone: .warn)
                } else {
                    let msg = L10n.tf(
                        "pdfstudio.compress.done",
                        lang: lang,
                        M.formatBytes(res.originalBytes),
                        M.formatBytes(res.outputBytes),
                        max(0, res.honestSavedPercent)
                    )
                    reportStatus(msg, tone: res.status == .partial ? .warn : .ok)
                }
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runExtractPages() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [first], operation: .extractPages, password: activeDocumentPassword) {
            pendingUnencryptedAction = .extractPages
            return
        }
        performExtractPages()
    }

    private func performExtractPages() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let out = first.deletingLastPathComponent().appendingPathComponent("\(first.deletingPathExtension().lastPathComponent)_extract.pdf")
        let expr = rangeExpr
        let deg = rotateDeg
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.extractPagesDetailed(
                from: first,
                rangeExpression: expr,
                rotateDegrees: deg,
                outputURL: out,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                let normalizedDeg = PDFRotationMath.normalizeQuarterTurn(deg)
                reportStatus(L10n.tf("pdfstudio.tools.extracted_done", lang: lang, res.pageCount, normalizedDeg), tone: res.status == .partial ? .warn : .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runWatermark() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [first], operation: .watermark, password: activeDocumentPassword) {
            pendingUnencryptedAction = .watermark
            return
        }
        performWatermark()
    }

    private func performWatermark() {
        guard let first = selectedURLs.first else {
            reportStatus(L10n.t("pdfstudio.toast.select_first", lang: lang), tone: .warn)
            return
        }
        let out = first.deletingLastPathComponent().appendingPathComponent("\(first.deletingPathExtension().lastPathComponent)_watermark.pdf")
        let text = watermarkText
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.addWatermarkDetailed(
                inputURL: first,
                outputURL: out,
                text: text,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                reportStatus(L10n.tf("pdfstudio.tools.watermark_done", lang: lang, res.pageCount), tone: res.status == .partial ? .warn : .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runProtect() {
        guard let first = selectedURLs.first, !protectPassword.isEmpty else { return }
        let out = first.deletingLastPathComponent().appendingPathComponent("\(first.deletingPathExtension().lastPathComponent)_locked.pdf")
        let newPw = protectPassword
        let existingPw = activeDocumentPassword

        startAsyncTask { _, _ in
            PDFStudioBroker.shared.protectPDFDetailed(
                inputURL: first,
                outputURL: out,
                newPassword: newPw,
                existingPassword: existingPw
            )
        } onComplete: { res in
            switch res.status {
            case .completed:
                protectPassword = ""
                reportStatus(L10n.t("pdfstudio.tools.protect_done", lang: lang), tone: .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed, .partial:
                reportError(res.error)
            }
        }
    }

    private func runSavePageOrder(inputURL: URL, plan: [PDFPageDraft]) {
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [inputURL], operation: .organizePages, password: activeDocumentPassword) {
            pendingUnencryptedAction = .organizePages(inputURL: inputURL, plan: plan)
            return
        }
        performSavePageOrder(inputURL: inputURL, plan: plan)
    }

    private func performSavePageOrder(inputURL: URL, plan: [PDFPageDraft]) {
        let out = inputURL.deletingLastPathComponent().appendingPathComponent("\(inputURL.deletingPathExtension().lastPathComponent)_organized.pdf")
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.applyPagePlanDetailed(
                inputURL: inputURL,
                outputURL: out,
                plan: plan,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                reportStatus(L10n.tf("pdfstudio.organizer.saved_toast", lang: lang, res.pageCount), tone: res.status == .partial ? .warn : .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runRedact(inputURL: URL, regions: [PDFRedactionRegion], options: PDFRedactionOptions) {
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [inputURL], operation: .redact, password: activeDocumentPassword) {
            pendingUnencryptedAction = .redact(inputURL: inputURL, regions: regions, options: options)
            return
        }
        performRedact(inputURL: inputURL, regions: regions, options: options)
    }

    private func performRedact(inputURL: URL, regions: [PDFRedactionRegion], options: PDFRedactionOptions) {
        let out = PDFRedactionGeometry.makeNonOverwritingOutputURL(for: inputURL)
        let pw = activeDocumentPassword
        let affectedPages = Set(regions.map(\.pageIndex)).count

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.redactPDFDetailed(
                inputURL: inputURL,
                outputURL: out,
                regions: regions,
                options: options,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                reportStatus(L10n.tf("pdfstudio.redact.done", lang: lang, affectedPages, out.lastPathComponent), tone: res.status == .partial ? .warn : .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    private func runFillForm(inputURL: URL, values: [String: PDFFormValue], stamps: [PDFStampPlacement]) {
        if PDFStudioBroker.shared.willStripEncryptionOrRestrictions(urls: [inputURL], operation: .fillForm, password: activeDocumentPassword) {
            pendingUnencryptedAction = .fillForm(inputURL: inputURL, values: values, stamps: stamps)
            return
        }
        performFillForm(inputURL: inputURL, values: values, stamps: stamps)
    }

    private func performFillForm(inputURL: URL, values: [String: PDFFormValue], stamps: [PDFStampPlacement]) {
        let out = PDFRedactionGeometry.makeNonOverwritingOutputURL(for: inputURL, suffix: "filled")
        let pw = activeDocumentPassword

        startAsyncTask { token, progress in
            PDFStudioBroker.shared.fillFormDetailed(
                inputURL: inputURL,
                outputURL: out,
                values: values,
                stamps: stamps,
                password: pw,
                cancellation: token,
                progress: progress
            )
        } onComplete: { res in
            switch res.status {
            case .completed, .partial:
                reportStatus(L10n.tf("pdfstudio.form.done", lang: lang, values.count, stamps.count, out.lastPathComponent), tone: .ok)
            case .cancelled:
                reportStatus(L10n.t("pdfstudio.toast.cancelled", lang: lang), tone: .neutral)
            case .failed:
                reportError(res.error)
            }
        }
    }

    // MARK: - Helpers

    private func reportStatus(_ message: String, tone: StatusPill.Tone) {
        lastOutcomeText = message
        lastOutcomeTone = tone
        appState.showToast(message)
    }

    private func reportError(_ error: PDFStudioError?) {
        let msg: String
        switch error {
        case .passwordRequired:
            msg = L10n.t("pdfstudio.error.password_required", lang: lang)
        case .wrongPassword:
            msg = L10n.t("pdfstudio.toast.wrong_password", lang: lang)
        case .invalidPageRange(let rangeErr):
            switch rangeErr {
            case .emptyExpression, .emptyDocument:
                msg = L10n.t("pdfstudio.error.empty_range", lang: lang)
            case .malformedToken(let tok):
                msg = L10n.tf("pdfstudio.error.invalid_range", lang: lang, tok)
            case .outOfBounds(let page, let total):
                msg = L10n.tf("pdfstudio.error.out_of_bounds", lang: lang, page, total)
            case .reversedRange(let start, let end):
                msg = L10n.tf("pdfstudio.error.reversed_range", lang: lang, start, end)
            }
        case .fileNotFound(let name), .unreadableDocument(let name), .emptyDocument(let name), .writeFailed(let name):
            msg = L10n.tf("pdfstudio.error.failed_generic", lang: lang, name)
        case .verificationFailed(let expected, let actual):
            msg = L10n.tf("pdfstudio.error.failed_generic", lang: lang, "\(actual)/\(expected)")
        case .noRedactionRegions:
            msg = L10n.t("pdfstudio.redact.error_empty", lang: lang)
        case .noFormChanges:
            msg = L10n.t("pdfstudio.form.error_empty", lang: lang)
        case .outputMatchesInput:
            msg = L10n.t("pdfstudio.redact.error_same_file", lang: lang)
        default:
            msg = L10n.tf("pdfstudio.error.failed_generic", lang: lang, "-")
        }
        reportStatus(msg, tone: .danger)
    }

    private func presetLabel(_ preset: PDFCompressionPreset) -> String {
        switch preset {
        case .screen72: return L10n.t("pdfstudio.compress.preset.screen72", lang: lang)
        case .ebook150: return L10n.t("pdfstudio.compress.preset.ebook150", lang: lang)
        case .balanced200: return L10n.t("pdfstudio.compress.preset.balanced200", lang: lang)
        }
    }

    private func modeLabel(_ mode: PDFCompressionMode) -> String {
        switch mode {
        case .preserveText: return L10n.t("pdfstudio.compress.mode.preserve_text", lang: lang)
        case .rasterizeImages: return L10n.t("pdfstudio.compress.mode.rasterize", lang: lang)
        }
    }

    private func statusIcon(for tone: StatusPill.Tone) -> String {
        switch tone {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .danger: return "xmark.octagon.fill"
        case .accent, .neutral: return "info.circle.fill"
        }
    }
}

struct PDFStudioPopoverCompactView: View {
    @ObservedObject var host: PluginHost
    @ObservedObject var appState: ModivAppState

    private var lang: ResolvedLanguage { appState.lang }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Glyph("doc.richtext.fill", 15).foregroundStyle(M.accent)
                Text(L10n.t("pdfstudio.popover.title", lang: lang))
                    .font(M.Fonts.title)
                    .foregroundStyle(M.ink)
                Spacer()
                StatusPill(label: L10n.t("pdfstudio.popover.badge", lang: lang), tone: .ok)
            }
            Text(L10n.t("pdfstudio.popover.desc", lang: lang))
                .font(M.Fonts.caption)
                .foregroundStyle(M.sub)
        }
        .padding(14)
    }
}
