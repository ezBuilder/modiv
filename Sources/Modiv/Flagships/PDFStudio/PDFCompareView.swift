import AppKit
import ModivBrokers
import ModivCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
struct PDFCompareView: View {
    let leftURL: URL
    let initialRightURL: URL?
    let leftPassword: String?
    let lang: ResolvedLanguage
    let isBusy: Bool
    @State private var activeLeftURL: URL
    @State private var activeLeftPassword: String?
    @State private var rightURL: URL?
    @State private var rightPassword: String?
    @State private var rightUnlockInput: String = ""
    @State private var rightNeedsUnlock: Bool = false
    @State private var syncScrollEnabled: Bool = true
    @State private var showChangedOnly: Bool = false
    @State private var currentPageIndex: Int = 0
    @State private var jumpRevision: Int = 0
    @State private var compareResult: PDFCompareDocumentResult?
    @State private var isComparing: Bool = false
    @State private var compareError: String = ""
    init(leftURL: URL, initialRightURL: URL?, leftPassword: String?, lang: ResolvedLanguage, isBusy: Bool) {
        self.leftURL = leftURL
        self.initialRightURL = initialRightURL
        self.leftPassword = leftPassword
        self.lang = lang
        self.isBusy = isBusy
        _activeLeftURL = State(initialValue: leftURL)
        _activeLeftPassword = State(initialValue: leftPassword)
        _rightURL = State(initialValue: initialRightURL)
    }
    private var compareTaskID: String {
        "\(activeLeftURL.path)|\(activeLeftPassword ?? "")|\(rightURL?.path ?? "")|\(rightPassword ?? "")"
    }
    private var displayedPages: [PDFComparePageResult] {
        guard let result = compareResult else { return [] }
        return showChangedOnly ? result.pages.filter { $0.status != .identical } : result.pages
    }
    private var activePageResult: PDFComparePageResult? {
        guard let result = compareResult, !result.pages.isEmpty else { return nil }
        return result.pages[min(max(0, currentPageIndex), result.pages.count - 1)]
    }
    var body: some View {
        FlagshipSectionCard(title: L10n.t("pdfstudio.compare.title", lang: lang), icon: "rectangle.split.2x1.fill", tint: FlagshipPalette.cyan) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Glyph("lock.doc.fill", 12).foregroundStyle(M.sub)
                    Text(L10n.t("pdfstudio.compare.readonly", lang: lang)).font(M.Fonts.small).foregroundStyle(M.sub)
                }
                controlsBar
                if rightNeedsUnlock, rightURL != nil {
                    rightUnlockBanner
                }
                if !compareError.isEmpty {
                    StatusPill(label: compareError, icon: "exclamationmark.triangle.fill", tone: .warn)
                }
                if rightURL == nil {
                    HStack(spacing: 8) {
                        Glyph("rectangle.split.2x1", 14).foregroundStyle(M.sub)
                        Text(L10n.t("pdfstudio.compare.empty", lang: lang)).font(M.Fonts.caption).foregroundStyle(M.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(M.over, in: M.shape(9))
                } else {
                    fileLabelsRow
                    if let result = compareResult {
                        StatusPill(
                            label: L10n.tf("pdfstudio.compare.summary", lang: lang, result.identicalPageCount, result.modifiedPageCount, result.onlyInLeftCount, result.onlyInRightCount),
                            icon: "doc.on.doc",
                            tone: result.hasDifferences ? .warn : .ok
                        )
                    }
                    DualSynchronizedPDFView(
                        leftURL: activeLeftURL, leftPassword: activeLeftPassword,
                        rightURL: rightURL, rightPassword: rightPassword,
                        syncScrollEnabled: syncScrollEnabled, requestedPageIndex: currentPageIndex, jumpRevision: jumpRevision
                    )
                    .frame(height: 340)
                    .frame(maxWidth: .infinity)
                    .background(M.over, in: M.shape(10))
                    .clipShape(M.shape(10))
                    pageDiffSection
                }
            }
        }
        .onChange(of: leftURL) { _, newLeft in
            activeLeftURL = newLeft
            activeLeftPassword = leftPassword
            jumpToPage(0)
        }
        .onChange(of: leftPassword) { _, newPw in
            if activeLeftURL == leftURL { activeLeftPassword = newPw }
        }
        .onChange(of: initialRightURL) { _, newRight in
            if rightURL == nil, let newRight {
                rightURL = newRight
                rightPassword = nil
                rightUnlockInput = ""
                rightNeedsUnlock = false
                jumpToPage(0)
            }
        }
        .task(id: compareTaskID) { await runComparison() }
    }
    private var controlsBar: some View {
        FlowChipLayout(spacing: 8, rowSpacing: 8) {
            Action("doc.badge.plus", L10n.t("pdfstudio.compare.choose", lang: lang), kind: .primary) {
                chooseComparisonPDF()
            }
            .disabled(isBusy)
            if rightURL != nil {
                Action("arrow.left.arrow.right", L10n.t("pdfstudio.compare.swap", lang: lang), kind: .soft) {
                    swapSides()
                }
                .disabled(isBusy)
            }
            Toggle(L10n.t("pdfstudio.compare.sync", lang: lang), isOn: $syncScrollEnabled)
                .font(M.Fonts.small).foregroundStyle(M.ink).toggleStyle(.checkbox)
            if let result = compareResult {
                Toggle(L10n.t("pdfstudio.compare.changed_only", lang: lang), isOn: $showChangedOnly)
                    .font(M.Fonts.small).foregroundStyle(M.ink).toggleStyle(.checkbox)
                    .disabled(result.changedPageIndices.isEmpty)
                HStack(spacing: 6) {
                    Action("chevron.left", L10n.t("pdfstudio.redact.prev_page", lang: lang), kind: .soft) {
                        jumpToPage(max(0, currentPageIndex - 1))
                    }
                    .disabled(currentPageIndex <= 0)
                    Text(L10n.tf("pdfstudio.redact.page_indicator", lang: lang, currentPageIndex + 1, max(1, result.totalPageSlots)))
                        .font(M.Fonts.small.monospacedDigit()).foregroundStyle(M.ink).lineLimit(1)
                    Action("chevron.right", L10n.t("pdfstudio.redact.next_page", lang: lang), kind: .soft) {
                        jumpToPage(min(max(0, result.totalPageSlots - 1), currentPageIndex + 1))
                    }
                    .disabled(currentPageIndex >= max(0, result.totalPageSlots - 1))
                }
                if result.hasDifferences {
                    Action("arrow.up.circle", L10n.t("pdfstudio.compare.prev_diff", lang: lang), kind: .soft) {
                        if let prev = result.previousChangedPage(before: currentPageIndex) { jumpToPage(prev) }
                    }
                    .disabled(result.previousChangedPage(before: currentPageIndex) == nil)
                    Action("arrow.down.circle", L10n.t("pdfstudio.compare.next_diff", lang: lang), kind: .soft) {
                        if let next = result.nextChangedPage(after: currentPageIndex) { jumpToPage(next) }
                    }
                    .disabled(result.nextChangedPage(after: currentPageIndex) == nil)
                }
            }
        }
    }
    private var rightUnlockBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("pdfstudio.compare.locked", lang: lang)).font(M.Fonts.small).foregroundStyle(M.warn)
            HStack(spacing: 8) {
                SecureField(L10n.t("pdfstudio.password.placeholder", lang: lang), text: $rightUnlockInput)
                    .textFieldStyle(.roundedBorder)
                Action("lock.open.fill", L10n.t("pdfstudio.action.unlock", lang: lang), kind: .primary) { unlockRightPDF() }
                    .disabled(rightUnlockInput.isEmpty)
            }
        }
        .padding(10)
        .background(M.warn.opacity(0.11), in: M.shape(9))
    }
    private var fileLabelsRow: some View {
        HStack(spacing: 10) {
            fileBadge(label: L10n.t("pdfstudio.compare.left", lang: lang), name: activeLeftURL.lastPathComponent)
            fileBadge(label: L10n.t("pdfstudio.compare.right", lang: lang), name: rightURL?.lastPathComponent ?? "-")
        }
    }
    private func fileBadge(label: String, name: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(M.Fonts.small).fontWeight(.semibold).foregroundStyle(M.sub)
            Text(name).font(M.Fonts.small).foregroundStyle(M.ink).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(M.over, in: M.shape(8))
    }
    @ViewBuilder
    private var pageDiffSection: some View {
        if isComparing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.t("pdfstudio.compare.loading", lang: lang)).font(M.Fonts.small).foregroundStyle(M.sub)
            }
            .padding(8)
        } else if compareResult != nil {
            VStack(alignment: .leading, spacing: 8) {
                if !displayedPages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(displayedPages) { page in
                                let selected = page.pageIndex == currentPageIndex
                                Button { jumpToPage(page.pageIndex) } label: {
                                    Text("\(page.pageNumber)")
                                        .font(M.Fonts.small.monospacedDigit())
                                        .fontWeight(selected ? .semibold : .regular)
                                        .foregroundStyle(selected ? .white : statusMeta(page.status).color)
                                        .padding(.horizontal, 9)
                                        .frame(height: 24)
                                        .background(selected ? M.primaryFill : statusBg(page.status), in: M.shape(7))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if let page = activePageResult {
                    HStack(spacing: 8) {
                        Text(L10n.tf("pdfstudio.compare.page_diff", lang: lang, page.pageNumber))
                            .font(M.Fonts.caption).fontWeight(.semibold).foregroundStyle(M.ink)
                        StatusPill(label: statusMeta(page.status).label, icon: statusMeta(page.status).icon, tone: statusMeta(page.status).tone)
                        Spacer()
                        if page.addedLineCount > 0 {
                            Text("+\(page.addedLineCount)").font(M.Fonts.mono(11)).fontWeight(.semibold)
                                .foregroundStyle(M.accent).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(M.accent.opacity(0.12), in: M.shape(5))
                        }
                        if page.removedLineCount > 0 {
                            Text("-\(page.removedLineCount)").font(M.Fonts.mono(11)).fontWeight(.semibold)
                                .foregroundStyle(M.danger).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(M.danger.opacity(0.12), in: M.shape(5))
                        }
                    }
                    if page.diffLines.isEmpty {
                        Text(L10n.t("pdfstudio.compare.no_text", lang: lang))
                            .font(M.Fonts.small).foregroundStyle(M.sub)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10).background(M.over, in: M.shape(9))
                    } else {
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(page.diffLines) { line in diffLineRow(line) }
                            }
                            .padding(8)
                        }
                        .frame(maxHeight: 220)
                        .background(M.over, in: M.shape(9))
                    }
                }
            }
        }
    }
    private func diffLineRow(_ line: PDFCompareDiffLine) -> some View {
        let prefix: String
        let textColor: Color
        let rowBg: Color
        switch line.kind {
        case .added: (prefix, textColor, rowBg) = ("+", M.accent, M.accent.opacity(0.11))
        case .removed: (prefix, textColor, rowBg) = ("-", M.danger, M.danger.opacity(0.11))
        case .unchanged: (prefix, textColor, rowBg) = (" ", M.sub, .clear)
        }
        return HStack(alignment: .top, spacing: 6) {
            Text(line.leftLineNumber.map(String.init) ?? "")
                .font(M.Fonts.mono(10).monospacedDigit()).foregroundStyle(M.sub.opacity(0.75)).frame(width: 26, alignment: .trailing)
            Text(line.rightLineNumber.map(String.init) ?? "")
                .font(M.Fonts.mono(10).monospacedDigit()).foregroundStyle(M.sub.opacity(0.75)).frame(width: 26, alignment: .trailing)
            Text(prefix).font(M.Fonts.mono(11)).fontWeight(.semibold).foregroundStyle(textColor).frame(width: 12)
            Text(line.text.isEmpty ? " " : line.text).font(M.Fonts.mono(11)).foregroundStyle(textColor)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(rowBg, in: M.shape(4))
    }
    private func chooseComparisonPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let picked = panel.url {
            rightURL = picked
            rightPassword = nil
            rightUnlockInput = ""
            rightNeedsUnlock = false
            jumpToPage(0)
        }
    }
    private func swapSides() {
        guard let currentRight = rightURL else { return }
        let (oldLeft, oldPw) = (activeLeftURL, activeLeftPassword)
        activeLeftURL = currentRight
        activeLeftPassword = rightPassword
        rightURL = oldLeft
        rightPassword = oldPw
        rightUnlockInput = ""
        rightNeedsUnlock = false
        jumpToPage(0)
    }
    private func unlockRightPDF() {
        guard let right = rightURL, !rightUnlockInput.isEmpty else { return }
        if let inspected = PDFStudioBroker.shared.inspect(url: right, password: rightUnlockInput), !inspected.isLocked {
            rightPassword = rightUnlockInput
            rightUnlockInput = ""
            rightNeedsUnlock = false
            compareError = ""
        } else {
            compareError = L10n.t("pdfstudio.toast.wrong_password", lang: lang)
        }
    }
    private func jumpToPage(_ index: Int) {
        currentPageIndex = index
        jumpRevision += 1
    }
    private func runComparison() async {
        guard let right = rightURL else {
            compareResult = nil
            compareError = ""
            return
        }
        let (left, leftPw, rightPw) = (activeLeftURL, activeLeftPassword, rightPassword)
        isComparing = true
        compareError = ""
        let outcome = await Task.detached(priority: .userInitiated) {
            PDFStudioBroker.shared.comparePDFs(leftURL: left, rightURL: right, leftPassword: leftPw, rightPassword: rightPw)
        }.value
        guard !Task.isCancelled else { return }
        isComparing = false
        switch outcome {
        case .success(let res):
            compareResult = res
            rightNeedsUnlock = false
            if currentPageIndex >= res.totalPageSlots { currentPageIndex = max(0, res.totalPageSlots - 1) }
        case .failure(let err):
            compareResult = nil
            switch err {
            case .passwordRequired(let name), .wrongPassword(let name):
                if name == right.lastPathComponent { rightNeedsUnlock = true }
                compareError = L10n.t("pdfstudio.error.password_required", lang: lang)
            case .fileNotFound(let name), .unreadableDocument(let name), .emptyDocument(let name), .writeFailed(let name):
                compareError = L10n.tf("pdfstudio.error.failed_generic", lang: lang, name)
            default:
                compareError = L10n.tf("pdfstudio.error.failed_generic", lang: lang, "-")
            }
        }
    }
    private func statusMeta(_ s: PDFComparePageStatus) -> (label: String, icon: String, tone: StatusPill.Tone, color: Color) {
        switch s {
        case .identical: return (L10n.t("pdfstudio.compare.same", lang: lang), "equal.circle.fill", .ok, M.ok)
        case .modified: return (L10n.t("pdfstudio.compare.modified", lang: lang), "pencil.circle.fill", .warn, M.warn)
        case .onlyInLeft: return (L10n.t("pdfstudio.compare.only_left", lang: lang), "minus.circle.fill", .danger, M.danger)
        case .onlyInRight: return (L10n.t("pdfstudio.compare.only_right", lang: lang), "plus.circle.fill", .accent, M.accent)
        }
    }
    private func statusBg(_ s: PDFComparePageStatus) -> Color {
        s == .identical ? M.over : statusMeta(s).color.opacity(0.14)
    }
}
private struct DualSynchronizedPDFView: NSViewRepresentable {
    let leftURL: URL
    let leftPassword: String?
    let rightURL: URL?
    let rightPassword: String?
    let syncScrollEnabled: Bool
    let requestedPageIndex: Int
    let jumpRevision: Int
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        let leftPDF = makeReadOnlyPDFView()
        let rightPDF = makeReadOnlyPDFView()
        stack.addArrangedSubview(leftPDF)
        stack.addArrangedSubview(rightPDF)
        context.coordinator.leftPDFView = leftPDF
        context.coordinator.rightPDFView = rightPDF
        context.coordinator.installScrollObservers()
        return stack
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        let coord = context.coordinator
        coord.syncScrollEnabled = syncScrollEnabled
        let leftKey = "\(leftURL.path)|\(leftPassword ?? "")"
        if coord.loadedLeftKey != leftKey {
            coord.loadedLeftKey = leftKey
            coord.leftPDFView?.document = loadReadOnly(url: leftURL, password: leftPassword)
            coord.installScrollObservers()
        }
        let rightKey = "\(rightURL?.path ?? "")|\(rightPassword ?? "")"
        if coord.loadedRightKey != rightKey {
            coord.loadedRightKey = rightKey
            coord.rightPDFView?.document = rightURL.flatMap { loadReadOnly(url: $0, password: rightPassword) }
            coord.installScrollObservers()
        }
        if coord.lastJumpRevision != jumpRevision {
            coord.lastJumpRevision = jumpRevision
            coord.jumpBoth(toPageIndex: requestedPageIndex)
        }
    }
    private func makeReadOnlyPDFView() -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.displaysPageBreaks = true
        view.backgroundColor = .clear
        view.acceptsDraggedFiles = false
        return view
    }
    private func loadReadOnly(url: URL, password: String?) -> PDFDocument? {
        guard let doc = PDFDocument(url: url) else { return nil }
        if doc.isLocked, let pw = password, !pw.isEmpty { _ = doc.unlock(withPassword: pw) }
        return doc.isLocked ? nil : doc
    }
    final class Coordinator: NSObject {
        weak var leftPDFView: PDFView?
        weak var rightPDFView: PDFView?
        var syncScrollEnabled: Bool = true
        var loadedLeftKey: String = ""
        var loadedRightKey: String = ""
        var lastJumpRevision: Int = -1
        private weak var leftClipView: NSClipView?
        private weak var rightClipView: NSClipView?
        private var isSyncingScroll: Bool = false
        deinit { NotificationCenter.default.removeObserver(self) }
        func installScrollObservers() {
            NotificationCenter.default.removeObserver(self)
            leftClipView = findScrollView(in: leftPDFView)?.contentView
            rightClipView = findScrollView(in: rightPDFView)?.contentView
            for clip in [leftClipView, rightClipView].compactMap({ $0 }) {
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(handleScroll(_:)), name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        func jumpBoth(toPageIndex pageIndex: Int) {
            isSyncingScroll = true
            defer { isSyncingScroll = false }
            for pdfView in [leftPDFView, rightPDFView].compactMap({ $0 }) {
                if let doc = pdfView.document, pageIndex >= 0, pageIndex < doc.pageCount, let page = doc.page(at: pageIndex) {
                    pdfView.go(to: page)
                }
            }
        }
        @objc private func handleScroll(_ notification: Notification) {
            guard syncScrollEnabled, !isSyncingScroll, let source = notification.object as? NSClipView else { return }
            let target: NSClipView? = source === leftClipView ? rightClipView : (source === rightClipView ? leftClipView : nil)
            guard let dest = target, let srcDoc = source.documentView, let dstDoc = dest.documentView else { return }
            let nextY = PDFCompareScrollSync.targetOffset(
                sourceOffset: source.bounds.origin.y, sourceContentHeight: srcDoc.bounds.height, sourceVisibleHeight: source.bounds.height,
                targetContentHeight: dstDoc.bounds.height, targetVisibleHeight: dest.bounds.height
            )
            isSyncingScroll = true
            defer { isSyncingScroll = false }
            var origin = dest.bounds.origin
            origin.y = nextY
            dest.scroll(to: origin)
            dest.enclosingScrollView?.reflectScrolledClipView(dest)
        }
        private func findScrollView(in view: NSView?) -> NSScrollView? {
            guard let view else { return nil }
            if let scroll = view as? NSScrollView { return scroll }
            for sub in view.subviews {
                if let found = findScrollView(in: sub) { return found }
            }
            return nil
        }
    }
}
