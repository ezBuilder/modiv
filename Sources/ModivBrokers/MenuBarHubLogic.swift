// Modiv — MenuBarHubLogic
//
// Interaction model inspiration acknowledged under MIT License:
// - Cloche (https://github.com/Khizarshah01/cloche, MIT): dual Pane/Deck interaction
//   concepts, keyboard navigation, and tray ordering/promotion flows.
// Re-architected from scratch as pure, deterministic, unit-testable Swift value logic
// with read-only Privacy (no OS security indicator suppression), Korean Choseong +
// English initials icon search, and full Light/Dark borderless presentation support.

import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Style & Suit Models

/// Display mode for the floating Menu Bar Hub.
public enum MenuBarHubStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case pane
    case deck

    public var id: String { rawValue }
}

/// Six hub domains mapped directly to number keys `1` through `6`.
/// Uses read-only `.privacy` instead of any OS alert suppression surface.
public enum MenuBarHubSuit: Int, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case icons = 1
    case memory = 2
    case cpu = 3
    case storage = 4
    case network = 5
    case privacy = 6

    public var id: Int { rawValue }

    /// Keyboard shortcut number (`1...6`).
    public var shortcutNumber: Int { rawValue }

    public static func from(shortcutNumber: Int) -> MenuBarHubSuit? {
        MenuBarHubSuit(rawValue: shortcutNumber)
    }

    /// SF Symbol name for borderless system iconography (zero emojis).
    public var symbolName: String {
        switch self {
        case .icons: return "menubar.rectangle"
        case .memory: return "memorychip"
        case .cpu: return "cpu"
        case .storage: return "internaldrive"
        case .network: return "network"
        case .privacy: return "hand.raised.fill"
        }
    }

    /// Default English title fallback.
    public var defaultTitle: String {
        switch self {
        case .icons: return "Icons"
        case .memory: return "Memory"
        case .cpu: return "CPU"
        case .storage: return "Storage"
        case .network: return "Network"
        case .privacy: return "Privacy"
        }
    }

    /// Ordered focus ring for Pane mode (`nil` represents the bento overview).
    public static let paneFocusRing: [MenuBarHubSuit?] = [
        nil, .memory, .cpu, .storage, .network, .privacy
    ]
}

// MARK: - Keyboard Actions & Results

public enum MenuBarHubDirection: String, Equatable, Sendable {
    case left
    case right
    case up
    case down
}

public enum MenuBarHubKeyAction: Equatable, Sendable {
    case number(Int)
    case tab(reverse: Bool)
    case space
    case escape
    case arrow(MenuBarHubDirection)
    case typeCharacter(String)
    case backspace
    case submit
}

public enum MenuBarHubCommandResult: Equatable, Sendable {
    case handled
    case requestClose
    case activateSelectedIcon
    case ignored
}

// MARK: - Hub Icon Item

/// Lightweight representation of a menu bar app entry shown in the hub icon tray.
public struct MenuBarHubIconItem: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public let bundleID: String
    public let name: String
    public let pid: Int32
    public let isHidden: Bool
    public let isSystemHost: Bool
    public let axIndex: Int

    public init(
        id: String? = nil,
        bundleID: String,
        name: String,
        pid: Int32 = 0,
        isHidden: Bool = true,
        isSystemHost: Bool = false,
        axIndex: Int = 0
    ) {
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = id ?? (trimmedBundle.isEmpty ? "pid:\(pid):\(axIndex)" : trimmedBundle)
        self.bundleID = trimmedBundle
        self.name = name
        self.pid = pid
        self.isHidden = isHidden
        self.isSystemHost = isSystemHost
        self.axIndex = max(0, axIndex)
    }

    public init(entry: MenuBarIconEntry, axIndex: Int = 0) {
        let displayName = entry.ownerName.isEmpty
            ? (entry.title.isEmpty ? entry.bundleID : entry.title)
            : entry.ownerName
        self.init(
            id: entry.bundleID.isEmpty ? "entry:\(entry.id)" : entry.bundleID,
            bundleID: entry.bundleID,
            name: displayName,
            pid: entry.ownerPID,
            isHidden: entry.isHiddenBehindNotch || entry.section != .visible,
            isSystemHost: entry.isSystemHost,
            axIndex: axIndex
        )
    }
}

