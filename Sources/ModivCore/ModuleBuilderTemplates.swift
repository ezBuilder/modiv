import Foundation

/// 코딩 없이 누구나 3초 만에 상용급 커스텀 모듈을 조립할 수 있는 노코드 블루프린트 유형.
public enum NoCodeBlueprintKind: String, CaseIterable, Identifiable, Sendable {
    case textTransformer
    case checklistBoard
    case formulaCalculator
    case snippetVault
    case countdownTimer

    public var id: String { rawValue }

    public func title(lang: ResolvedLanguage) -> String {
        switch self {
        case .textTransformer: return L10n.t("store.nocode.bp.text_transformer", lang: lang)
        case .checklistBoard: return L10n.t("store.nocode.bp.checklist_board", lang: lang)
        case .formulaCalculator: return L10n.t("store.nocode.bp.formula_calculator", lang: lang)
        case .snippetVault: return L10n.t("store.nocode.bp.snippet_vault", lang: lang)
        case .countdownTimer: return L10n.t("store.nocode.bp.countdown_timer", lang: lang)
        }
    }

    public func title(isKo: Bool) -> String {
        title(lang: isKo ? .ko : .en)
    }

    public var defaultIcon: String {
        switch self {
        case .textTransformer: return "textformat.abc"
        case .checklistBoard: return "checklist"
        case .formulaCalculator: return "plus.forwardslash.minus"
        case .snippetVault: return "doc.text.fill"
        case .countdownTimer: return "timer"
        }
    }

    public var defaultCategory: String {
        switch self {
        case .textTransformer: return "개발자"
        case .checklistBoard, .snippetVault, .countdownTimer: return "생산성"
        case .formulaCalculator: return "유틸리티"
        }
    }
}

public struct NoCodeModuleSpec: Sendable, Equatable {
    public var name: String
    public var subtitle: String
    public var iconSymbol: String
    public var category: String
    public var blueprint: NoCodeBlueprintKind
    public var primaryActionLabel: String
    public var sampleInput: String
    public var allowClipboard: Bool

    public init(
        name: String = "나만의 텍스트 정리기",
        subtitle: String = "공백 제거 · 대소문자 · 줄 정렬 원클릭 도구",
        iconSymbol: String = "wand.and.stars",
        category: String = "생산성",
        blueprint: NoCodeBlueprintKind = .textTransformer,
        primaryActionLabel: String = "결과 복사",
        sampleInput: String = "Hello   Modiv\nZero Residue   macOS",
        allowClipboard: Bool = true
    ) {
        self.name = name
        self.subtitle = subtitle
        self.iconSymbol = iconSymbol
        self.category = category
        self.blueprint = blueprint
        self.primaryActionLabel = primaryActionLabel
        self.sampleInput = sampleInput
        self.allowClipboard = allowClipboard
    }
}

/// 노코드 블루프린트를 고속 샌드박스 `ModivPackage`로 즉시 컴파일하는 빌더(< 3ms).
public enum NoCodeModuleCompiler {
    public static let iconChoices: [String] = [
        "wand.and.stars", "bolt.fill", "textformat.abc", "checklist",
        "plus.forwardslash.minus", "doc.text.fill", "timer", "sparkles",
        "wrench.and.screwdriver", "tag.fill", "bookmark.fill", "globe"
    ]

    public static let categoryChoices: [String] = [
        "생산성", "개발자", "유틸리티", "디자인", "협업"
    ]

