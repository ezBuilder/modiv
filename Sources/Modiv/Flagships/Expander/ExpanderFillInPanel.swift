import AppKit
import ModivBrokers
import ModivCore
import SwiftUI

/// Fill-in 스니펫 입력용 경량 플로팅 NSPanel 관리자.
/// - 확인 시 원래 앱으로 돌아가 확장 텍스트를 붙여넣는다.
/// - Esc 또는 취소 시 창만 닫고 원래 앱의 텍스트를 건드리지 않는다.
@MainActor
public final class ExpanderFillInPanelController {
    public static let shared = ExpanderFillInPanelController()

    private final class FillInPanel: NSPanel {
        var onEscape: (() -> Void)?

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func cancelOperation(_ sender: Any?) {
            onEscape?()
        }
    }

    private var panel: FillInPanel?
    private var activeRequest: ExpanderFillInRequest?

    public init() {}

    public func present(
        request: ExpanderFillInRequest,
        lang: ResolvedLanguage,
        onSubmit: @escaping ([String: String]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        dismissSilently()
        activeRequest = request

        let width: CGFloat = 460
        let estimatedHeight = min(540, max(360, CGFloat(240 + request.fields.count * 64)))
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 200, y: 200, width: 1280, height: 800)
        let frame = CGRect(
            x: visible.midX - width / 2,
            y: visible.midY - estimatedHeight / 2,
            width: width,
            height: estimatedHeight
        )

        let p = FillInPanel(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.onEscape = { [weak self] in
            self?.dismissSilently()
            onCancel()
        }

        let rootView = ExpanderFillInSheetView(
            request: request,
            lang: lang,
            onSubmit: { [weak self] values in
                self?.dismissSilently()
                onSubmit(values)
            },
            onCancel: { [weak self] in
                self?.dismissSilently()
                onCancel()
            }
        )
        .frame(width: width, height: estimatedHeight)

        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        p.contentView = hosting

        self.panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    public func dismissSilently() {
        guard let p = panel else { return }
        p.onEscape = nil
        p.orderOut(nil)
        p.contentView = nil
        panel = nil
        activeRequest = nil
    }
}

// MARK: - ExpanderFillInSheetView

struct ExpanderFillInSheetView: View {
    let request: ExpanderFillInRequest
    let lang: ResolvedLanguage
    let onSubmit: ([String: String]) -> Void
    let onCancel: () -> Void

    @State private var values: [String: String]
    @FocusState private var focusedFieldID: String?

    init(
        request: ExpanderFillInRequest,
        lang: ResolvedLanguage,
        onSubmit: @escaping ([String: String]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.request = request
        self.lang = lang
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _values = State(initialValue: ExpanderFillInParser.defaultValues(for: request.fields))
    }

    private var previewText: String {
        TextExpanderMatcher.expand(
            snippet: request.snippet,
            clipboardText: request.clipboardText,
            fillInValues: values,
            snippets: TextExpanderBroker.shared.currentSnippets()
        ).text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(M.accent.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Glyph("text.badge.plus", 16).foregroundStyle(M.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.snippet.title.isEmpty ? L10nExpanderTables.t("expander.fill.title", lang: lang) : L10nExpanderTables.snippetTitle(for: request.snippet.title, lang: lang))
                        .font(M.Fonts.title)
                        .foregroundStyle(M.ink)
                        .lineLimit(1)
                    Text(L10nExpanderTables.t("expander.fill.subtitle", lang: lang))
                        .font(M.Fonts.caption)
                        .foregroundStyle(M.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                StatusPill(label: request.snippet.trigger, tone: .accent)
                Tool("xmark", L10nExpanderTables.t("expander.fill.cancel", lang: lang), side: 26, action: onCancel)
            }

            // Fill-in Fields
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(request.fields) { field in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(field.label)
                                .font(M.Fonts.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(M.sub)

                            switch field.kind {
                            case .singleLine:
                                TextField(field.defaultValue.isEmpty ? field.label : field.defaultValue, text: binding(for: field))
                                    .textFieldStyle(.plain)
                                    .font(M.Fonts.body)
                                    .foregroundStyle(M.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(M.over, in: M.shape(9))
                                    .focused($focusedFieldID, equals: field.id)
                                    .onSubmit {
                                        if field.id == request.fields.last?.id {
                                            onSubmit(values)
                                        }
                                    }

                            case .multiLine:
                                TextEditor(text: binding(for: field))
                                    .font(M.Fonts.body)
                                    .foregroundStyle(M.ink)
                                    .scrollContentBackground(.hidden)
                                    .frame(height: 68)
                                    .padding(8)
                                    .background(M.over, in: M.shape(9))
                                    .focused($focusedFieldID, equals: field.id)

                            case .choice(let options):
                                Picker("", selection: binding(for: field)) {
                                    ForEach(options, id: \.self) { opt in
                                        Text(opt).tag(opt)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(M.over, in: M.shape(9))

                            case .date(let format):
                                DatePicker("", selection: dateBinding(for: field, format: format), displayedComponents: .date)
                                    .labelsHidden()
                                    .datePickerStyle(.field)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(M.over, in: M.shape(9))
                            }
                        }
                    }

                    // Live Preview
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10nExpanderTables.t("expander.fill.preview", lang: lang))
                            .font(M.Fonts.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(M.sub)

                        Text(previewText)
                            .font(M.Fonts.mono(11.5))
                            .foregroundStyle(M.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(M.over, in: M.shape(9))
                    }
                    .padding(.top, 4)
                }
            }

            // Footer
            HStack(spacing: 8) {
                Text(L10nExpanderTables.t("expander.fill.esc_hint", lang: lang))
                    .font(M.Fonts.caption)
                    .foregroundStyle(M.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Action("xmark", L10nExpanderTables.t("expander.fill.cancel", lang: lang), kind: .soft, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Primary(title: L10nExpanderTables.t("expander.fill.insert", lang: lang), icon: "return") {
                    onSubmit(values)
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(18)
        .background(M.card, in: M.shape(16))
        .onAppear {
            focusedFieldID = request.fields.first?.id
        }
    }

    private func binding(for field: ExpanderFillInField) -> Binding<String> {
        Binding(
            get: { values[field.label] ?? field.defaultValue },
            set: { values[field.label] = $0 }
        )
    }

    private func dateBinding(for field: ExpanderFillInField, format: String) -> Binding<Date> {
        Binding(
            get: {
                let raw = values[field.label] ?? field.defaultValue
                return ExpanderFillInParser.parseDate(raw, format: format) ?? Date()
            },
            set: { newDate in
                values[field.label] = ExpanderFillInParser.formatDate(newDate, format: format)
            }
        )
    }
}