// MARK: - Multilingual Icon Search (English Substring, Initials, Korean Choseong)

public enum MenuBarHubSearch {
    private static let choseongTable: [Character] = [
        "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ",
        "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"
    ]

    private static let choseongSet: Set<Character> = Set(choseongTable)

    /// Extracts Hangul Choseong (initial consonants) for all Hangul syllables in `text`,
    /// preserving standalone compatibility Choseong jamo and stripping spaces when `stripSpaces` is true.
    public static func hangulChoseong(of text: String, stripSpaces: Bool = true) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        for ch in text {
            if stripSpaces && ch.isWhitespace {
                continue
            }
            if choseongSet.contains(ch) {
                result.append(ch)
                continue
            }
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else {
                result.append(ch)
                continue
            }
            let value = scalar.value
            if value >= 0xAC00 && value <= 0xD7A3 {
                let index = Int((value - 0xAC00) / 588)
                if choseongTable.indices.contains(index) {
                    result.append(choseongTable[index])
                }
            } else {
                result.append(ch)
            }
        }
        return result
    }

    /// Returns true if the query (excluding whitespace) is composed exclusively of Korean Choseong characters.
    public static func isHangulChoseongQuery(_ query: String) -> Bool {
        let compact = query.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return false }
        return compact.allSatisfy { choseongSet.contains($0) }
    }

    /// Extracts lowercase English word initials, supporting whitespace/delimiter separation
    /// and CamelCase word boundaries (e.g. `"Activity Monitor"` -> `"am"`, `"Visual Studio Code"` -> `"vsc"`).
    public static func englishInitials(of text: String) -> String {
        var initials = String()
        var expectStart = true
        var previousWasLowercase = false

        for ch in text {
            if ch.isLetter || ch.isNumber {
                if expectStart || (ch.isUppercase && previousWasLowercase) {
                    initials.append(contentsOf: ch.lowercased())
                    expectStart = false
                }
                previousWasLowercase = ch.isLowercase
            } else {
                expectStart = true
                previousWasLowercase = false
            }
        }
        return initials
    }

    /// Returns a match rank (lower is better), or `nil` if `query` does not match.
    /// Rank 0: prefix match; Rank 1: substring match; Rank 2: initials/choseong match.
    public static func matchRank(name: String, bundleID: String = "", query: String) -> Int? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        let foldedQuery = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let foldedName = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        let foldedBundle = bundleID.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)

        if foldedName.hasPrefix(foldedQuery) {
            return 0
        }
        if foldedName.contains(foldedQuery) {
            return 1
        }

        // Korean Choseong search (e.g. "ㅋㄹ" -> "크롬", "구글 크롬")
        if isHangulChoseongQuery(trimmed) {
            let compactQuery = trimmed.filter { !$0.isWhitespace }
            let candidateChoseong = hangulChoseong(of: name, stripSpaces: true)
            if candidateChoseong.contains(compactQuery) {
                return 2
            }
        }

        // English word initials search (e.g. "am" -> "Activity Monitor")
        let compactQuery = foldedQuery.filter { !$0.isWhitespace }
        if !compactQuery.isEmpty {
            let initials = englishInitials(of: name)
            if initials.hasPrefix(compactQuery) || initials.contains(compactQuery) {
                return 2
            }
        }

        // Bundle ID fallback: require dotted query or last component match (>= 3 chars) to avoid noisy "com."/"example" hits.
        if !foldedBundle.isEmpty {
            if foldedQuery.contains("."), foldedBundle.contains(foldedQuery) {
                return 3
            }
            if foldedQuery.count >= 3,
               let lastComponent = foldedBundle.split(separator: ".").last,
               lastComponent.contains(foldedQuery) {
                return 3
            }
        }

        return nil
    }

    /// Convenience boolean match check.
    public static func matches(name: String, bundleID: String = "", query: String) -> Bool {
        matchRank(name: name, bundleID: bundleID, query: query) != nil
    }

    /// Filters and stably ranks icon items matching `query`.
    public static func filter(_ items: [MenuBarHubIconItem], query: String) -> [MenuBarHubIconItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }

        let ranked: [(item: MenuBarHubIconItem, rank: Int, originalIndex: Int)] = items.enumerated().compactMap { idx, item in
            guard let rank = matchRank(name: item.name, bundleID: item.bundleID, query: trimmed) else {
                return nil
            }
            return (item, rank, idx)
        }
        return ranked
            .sorted { lhs, rhs in
                lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.originalIndex < rhs.originalIndex
            }
            .map(\.item)
    }
}