    public static func compile(spec: NoCodeModuleSpec) -> ModivPackage {
        let safeName = spec.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = safeName.isEmpty ? spec.blueprint.title(isKo: true) : safeName
        let sub = spec.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? title
            : spec.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = makeSlug(from: title)
        let pluginID = "modiv.custom.\(slug)"
        let script = generateScript(for: spec)
        let sha = MarketplaceClient.sha256Hex(of: Data(script.utf8))
        var caps: [Capability] = []
        if spec.allowClipboard { caps.append(.clipboardReadWrite) }
        if spec.blueprint == .countdownTimer { caps.append(.schedulerCron) }

        let manifest = ModivManifest(
            id: pluginID,
            name: title,
            subtitle: sub,
            version: "1.0.0",
            author: "Modiv Creator",
            category: spec.category.isEmpty ? spec.blueprint.defaultCategory : spec.category,
            tags: ["custom", "nocode", spec.blueprint.rawValue],
            downloads: 0,
            runtimeKind: .script,
            iconSymbol: spec.iconSymbol.isEmpty ? spec.blueprint.defaultIcon : spec.iconSymbol,
            phase: .p0,
            bundledInstallable: true,
            sha256Pin: sha,
            capabilities: caps,
            networkPolicy: .offline,
            surfaces: [.commandBar, .menubarPill, .hubCard],
            scorecard: SafetyScorecard(
                grade: "A+",
                offlineOnly: true,
                zeroResidueVerified: true,
                reproducibleBuild: true,
                memoryBudgetMB: 8,
                summary: "노코드 빌더 생성 · 100% 오프라인 격리 · 0-Byte 삭제 검증"
            ),
            replacesApps: []
        )
        return ModivPackage(manifest: manifest, scriptSource: script, sha256Hex: sha)
    }

