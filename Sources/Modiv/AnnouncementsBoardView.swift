import AppKit
import ModivCore
import SwiftUI

/// 타이틀바 종 아이콘 전용 — 대형 2패널 게시판(좌측 검색·필터·페이징 목록 + 우측 장문 체인지로그 전문 리더).
struct ModivAnnouncementsSheet: View {
    @ObservedObject var appState: ModivAppState
    let onDismiss: () -> Void

    enum SeverityFilter: String, CaseIterable, Identifiable {
        case all
        case release
        case info
        case event
        case warning

        var id: String { rawValue }
    }

    private let pageSize = 8

    @State private var searchQuery: String = ""
    @State private var filter: SeverityFilter = .all
    @State private var currentPage: Int = 1
    @State private var selectedID: String?
    @State private var hoveredRowID: String?
    @State private var copiedBody: Bool = false

    private var isKo: Bool { appState.lang == .ko }

    /// 고정글 우선, 최신순 유지 + 카테고리·검색 필터 적용 목록.
    private var filteredItems: [ModivAnnouncement] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = appState.announcements.filter { item in
            switch filter {
            case .all: break
            case .release: if item.severity != .release { return false }
            case .info: if item.severity != .info { return false }
            case .event: if item.severity != .event { return false }
            case .warning: if item.severity != .warning { return false }
            }
            guard !q.isEmpty else { return true }
            return item.titleKo.lowercased().contains(q)
                || item.titleEn.lowercased().contains(q)
                || item.bodyKo.lowercased().contains(q)
                || item.bodyEn.lowercased().contains(q)
                || (item.version?.lowercased().contains(q) ?? false)
                || item.publishedAt.lowercased().contains(q)
        }
        // 고정(pinned) 공지를 게시판 최상단에 배치
        let pinned = base.filter(\.pinned)
        let regular = base.filter { !$0.pinned }
        return pinned + regular
    }

    private var totalPages: Int {
        AnnouncementBoardPaginator.totalPages(itemCount: filteredItems.count, pageSize: pageSize)
    }

    private var safePage: Int {
        AnnouncementBoardPaginator.clampedPage(currentPage, itemCount: filteredItems.count, pageSize: pageSize)
    }

    private var pagedItems: [ModivAnnouncement] {
        AnnouncementBoardPaginator.slice(filteredItems, page: safePage, pageSize: pageSize)
    }

    private var selectedItem: ModivAnnouncement? {
        if let id = selectedID, let found = filteredItems.first(where: { $0.id == id }) {
            return found
        }
        return pagedItems.first ?? filteredItems.first
    }

    private var selectedIndexInFiltered: Int? {
        guard let item = selectedItem else { return nil }
        return filteredItems.firstIndex(where: { $0.id == item.id })
    }

    private var sheetWidth: CGFloat {
        min(940, max(720, appState.windowWidth - 80))
    }

    private var sheetHeight: CGFloat {
        min(660, max(520, appState.windowHeight - 80))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            filterStrip

            if filteredItems.isEmpty {
                emptyState
            } else {
                HStack(alignment: .top, spacing: 12) {
                    leftListPane
                        .frame(width: min(350, max(280, sheetWidth * 0.37)))

                    rightDetailPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .frame(width: sheetWidth, height: sheetHeight)
        .background(M.canvas)
        .onAppear {
            appState.refreshCommunityFeeds(checkUpdates: false)
            selectInitialIfNeeded()
        }
        .onChange(of: searchQuery) { _, _ in
            currentPage = 1
            selectFirstOnCurrentPage()
        }
        .onChange(of: filter) { _, _ in
            currentPage = 1
            selectFirstOnCurrentPage()
        }
        .onChange(of: appState.announcements) { _, _ in
            selectInitialIfNeeded()
        }
    }

    // MARK: - Top Header & Category Filter Strip

    private var headerBar: some View {
        HStack(spacing: 10) {
            Glyph("bell.badge.fill", 15)
                .foregroundStyle(M.accent)
                .frame(width: 34, height: 34)
                .background(M.accent.opacity(0.14), in: M.shape(10))

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 7) {
                    Text(appState.t("community.announcements"))
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(M.ink)
                    StatusPill(label: "\(appState.announcements.count)", tone: .neutral)
                    if appState.unreadAnnouncementCount > 0 {
                        StatusPill(label: L10n.tf("store.board.new_badge", lang: appState.lang, appState.unreadAnnouncementCount), tone: .accent)
                    }
                }
                Text("Modiv v\(ModivCommunityConfig.currentAppVersion) · \(appState.t("board.changelog"))")
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.sub)
            }

            Spacer(minLength: 8)

            // 인라인 검색 필드
            HStack(spacing: 6) {
                Glyph("magnifyingglass", 11.5).foregroundStyle(M.quiet)
                TextField(appState.t("board.search_placeholder"), text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(M.Fonts.label)
                    .foregroundStyle(M.ink)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Glyph("xmark.circle.fill", 11.5).foregroundStyle(M.quiet)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 220, height: 30)
            .background(M.card, in: Capsule())

            if appState.unreadAnnouncementCount > 0 {
                Action("checkmark.circle", appState.t("community.mark_all_read"), kind: .soft) {
                    appState.markAllAnnouncementsRead()
                }
            }
            Tool("arrow.clockwise", appState.t("common.refresh"), side: 28) {
                appState.refreshCommunityFeeds(checkUpdates: false, userInitiated: true)
            }
            Tool("xmark", appState.t("common.close"), side: 28) {
                onDismiss()
            }
        }
    }

    private var filterStrip: some View {
        HStack(spacing: 6) {
            ForEach(SeverityFilter.allCases) { item in
                let active = filter == item
                let count = countForFilter(item)
                Button {
                    filter = item
                } label: {
                    HStack(spacing: 5) {
                        Text(filterLabel(item))
                            .font(M.Fonts.caption)
                            .fontWeight(active ? .bold : .medium)
                        Text("\(count)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .opacity(active ? 0.9 : 0.65)
                    }
                    .foregroundStyle(active ? M.selectedInk : M.sub)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(active ? M.selectedRow : M.over, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            let range = AnnouncementBoardPaginator.itemRange(
                itemCount: filteredItems.count,
                page: safePage,
                pageSize: pageSize
            )
            if filteredItems.count > 0 {
                Text(L10n.tf("board.page_summary", lang: appState.lang, range.start, range.end, filteredItems.count))
                    .font(M.Fonts.mono(10.5))
                    .foregroundStyle(M.quiet)
            }
        }
    }

    // MARK: - Left Pane: Paginated Bulletin Board List

    private var leftListPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(pagedItems) { item in
                        boardListRow(item)
                    }
                }
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            paginationBar
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(M.over.opacity(0.75))
        }
        .background(M.card, in: M.shape(14))
        .clipShape(M.shape(14))
    }

    private func boardListRow(_ item: ModivAnnouncement) -> some View {
        let isSelected = selectedItem?.id == item.id
        let isUnread = !appState.readAnnouncementIDs.contains(item.id)
        let isHovered = hoveredRowID == item.id

        return Button {
            selectPost(item)
        } label: {
            HStack(spacing: 8) {
                Capsule()
                    .fill(M.accent)
                    .frame(width: 3, height: 34)
                    .opacity(isSelected ? 1 : 0)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        if isUnread {
                            Circle()
                                .fill(isSelected ? M.selectedInk : M.accent)
                                .frame(width: 6, height: 6)
                        }
                        if item.pinned {
                            Glyph("pin.fill", 9.5)
                                .foregroundStyle(isSelected ? M.selectedInk : M.warn)
                        }
                        Text(severityLabel(item.severity))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(isSelected ? M.selectedInk : severityTint(item.severity))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (isSelected ? M.selectedInk : severityTint(item.severity)).opacity(0.16),
                                in: Capsule()
                            )

                        if let ver = item.version, !ver.isEmpty {
                            Text(ver)
                                .font(M.Fonts.mono(10))
                                .foregroundStyle(isSelected ? M.selectedInk.opacity(0.9) : M.sub)
                        }

                        Spacer(minLength: 4)

                        Text(item.publishedAt)
                            .font(M.Fonts.mono(9.5))
                            .foregroundStyle(isSelected ? M.selectedInk.opacity(0.78) : M.quiet)
                    }

                    Text(item.title(isKo: isKo))
                        .font(M.Fonts.label)
                        .fontWeight(isSelected ? .bold : (isUnread ? .semibold : .medium))
                        .foregroundStyle(isSelected ? M.selectedInk : M.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? M.selectedRow : (isHovered ? M.hoverRow : Color.clear),
                in: M.shape(10)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hoveredRowID = item.id }
            else if hoveredRowID == item.id { hoveredRowID = nil }
        }
    }

    private var paginationBar: some View {
        let slots = AnnouncementBoardPaginator.visiblePageSlots(current: safePage, total: totalPages)
        return HStack(spacing: 4) {
            Button {
                goToPage(safePage - 1)
            } label: {
                Glyph("chevron.left", 10.5)
                    .foregroundStyle(safePage > 1 ? M.ink : M.quiet.opacity(0.45))
                    .frame(width: 26, height: 26)
                    .background(M.card, in: M.shape(7))
            }
            .buttonStyle(.plain)
            .disabled(safePage <= 1)
            .help(appState.t("board.prev_page"))

            Spacer(minLength: 2)

            ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                if let page = slot {
                    let active = page == safePage
                    Button {
                        goToPage(page)
                    } label: {
                        Text("\(page)")
                            .font(.system(size: 11, weight: active ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(active ? .white : M.sub)
                            .frame(minWidth: 26, minHeight: 26)
                            .background(active ? M.primaryFill : Color.clear, in: M.shape(7))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("...")
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.quiet)
                        .frame(width: 18)
                }
            }

            Spacer(minLength: 2)

            Button {
                goToPage(safePage + 1)
            } label: {
                Glyph("chevron.right", 10.5)
                    .foregroundStyle(safePage < totalPages ? M.ink : M.quiet.opacity(0.45))
                    .frame(width: 26, height: 26)
                    .background(M.card, in: M.shape(7))
            }
            .buttonStyle(.plain)
            .disabled(safePage >= totalPages)
            .help(appState.t("board.next_page"))
        }
    }

    // MARK: - Right Pane: Long-Form Detail & Changelog Reader

    private var rightDetailPane: some View {
        Group {
            if let item = selectedItem {
                VStack(alignment: .leading, spacing: 0) {
                    // 상세 상단 메타 · 이전/다음 글 이동 바
                    HStack(spacing: 7) {
                        StatusPill(
                            label: severityLabel(item.severity),
                            tone: item.severity == .warning ? .warn : (item.severity == .release ? .accent : .ok)
                        )
                        if let ver = item.version, !ver.isEmpty {
                            StatusPill(label: ver, tone: .neutral)
                        }
                        if item.pinned {
                            StatusPill(label: appState.t("board.pinned"), icon: "pin.fill", tone: .warn)
                        }
                        Text(item.publishedAt)
                            .font(M.Fonts.mono(10.5))
                            .foregroundStyle(M.quiet)

                        Spacer(minLength: 6)

                        if let idx = selectedIndexInFiltered {
                            Tool("chevron.up", appState.t("board.prev_post"), side: 26) {
                                if idx > 0 { stepToPost(at: idx - 1) }
                            }
                            .disabled(idx <= 0)
                            .opacity(idx <= 0 ? 0.4 : 1)

                            Tool("chevron.down", appState.t("board.next_post"), side: 26) {
                                if idx + 1 < filteredItems.count { stepToPost(at: idx + 1) }
                            }
                            .disabled(idx + 1 >= filteredItems.count)
                            .opacity(idx + 1 >= filteredItems.count ? 0.4 : 1)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 15)
                    .padding(.bottom, 10)

                    // 독립 스크롤 장문 본문 · 체인지로그 리더
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(item.title(isKo: isKo))
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(M.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)

                            RichNoticeBodyView(markdown: item.body(isKo: isKo))
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .padding(.bottom, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 하단 고정 액션 바
                    HStack(spacing: 8) {
                        if let label = item.actionLabel(isKo: isKo),
                           let urlStr = item.actionURL,
                           let url = URL(string: urlStr) {
                            Primary(title: label, icon: "arrow.up.right") {
                                NSWorkspace.shared.open(url)
                            }
                        }

                        Action(
                            copiedBody ? "checkmark" : "doc.on.doc",
                            copiedBody ? appState.t("common.copied") : appState.t("board.copy_body"),
                            kind: .soft
                        ) {
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString("\(item.title(isKo: isKo))\n\n\(item.body(isKo: isKo))", forType: .string)
                            copiedBody = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                copiedBody = false
                            }
                        }

                        Spacer()

                        if let idx = selectedIndexInFiltered {
                            Text("\(idx + 1) / \(filteredItems.count)")
                                .font(M.Fonts.mono(10.5))
                                .foregroundStyle(M.quiet)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(M.over.opacity(0.75))
                }
                .background(M.card, in: M.shape(14))
                .clipShape(M.shape(14))
            } else {
                VStack(spacing: 8) {
                    Glyph("doc.text.magnifyingglass", 24).foregroundStyle(M.quiet)
                    Text(appState.t("board.select_prompt"))
                        .font(M.Fonts.label)
                        .foregroundStyle(M.sub)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(M.card, in: M.shape(14))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Glyph("bell.slash", 28).foregroundStyle(M.quiet)
            Text(searchQuery.isEmpty && filter == .all
                 ? appState.t("announcements.empty")
                 : appState.t("board.no_results"))
                .font(M.Fonts.body)
                .foregroundStyle(M.sub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(M.card, in: M.shape(14))
    }

    // MARK: - Selection & Pagination Helpers

    private func selectInitialIfNeeded() {
        if let id = selectedID, filteredItems.contains(where: { $0.id == id }) {
            return
        }
        if let first = pagedItems.first {
            selectPost(first)
        }
    }

    private func selectFirstOnCurrentPage() {
        if let first = pagedItems.first {
            selectPost(first)
        } else {
            selectedID = nil
        }
    }

    private func selectPost(_ item: ModivAnnouncement) {
        selectedID = item.id
        copiedBody = false
        appState.markAnnouncementRead(item.id)
    }

    private func goToPage(_ target: Int) {
        let clamped = AnnouncementBoardPaginator.clampedPage(target, itemCount: filteredItems.count, pageSize: pageSize)
        guard clamped != currentPage else { return }
        currentPage = clamped
        selectFirstOnCurrentPage()
    }

    private func stepToPost(at index: Int) {
        guard filteredItems.indices.contains(index) else { return }
        let targetPage = (index / pageSize) + 1
        if targetPage != currentPage {
            currentPage = targetPage
        }
        selectPost(filteredItems[index])
    }

    private func countForFilter(_ f: SeverityFilter) -> Int {
        switch f {
        case .all: return appState.announcements.count
        case .release: return appState.announcements.filter { $0.severity == .release }.count
        case .info: return appState.announcements.filter { $0.severity == .info }.count
        case .event: return appState.announcements.filter { $0.severity == .event }.count
        case .warning: return appState.announcements.filter { $0.severity == .warning }.count
        }
    }

    private func filterLabel(_ f: SeverityFilter) -> String {
        switch f {
        case .all: return appState.t("common.all")
        case .release: return appState.t("board.changelog")
        case .info: return appState.t("community.sev_info")
        case .event: return appState.t("community.sev_event")
        case .warning: return appState.t("community.sev_warning")
        }
    }

    private func severityLabel(_ s: ModivAnnouncementSeverity) -> String {
        switch s {
        case .release: return appState.t("community.sev_release")
        case .warning: return appState.t("community.sev_warning")
        case .event: return appState.t("community.sev_event")
        case .info: return appState.t("community.sev_info")
        }
    }

    private func severityTint(_ s: ModivAnnouncementSeverity) -> Color {
        switch s {
        case .release: return M.accent
        case .warning: return M.warn
        case .event: return FlagshipPalette.indigo
        case .info: return M.ok
        }
    }
}

/// 장문 체인지로그 및 공지 전문(## 섹션 제목, - 불릿, 번호 목록, 일반 문단)을 깔끔하게 렌더링한다.
private struct RichNoticeBodyView: View {
    let markdown: String

    private enum Block: Identifiable {
        case heading(Int, String)
        case bullet(Int, String)
        case numbered(Int, String, String)
        case paragraph(Int, String)

        var id: Int {
            switch self {
            case .heading(let i, _), .bullet(let i, _), .numbered(let i, _, _), .paragraph(let i, _):
                return i
            }
        }
    }

    private var blocks: [Block] {
        var result: [Block] = []
        let lines = markdown.components(separatedBy: .newlines)
        for (idx, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("## ") {
                result.append(.heading(idx, String(line.dropFirst(3))))
            } else if line.hasPrefix("### ") {
                result.append(.heading(idx, String(line.dropFirst(4))))
            } else if line.hasPrefix("- ") || line.hasPrefix("• ") {
                result.append(.bullet(idx, String(line.dropFirst(2))))
            } else if let dotRange = line.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
                let prefix = String(line[..<dotRange.upperBound]).trimmingCharacters(in: .whitespaces)
                let body = String(line[dotRange.upperBound...])
                result.append(.numbered(idx, prefix, body))
            } else {
                result.append(.paragraph(idx, line))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case .heading(_, let title):
                    HStack(spacing: 7) {
                        Capsule()
                            .fill(M.accent)
                            .frame(width: 3, height: 14)
                        Text(title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(M.ink)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 2)

                case .bullet(_, let text):
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(M.accent.opacity(0.75))
                            .frame(width: 4.5, height: 4.5)
                            .padding(.top, 6.5)
                        Text(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(M.ink.opacity(0.9))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 4)

                case .numbered(_, let num, let text):
                    HStack(alignment: .top, spacing: 7) {
                        Text(num)
                            .font(M.Fonts.mono(11.5))
                            .fontWeight(.semibold)
                            .foregroundStyle(M.accent)
                            .frame(minWidth: 18, alignment: .trailing)
                            .padding(.top, 1)
                        Text(text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(M.ink.opacity(0.9))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 2)

                case .paragraph(_, let text):
                    Text(text)
                        .font(.system(size: 13))
                        .foregroundStyle(M.sub)
                        .lineSpacing(4.5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