// MARK: - Deck Flick / Swipe Gesture Evaluation

public enum MenuBarHubDeckSwipeOutcome: Equatable, Sendable {
    case nextCard
    case previousCard
    case spread
    case collapseOrDismiss
    case cancel
}

public enum MenuBarHubDeckGestureEvaluator {
    /// Evaluates drag translation and predicted throw end-point for Deck cards.
    /// Supports horizontal swipe/flick to cycle cards, downward pull to spread,
    /// and upward throw to collapse spread or dismiss the floating hub.
    public static func evaluate(
        translationWidth: Double,
        translationHeight: Double,
        predictedWidth: Double,
        predictedHeight: Double
    ) -> MenuBarHubDeckSwipeOutcome {
        let effectiveX = abs(predictedWidth) > abs(translationWidth) * 1.15 ? predictedWidth : translationWidth
        let effectiveY = abs(predictedHeight) > abs(translationHeight) * 1.15 ? predictedHeight : translationHeight

        if abs(effectiveX) >= abs(effectiveY) {
            if effectiveX <= -54 { return .nextCard }
            if effectiveX >= 54 { return .previousCard }
            return .cancel
        } else {
            if effectiveY >= 64 { return .spread }
            if effectiveY <= -68 { return .collapseOrDismiss }
            return .cancel
        }
    }

    #if canImport(CoreGraphics)
    public static func evaluate(
        translation: CGSize,
        predictedEndTranslation: CGSize
    ) -> MenuBarHubDeckSwipeOutcome {
        evaluate(
            translationWidth: Double(translation.width),
            translationHeight: Double(translation.height),
            predictedWidth: Double(predictedEndTranslation.width),
            predictedHeight: Double(predictedEndTranslation.height)
        )
    }
    #endif
}

// MARK: - Hub State Machine

public struct MenuBarHubState: Equatable, Sendable, Codable {
    public var style: MenuBarHubStyle
    public var focusedSuit: MenuBarHubSuit?
    public var cardOrder: [MenuBarHubSuit]
    public var isSpread: Bool
    public var isDockCollapsed: Bool
    public var query: String
    public var selectedIconIndex: Int
    public var orderedBundleIDs: [String]
    public var promotedBundleIDs: Set<String>

    public init(
        style: MenuBarHubStyle = .pane,
        focusedSuit: MenuBarHubSuit? = nil,
        cardOrder: [MenuBarHubSuit] = MenuBarHubSuit.allCases,
        isSpread: Bool = false,
        isDockCollapsed: Bool = false,
        query: String = "",
        selectedIconIndex: Int = 0,
        orderedBundleIDs: [String] = [],
        promotedBundleIDs: Set<String> = []
    ) {
        self.style = style
        self.focusedSuit = (focusedSuit == .icons) ? nil : focusedSuit
        self.cardOrder = Self.normalizedCardOrder(cardOrder)
        self.isSpread = isSpread
        self.isDockCollapsed = isDockCollapsed
        self.query = query
        self.selectedIconIndex = max(0, selectedIconIndex)
        self.orderedBundleIDs = orderedBundleIDs
        self.promotedBundleIDs = promotedBundleIDs
    }