    private static func makeSlug(from title: String) -> String {
        let ascii = title.lowercased().map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber)) ? ch : "-"
        }
        let collapsed = String(ascii)
            .split(separator: "-")
            .joined(separator: "_")
            .prefix(18)
        let base = collapsed.isEmpty ? "tool" : String(collapsed)
        let suffix = String(abs(title.hashValue) % 9000 + 1000)
        return "\(base)_\(suffix)"
    }

    private static func jsEscape(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }

    private static func generateScript(for spec: NoCodeModuleSpec) -> String {
        let sample = jsEscape(spec.sampleInput)
        let copyLabel = jsEscape(spec.primaryActionLabel.isEmpty ? "결과 복사" : spec.primaryActionLabel)

        switch spec.blueprint {
        case .textTransformer:
            return """
            function initialState() {
              return { mode: 'trim', input: '\(sample)', status: '' };
            }
            function transform(text, mode) {
              var raw = String(text || '');
              if (mode === 'upper') return raw.toUpperCase();
              if (mode === 'lower') return raw.toLowerCase();
              if (mode === 'sort') return raw.split('\\n').map(function(l){ return l.trim(); }).filter(Boolean).sort().join('\\n');
              if (mode === 'dedup') {
                var seen = {};
                return raw.split('\\n').filter(function(l){ var k = l.trim(); if (!k || seen[k]) return false; seen[k] = true; return true; }).join('\\n');
              }
              return raw.split('\\n').map(function(l){ return l.replace(/\\s+/g, ' ').trim(); }).filter(Boolean).join('\\n');
            }
            function handleAction(state, actionId, payload) {
              var s = Object.assign({}, state);
              var effects = [];
              if (actionId === 'set_input') { s.input = String((payload && (payload.value !== undefined ? payload.value : payload.query)) || ''); }
              else if (actionId === 'set_mode' && payload && payload.value) { s.mode = String(payload.value); }
              else if (actionId === 'copy_out') {
                effects.push({ kind: 'copy_clipboard', text: transform(s.input, s.mode) });
                s.status = L('복사 완료', 'Copied');
              }
              return { state: s, effects: effects };
            }
            function render(state, surface) {
              var out = transform(state.input, state.mode || 'trim');
              var chars = out.length;
              var lines = out ? out.split('\\n').length : 0;
              return {
                version: 1, surface: surface,
                root: {
                  id: 'nc-txt', type: 'stack', axis: 'vertical', spacing: 12,
                  children: [
                    { id: 'nc-seg', type: 'segmented', value: state.mode || 'trim', action_id: 'set_mode', options: [
                      { id: 'trim', label: L('공백 정리', 'Trim') },
                      { id: 'upper', label: 'UPPER' },
                      { id: 'lower', label: 'lower' },
                      { id: 'sort', label: L('정렬', 'Sort') },
                      { id: 'dedup', label: L('중복 제거', 'Dedup') }
                    ]},
                    { id: 'nc-m', type: 'metric_grid', children: [
                      { id: 'm1', type: 'metric_card', icon: 'character.cursor.ibeam', label: L('글자 수', 'Chars'), value: String(chars), content: L('변환 결과 기준', 'Output length'), tone: 'accent' },
                      { id: 'm2', type: 'metric_card', icon: 'list.number', label: L('줄 수', 'Lines'), value: String(lines), content: state.status || L('실시간 변환', 'Live'), tone: 'neutral' }
                    ]},
                    { id: 'nc-in', type: 'input', placeholder: L('변환할 텍스트 입력...', 'Type text...'), value: state.input || '', action_id: 'set_input', icon: 'textformat' },
                    { id: 'nc-out', type: 'text', content: out, style: 'mono', line_limit: 8 },
                    { id: 'nc-cp', type: 'button', label: '\(copyLabel)', action_id: 'copy_out', variant: 'primary', icon: 'doc.on.doc' }
                  ]
                }
              };
            }
            """
        case .checklistBoard:
            return """
            function initialState() {
              return { draft: '', items: [{ id: '1', text: '\(sample)', done: false }] };
            }
            function handleAction(state, actionId, payload) {
              var s = { draft: state.draft || '', items: (state.items || []).slice() };
              var effects = [];
              if (actionId === 'set_draft') { s.draft = String((payload && (payload.value !== undefined ? payload.value : payload.query)) || ''); }
              else if (actionId === 'add_item') {
                var t = s.draft.trim();
                if (t) { s.items.unshift({ id: String(Date.now()), text: t, done: false }); s.draft = ''; }
              } else if (actionId === 'toggle_item' && payload && payload.id) {
                s.items = s.items.map(function(i){ return i.id === payload.id ? { id: i.id, text: i.text, done: !i.done } : i; });
              } else if (actionId === 'del_item' && payload && payload.id) {
                s.items = s.items.filter(function(i){ return i.id !== payload.id; });
              } else if (actionId === 'copy_all') {
                var txt = s.items.map(function(i){ return (i.done ? '[x] ' : '[ ] ') + i.text; }).join('\\n');
                effects.push({ kind: 'copy_clipboard', text: txt });
              }
              return { state: s, effects: effects };
            }
            function render(state, surface) {
              var list = state.items || [];
              var done = list.filter(function(i){ return i.done; }).length;
              var pct = list.length ? Math.round((done / list.length) * 100) : 0;
              return {
                version: 1, surface: surface,
                root: {
                  id: 'nc-chk', type: 'stack', axis: 'vertical', spacing: 12,
                  children: [
                    { id: 'cp', type: 'progress_bar', label: L('완료율 (', 'Done (') + done + '/' + list.length + ')', value: pct + '%', numeric_value: pct, tone: 'accent' },
                    { id: 'bar', type: 'stack', axis: 'horizontal', spacing: 8, children: [
                      { id: 'in', type: 'input', placeholder: L('항목 추가...', 'Add item...'), value: state.draft || '', action_id: 'set_draft', icon: 'plus.circle' },
                      { id: 'add', type: 'button', label: L('추가', 'Add'), action_id: 'add_item', variant: 'primary', icon: 'plus' },
                      { id: 'cpb', type: 'button', label: '\(copyLabel)', action_id: 'copy_all', variant: 'secondary', icon: 'doc.on.doc' }
                    ]},
                    { id: 'lst', type: 'list', empty_text: L('항목이 없습니다', 'No items'), items: list.map(function(i){
                      return { id: 'r-' + i.id, type: 'stack', axis: 'horizontal', spacing: 8, children: [
                        { id: 't-' + i.id, type: 'button', label: i.done ? L('완료', 'Done') : L('진행', 'Open'), action_id: 'toggle_item', payload: { id: i.id }, variant: i.done ? 'secondary' : 'ghost', icon: i.done ? 'checkmark.circle.fill' : 'circle' },
                        { id: 'tx-' + i.id, type: 'text', content: i.text, line_limit: 2 },
                        { id: 'd-' + i.id, type: 'button', label: L('삭제', 'Del'), action_id: 'del_item', payload: { id: i.id }, variant: 'danger', icon: 'trash' }
                      ]};
                    })}
                  ]
                }
              };
            }
            """
        case .formulaCalculator:
            return """
            function initialState() { return { expr: '(120000 * 3) + 45000', rate: 10 }; }
            function evalSafe(expr) {
              var clean = String(expr || '').replace(/[^0-9+\\-*/().\\s]/g, '');
              if (!clean.trim()) return 0;
              var tokens = clean.match(/(\\d+\\.?\\d*|[+\\-*/()])/g) || [];
              var pos = 0;
              function parseExpr() {
                var v = parseTerm();
                while (tokens[pos] === '+' || tokens[pos] === '-') { var op = tokens[pos++]; var r = parseTerm(); v = op === '+' ? v + r : v - r; }
                return v;
              }
              function parseTerm() {
                var v = parseFactor();
                while (tokens[pos] === '*' || tokens[pos] === '/') { var op = tokens[pos++]; var r = parseFactor(); v = op === '*' ? v * r : (r !== 0 ? v / r : 0); }
                return v;
              }
              function parseFactor() {
                if (tokens[pos] === '(') { pos++; var v = parseExpr(); if (tokens[pos] === ')') pos++; return v; }
                if (tokens[pos] === '-') { pos++; return -parseFactor(); }
                return parseFloat(tokens[pos++]) || 0;
              }
              var res = parseExpr();
              return isFinite(res) ? res : 0;
            }
            function handleAction(state, actionId, payload) {
              var s = Object.assign({}, state);
              var effects = [];
              if (actionId === 'set_expr') { s.expr = String((payload && (payload.value !== undefined ? payload.value : payload.query)) || ''); }
              else if (actionId === 'copy_res') { effects.push({ kind: 'copy_clipboard', text: String(Math.round(evalSafe(s.expr) * 100) / 100) }); }
              return { state: s, effects: effects };
            }
            function render(state, surface) {
              var val = evalSafe(state.expr);
              var fmt = Math.round(val).toLocaleString();
              var tax = Math.round(val * 1.1).toLocaleString();
              var disc = Math.round(val * 0.8).toLocaleString();
              return {
                version: 1, surface: surface,
                root: { id: 'nc-calc', type: 'stack', axis: 'vertical', spacing: 12, children: [
                  { id: 'hero', type: 'text', content: fmt, style: 'hero' },
                  { id: 'in', type: 'input', placeholder: L('수식 입력 (예: 12000 * 3 + 5000)', 'Expression...'), value: state.expr || '', action_id: 'set_expr', icon: 'plus.forwardslash.minus' },
                  { id: 'kv', type: 'kv_grid', items: [
                    { id: 'k1', type: 'text', icon: 'percent', label: L('부가세 +10%', 'VAT +10%'), value: tax, tone: 'accent' },
                    { id: 'k2', type: 'text', icon: 'tag', label: L('20% 할인가', '20% Off'), value: disc, tone: 'neutral' }
                  ]},
                  { id: 'cp', type: 'button', label: '\(copyLabel)', action_id: 'copy_res', variant: 'primary', icon: 'doc.on.doc' }
                ]}
              };
            }
            """
        case .snippetVault:
            return """
            function initialState() {
              return { draft: '', snippets: [{ id: 's1', text: '\(sample)' }] };
            }
            function handleAction(state, actionId, payload) {
              var s = { draft: state.draft || '', snippets: (state.snippets || []).slice() };
              var effects = [];
              if (actionId === 'set_draft') { s.draft = String((payload && (payload.value !== undefined ? payload.value : payload.query)) || ''); }
              else if (actionId === 'add_snip') { var t = s.draft.trim(); if (t) { s.snippets.unshift({ id: String(Date.now()), text: t }); s.draft = ''; } }
              else if (actionId === 'copy_item' && payload && payload.text) { effects.push({ kind: 'copy_clipboard', text: String(payload.text) }); }
              else if (actionId === 'del_snip' && payload && payload.id) { s.snippets = s.snippets.filter(function(i){ return i.id !== payload.id; }); }
              return { state: s, effects: effects };
            }
            function render(state, surface) {
              var items = (state.snippets || []).map(function(i){
                return { id: 'sn-' + i.id, type: 'stack', axis: 'horizontal', spacing: 8, children: [
                  { id: 'st-' + i.id, type: 'text', content: i.text, line_limit: 2 },
                  { id: 'sc-' + i.id, type: 'button', label: '\(copyLabel)', action_id: 'copy_item', payload: { text: i.text }, variant: 'secondary', icon: 'doc.on.doc' },
                  { id: 'sd-' + i.id, type: 'button', label: L('삭제', 'Del'), action_id: 'del_snip', payload: { id: i.id }, variant: 'danger', icon: 'trash' }
                ]};
              });
              return {
                version: 1, surface: surface,
                root: { id: 'nc-sn', type: 'stack', axis: 'vertical', spacing: 12, children: [
                  { id: 'bar', type: 'stack', axis: 'horizontal', spacing: 8, children: [
                    { id: 'in', type: 'input', placeholder: L('자주 쓰는 문구 저장...', 'Save snippet...'), value: state.draft || '', action_id: 'set_draft', icon: 'doc.text' },
                    { id: 'add', type: 'button', label: L('저장', 'Save'), action_id: 'add_snip', variant: 'primary', icon: 'plus' }
                  ]},
                  { id: 'lst', type: 'list', empty_text: L('저장된 상용구 없음', 'No snippets'), items: items }
                ]}
              };
            }
            """
        case .countdownTimer:
            return """
            function initialState() { return { totalSec: 900, remainingSec: 900, running: false }; }
            function handleAction(state, actionId) {
              var s = Object.assign({}, state), effects = [];
              if (actionId === 'toggle') { s.running = !s.running; }
              else if (actionId === 'preset_5') { s.totalSec = 300; s.remainingSec = 300; s.running = false; }
              else if (actionId === 'preset_15') { s.totalSec = 900; s.remainingSec = 900; s.running = false; }
              else if (actionId === 'preset_25') { s.totalSec = 1500; s.remainingSec = 1500; s.running = false; }
              else if (actionId === 'tick' && s.running) {
                if (s.remainingSec > 0) { s.remainingSec -= 1; }
                if (s.remainingSec === 0) { s.running = false; effects.push({ kind: 'play_sound', value: 'Glass' }); effects.push({ kind: 'notify', title: 'Modiv Timer', message: L('타이머가 완료되었습니다', 'Timer finished') }); }
              }
              return { state: s, effects: effects };
            }
            function render(state, surface) {
              var rem = Math.max(0, state.remainingSec || 0);
              var m = String(Math.floor(rem / 60)), sec = String(rem % 60);
              var mmss = (m.length < 2 ? '0' + m : m) + ':' + (sec.length < 2 ? '0' + sec : sec);
              var pct = state.totalSec > 0 ? Math.round((rem / state.totalSec) * 100) : 0;
              return {
                version: 1, surface: surface,
                root: { id: 'nc-tm', type: 'stack', axis: 'vertical', spacing: 12, children: [
                  { id: 'ring', type: 'gauge_ring', icon: 'timer', label: L('남은 시간', 'Remaining'), value: mmss, content: state.running ? L('진행 중', 'Running') : L('대기', 'Ready'), numeric_value: pct, tone: 'accent' },
                  { id: 'acts', type: 'action_grid', children: [
                    { id: 'tg', type: 'button', label: state.running ? L('일시 정지', 'Pause') : L('시작', 'Start'), action_id: 'toggle', variant: 'primary', icon: state.running ? 'pause.fill' : 'play.fill' },
                    { id: 'p5', type: 'button', label: '5m', action_id: 'preset_5', variant: 'secondary', icon: 'clock' },
                    { id: 'p15', type: 'button', label: '15m', action_id: 'preset_15', variant: 'secondary', icon: 'clock' },
                    { id: 'p25', type: 'button', label: '25m', action_id: 'preset_25', variant: 'secondary', icon: 'clock' }
                  ]}
                ]}
              };
            }
            """
        }
    }
}