    public mutating func toggleDockCollapsed() {
        isDockCollapsed.toggle()
    }

    /// The frontmost card in Deck mode.
    public var frontSuit: MenuBarHubSuit {
        cardOrder.first ?? .icons
    }

    /// Normalizes any supplied card order so all 6 suits appear exactly once.
    private static func normalizedCardOrder(_ raw: [MenuBarHubSuit]) -> [MenuBarHubSuit] {
        var seen = Set<MenuBarHubSuit>()
        var result: [MenuBarHubSuit] = []
        for suit in raw where seen.insert(suit).inserted {
            result.append(suit)
        }
        for suit in MenuBarHubSuit.allCases where seen.insert(suit).inserted {
            result.append(suit)
        }
        return result
    }

    /// Switches between `.pane` (default) and `.deck`, preserving domain context.
    public mutating func setStyle(_ newStyle: MenuBarHubStyle) {
        guard style != newStyle else { return }
        style = newStyle
        if newStyle == .deck {
            if let focused = focusedSuit {
                bringCardToFront(focused)
            }
            isSpread = false
        } else {
            isSpread = false
            if frontSuit != .icons {
                focusedSuit = frontSuit
            }
        }
    }

    /// Selects a suit directly (used by number keys `1~6` and tile/tab clicks).
    public mutating func selectSuit(_ suit: MenuBarHubSuit) {
        switch style {
        case .pane:
            focusedSuit = (suit == .icons) ? nil : suit
        case .deck:
            bringCardToFront(suit)
            isSpread = false
        }
    }

    /// Moves `suit` to the front of `cardOrder` while preserving the relative order of the remaining cards.
    public mutating func bringCardToFront(_ suit: MenuBarHubSuit) {
        guard let idx = cardOrder.firstIndex(of: suit) else { return }
        if idx == 0 { return }
        let card = cardOrder.remove(at: idx)
        cardOrder.insert(card, at: 0)
    }

    /// Rotates `cardOrder` by one step forward (`reverse == false`) or backward (`reverse == true`).
    public mutating func cycleDeck(reverse: Bool) {
        guard cardOrder.count > 1 else { return }
        if reverse {
            let last = cardOrder.removeLast()
            cardOrder.insert(last, at: 0)
        } else {
            let first = cardOrder.removeFirst()
            cardOrder.append(first)
        }
        isSpread = false
    }

    /// Cycles Pane focus across `[nil, .memory, .cpu, .storage, .network, .privacy]`.
    public mutating func cyclePaneFocus(reverse: Bool) {
        let ring = MenuBarHubSuit.paneFocusRing
        let currentIndex = ring.firstIndex(of: focusedSuit) ?? 0
        let step = reverse ? -1 : 1
        let nextIndex = (currentIndex + step + ring.count) % ring.count
        focusedSuit = ring[nextIndex]
    }

    /// Processes a keyboard action and updates state deterministically.
    @discardableResult
    public mutating func handleKeyAction(
        _ action: MenuBarHubKeyAction,
        visibleIconCount: Int = 0
    ) -> MenuBarHubCommandResult {
        switch action {
        case .number(let n):
            guard let suit = MenuBarHubSuit.from(shortcutNumber: n) else {
                return .ignored
            }
            selectSuit(suit)
            return .handled

        case .tab(let reverse):
            switch style {
            case .pane:
                cyclePaneFocus(reverse: reverse)
            case .deck:
                cycleDeck(reverse: reverse)
            }
            return .handled

        case .space:
            switch style {
            case .deck:
                isSpread.toggle()
                return .handled
            case .pane:
                if focusedSuit != nil {
                    focusedSuit = nil
                    return .handled
                }
                return .ignored
            }

        case .escape:
            // Stage 1: clear active search query first.
            if !query.isEmpty {
                query = ""
                selectedIconIndex = 0
                return .handled
            }
            // Stage 2: collapse Deck spread or clear Pane focused tile.
            if style == .deck && isSpread {
                isSpread = false
                return .handled
            }
            if style == .pane && focusedSuit != nil {
                focusedSuit = nil
                return .handled
            }
            // Stage 3: request panel close.
            return .requestClose

        case .arrow(let direction):
            let iconTrayActive = !query.isEmpty
                || (style == .pane && focusedSuit == nil)
                || (style == .deck && !isSpread && frontSuit == .icons)

            if iconTrayActive && visibleIconCount > 0 {
                switch direction {
                case .right, .down:
                    selectedIconIndex = (selectedIconIndex + 1) % visibleIconCount
                case .left, .up:
                    selectedIconIndex = (selectedIconIndex - 1 + visibleIconCount) % visibleIconCount
                }
                return .handled
            }

            switch direction {
            case .right, .down:
                return handleKeyAction(.tab(reverse: false), visibleIconCount: visibleIconCount)
            case .left, .up:
                return handleKeyAction(.tab(reverse: true), visibleIconCount: visibleIconCount)
            }

        case .typeCharacter(let text):
            let filtered = text.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { $0.value < 0x20 }) }
            guard !filtered.isEmpty else { return .ignored }
            query.append(contentsOf: filtered)
            selectedIconIndex = 0
            switch style {
            case .pane:
                focusedSuit = nil
            case .deck:
                bringCardToFront(.icons)
                isSpread = false
            }
            return .handled

        case .backspace:
            guard !query.isEmpty else { return .ignored }
            query.removeLast()
            selectedIconIndex = 0
            return .handled

        case .submit:
            guard visibleIconCount > 0 else { return .ignored }
            clampSelectedIconIndex(visibleCount: visibleIconCount)
            return .activateSelectedIcon
        }
    }

    // MARK: - Icon Ordering & Menu Bar Promotion

    /// Synchronizes `orderedBundleIDs` with currently available items while preserving user order.
    public mutating func syncOrderedBundleIDs(with items: [MenuBarHubIconItem]) {
        let activeIDs = items.map(\.id)
        let activeSet = Set(activeIDs)
        var next = orderedBundleIDs.filter { activeSet.contains($0) && !promotedBundleIDs.contains($0) }
        var seen = Set(next)
        for id in activeIDs where !promotedBundleIDs.contains(id) && seen.insert(id).inserted {
            next.append(id)
        }
        orderedBundleIDs = next
    }

    /// Returns items arranged by `orderedBundleIDs` (excluding promoted items) and filtered by `query`.
    public func orderedAndFilteredIcons(from items: [MenuBarHubIconItem]) -> [MenuBarHubIconItem] {
        let available = items.filter { !promotedBundleIDs.contains($0.id) && !promotedBundleIDs.contains($0.bundleID) }
        let orderLookup = Dictionary(uniqueKeysWithValues: orderedBundleIDs.enumerated().map { ($0.element, $0.offset) })
        let ordered = available.enumerated().sorted { lhs, rhs in
            let lOrder = orderLookup[lhs.element.id] ?? orderLookup[lhs.element.bundleID] ?? (orderedBundleIDs.count + lhs.offset)
            let rOrder = orderLookup[rhs.element.id] ?? orderLookup[rhs.element.bundleID] ?? (orderedBundleIDs.count + rhs.offset)
            return lOrder < rOrder
        }.map(\.element)

        return MenuBarHubSearch.filter(ordered, query: query)
    }

    /// Moves an icon in `orderedBundleIDs` from `sourceIndex` to `destinationIndex` (bounds-safe).
    public mutating func reorderIcon(from sourceIndex: Int, to destinationIndex: Int) {
        guard orderedBundleIDs.indices.contains(sourceIndex),
              !orderedBundleIDs.isEmpty else {
            return
        }
        let clampedDestination = max(0, min(orderedBundleIDs.count - 1, destinationIndex))
        guard sourceIndex != clampedDestination else { return }
        let moved = orderedBundleIDs.remove(at: sourceIndex)
        orderedBundleIDs.insert(moved, at: clampedDestination)
    }

    /// Moves a specific `bundleID` to `destinationIndex` in `orderedBundleIDs`.
    public mutating func reorderIcon(bundleID: String, to destinationIndex: Int) {
        guard let sourceIndex = orderedBundleIDs.firstIndex(of: bundleID) else { return }
        reorderIcon(from: sourceIndex, to: destinationIndex)
    }

    /// Promotes an icon back to the visible system menu bar, removing it from tray order.
    @discardableResult
    public mutating func promoteToMenuBar(bundleID: String) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let wasOrdered = orderedBundleIDs.contains(trimmed)
        orderedBundleIDs.removeAll { $0 == trimmed }
        let inserted = promotedBundleIDs.insert(trimmed).inserted
        clampSelectedIconIndex(visibleCount: orderedBundleIDs.count)
        return wasOrdered || inserted
    }

    /// Clamps `selectedIconIndex` within `[0, max(0, visibleCount - 1)]`.
    public mutating func clampSelectedIconIndex(visibleCount: Int) {
        if visibleCount <= 0 {
            selectedIconIndex = 0
        } else {
            selectedIconIndex = max(0, min(visibleCount - 1, selectedIconIndex))
        }
    }
}

// MARK: - Status Bar Popover Filter, Prioritization & Keyboard Navigation

public enum MenuBarPopoverModuleBadge: String, Equatable, Sendable {
    case none
    case pinned
    case recent
}

public struct MenuBarPopoverSearchEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let keywords: String

    public init(id: String, title: String, keywords: String = "") {
        self.id = id
        self.title = title
        self.keywords = keywords
    }
}

public enum MenuBarPopoverLogic {
    /// Returns true if `entry` matches `query` via Korean Choseong, English initials, or substring.
    public static func matches(_ entry: MenuBarPopoverSearchEntry, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if MenuBarHubSearch.matches(name: entry.title, bundleID: entry.id, query: trimmed) {
            return true
        }
        if !entry.keywords.isEmpty,
           MenuBarHubSearch.matches(name: entry.keywords, bundleID: "", query: trimmed) {
            return true
        }
        return false
    }

    /// Moves keyboard selection index by `delta` (`+1` down, `-1` up) across `count` visible items.
    /// Wraps around at boundaries so keyboard-only operation feels seamless.
    public static func moveSelection(current: Int?, delta: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let current else {
            return delta >= 0 ? 0 : (count - 1)
        }
        let next = (current + delta) % count
        return next < 0 ? (next + count) : next
    }

    /// Prioritizes module IDs: pinned first, then recent/active, then favorites, then remaining order.
    public static func prioritizeModuleIDs(
        allIDs: [String],
        pinnedIDs: [String],
        recentID: String?,
        favoriteIDs: Set<String>
    ) -> [(id: String, badge: MenuBarPopoverModuleBadge)] {
        let pinnedSet = Set(pinnedIDs)
        var seen = Set<String>()
        var result: [(id: String, badge: MenuBarPopoverModuleBadge)] = []

        for id in pinnedIDs where allIDs.contains(id) && seen.insert(id).inserted {
            result.append((id, .pinned))
        }
        if let recentID, !recentID.isEmpty, allIDs.contains(recentID), seen.insert(recentID).inserted {
            result.append((recentID, .recent))
        }
        for id in allIDs where favoriteIDs.contains(id) && !pinnedSet.contains(id) && seen.insert(id).inserted {
            result.append((id, .none))
        }
        for id in allIDs where seen.insert(id).inserted {
            result.append((id, .none))
        }
        return result
    }
}
